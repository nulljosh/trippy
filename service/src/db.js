// One SQLite file. The server and any number of workers on the same machine share it.
import { DatabaseSync } from 'node:sqlite'
import { chmodSync, mkdirSync } from 'node:fs'
import { randomUUID } from 'node:crypto'
import { join } from 'node:path'

const SCHEMA = `
create table users(id text primary key, github_id integer unique, login text not null, name text, avatar text, created text not null, email text unique collate nocase, password text);
create table mailtokens(hash text primary key, email text not null, kind text not null, expires text not null);
create table teams(id text primary key, name text not null, creator text not null references users(id), limit_cents integer not null default 0, price_cents integer not null, stripe_customer text unique, stripe_ready integer not null default 0, paused text, created text not null);
create table members(team text not null references teams(id), user text not null references users(id), role text not null check(role in ('owner','member')), primary key(team, user));
create table invites(token_hash text primary key, team text not null references teams(id), role text not null check(role in ('owner','member')), by_user text not null, created text not null, used text);
create table sessions(id_hash text primary key, user text not null references users(id), team text not null references teams(id), csrf text not null, token text, synced text, created text not null, expires text not null);
create table installs(id integer primary key, team text not null references teams(id), account text not null, account_id integer not null, account_type text, created text not null, gone text);
create table projects(id text primary key, team text not null references teams(id), install integer not null references installs(id), github_id integer not null, repo text not null, private integer not null, default_branch text not null,
  on_ integer not null default 0, auto_merge integer not null default 0, rules text not null default '', setup text not null default '', test text not null default '', open_hint integer not null default 0, gone text, created text not null, unique(team, github_id));
create table access(user text not null references users(id), project text not null references projects(id), primary key(user, project));
create table issues(id text primary key, project text not null references projects(id), number integer not null, title text not null, body text not null, author text not null, assoc text, url text,
  trusted integer not null, approved text, approved_hash text, state text not null, updated text not null, unique(project, number));
create table jobs(id text primary key, team text not null references teams(id), project text not null references projects(id), issue text not null references issues(id),
  state text not null check(state in ('queued','working','open','merged','closed','done','person','failed','stopped','reverted')), step text, why text, summary text, diff text, files text, tests text, review text,
  branch text, base text, head text, pr integer, pr_url text, merge_sha text, by_hand integer, cost_usd real not null default 0, seconds real, tries integer not null default 0, lease text, worker text, account integer not null, cents integer not null,
  part integer not null default 0, pushed text, ours text, merging text, updates integer not null default 0, revert_pr integer, created text not null, started text, finished text, merged text, closed text);
create unique index one_fix_per_issue on jobs(issue) where state in ('queued','working','open');
create unique index one_job_per_pull on jobs(project, pr) where pr is not null;
create index jobs_state on jobs(state, created);
create index jobs_team on jobs(team, created);
create index jobs_account on jobs(account);
create table calls(id text primary key, job text not null references jobs(id), step text, model text, input integer, cache_read integer, cache_write integer, output integer, usd real, ms integer, created text not null);
create table charges(id text primary key, team text not null references teams(id), job text not null unique references jobs(id), cents integer not null check(cents >= 0), state text not null check(state in ('waiting','due','billed','dropped')),
  waived integer not null default 0, created text not null, due text not null, invoiced text, dropped text, reason text, stripe_item text, bill text);
create index charges_team on charges(team, state);
create table bills(id text primary key, team text not null references teams(id), month text not null, cents integer not null, state text not null check(state in ('new','sent','paid','failed')), invoice text unique, url text, tries integer not null default 0, created text not null, paid text, unique(team, month));
create table events(id text primary key, team text not null, job text, kind text not null, text text not null, created text not null);
create index events_job on events(job);
create table deliveries(id text primary key, created text not null);
create table feed(seq integer primary key autoincrement, team text not null, job text);
create trigger feed_job_new after insert on jobs begin insert into feed(team, job) values (new.team, new.id); end;
create trigger feed_job after update of state, step, why, pr, summary, head on jobs begin insert into feed(team, job) values (new.team, new.id); end;
create trigger feed_job_me after update of state on jobs when new.state <> old.state begin insert into feed(team) values (new.team); end;
create trigger feed_charge_new after insert on charges begin insert into feed(team, job) values (new.team, new.job); insert into feed(team) values (new.team); end;
create trigger feed_charge after update of state on charges begin insert into feed(team, job) values (new.team, new.job); insert into feed(team) values (new.team); end;
create trigger feed_team after update of limit_cents, paused, stripe_ready on teams begin insert into feed(team) values (new.id); end;
`

export function openDb(dir) {
  const file = dir === ':memory:' ? dir : join(dir, 'trippy.db')
  if (dir !== ':memory:') mkdirSync(dir, { recursive: true, mode: 0o700 })
  const raw = new DatabaseSync(file)
  if (dir !== ':memory:') chmodSync(file, 0o600)
  raw.exec('pragma busy_timeout = 8000; pragma journal_mode = wal; pragma foreign_keys = on; pragma synchronous = normal')
  const ready = new Map()
  const st = sql => ready.get(sql) ?? (ready.set(sql, raw.prepare(sql)), ready.get(sql))
  const fit = a => a.map(v => v === undefined ? null : typeof v === 'boolean' ? Number(v) : v)
  let deep = false
  const db = {
    get: (sql, ...a) => st(sql).get(...fit(a)),
    all: (sql, ...a) => st(sql).all(...fit(a)),
    run: (sql, ...a) => Number(st(sql).run(...fit(a)).changes),
    /** Takes the write lock at the start, so what is read inside is still true when it writes. */
    tx(fn) {
      if (deep) return fn()
      raw.exec('begin immediate'); deep = true
      try { const out = fn(); raw.exec('commit'); return out }
      catch (e) { try { raw.exec('rollback') } catch {} throw e }
      finally { deep = false }
    },
    insert(table, row) {
      const k = Object.keys(row)
      return db.run(`insert into ${table}(${k}) values (${k.map(() => '?')})`, ...Object.values(row))
    },
    event: (team, job, kind, text, now) => db.insert('events', { id: randomUUID(), team, job, kind, text: String(text).slice(0, 1000), created: now }),
    close: () => raw.close(),
  }
  // Two processes may start on a new file at the same moment.
  db.tx(() => { if (!db.get('pragma user_version').user_version) { raw.exec(SCHEMA); raw.exec('pragma user_version = 1') } })
  return db
}
export const newId = randomUUID
