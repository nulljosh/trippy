// What the web app can ask for. Every row is looked up through the person's team and through what GitHub says that person can push to.
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { clean, log, Plain, random, same, seal, sha256, unseal } from './config.js'
import { newId } from './db.js'
import { accountRoutes } from './accounts.js'
import { HANDS, WINDOW, blocked, mergedByHand, moneyPage, noRoom, takeBack, used } from './money.js'
import { words } from './worker.js'

const DAY = 864e5, FRESH = 10 * 60_000, STALE = 60 * 60_000
const SEEN = 'exists (select 1 from access a where a.user = ? and a.project = p.id)'
const JOBS = `select j.*, p.repo, i.number, i.title, i.url issue_url, c.cents c_cents, c.state c_state, c.due c_due, c.waived c_waived, c.reason c_reason
  from jobs j join projects p on p.id = j.project join issues i on i.id = j.issue left join charges c on c.job = j.id where j.team = ? and ${SEEN}`
const parse = t => t ? JSON.parse(t) : null
const esc = t => String(t).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`)
export const page = (title, body) => `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>${esc(title)}</title><link rel="icon" href="/favicon.svg"><link rel="stylesheet" href="/tokens.css"><link rel="stylesheet" href="/base.css"><link rel="stylesheet" href="/site.css"><main class="plain"><h1>${esc(title)}</h1>${body}</main></html>`

export function createRoutes(ctx) {
  const { db, config, github, hooks } = ctx, iso = (ms = 0) => new Date(+ctx.now() + ms).toISOString()
  const prefix = config.https ? '__Host-' : '', name = { session: `${prefix}trippy`, flow: `${prefix}trippy-signin`, install: `${prefix}trippy-install` }
  const cookie = (k, v, seconds) => `${name[k]}=${v}; Path=/; HttpOnly; SameSite=Lax; Max-Age=${Math.floor(seconds)}${config.https ? '; Secure' : ''}`
  const sealed = (k, o) => cookie(k, seal(config.sessionSecret, k, JSON.stringify({ ...o, until: Date.now() + 10 * 60_000 })), 600)
  const opened = (q, k) => { const o = parse(unseal(config.sessionSecret, k, q.cookies[name[k]])); return o && o.until > Date.now() ? o : null }

  // ---- who is asking ----
  function home(user) {
    const had = db.get('select team from members where user = ? order by rowid limit 1', user.id)
    if (had) return had.team
    const id = newId()
    db.insert('teams', { id, name: user.name || user.login, creator: user.id, price_cents: config.price, created: iso() })
    db.insert('members', { team: id, user: user.id, role: 'owner' })
    return id
  }
  function session(q) {
    const t = q.cookies[name.session], s = t && db.get('select * from sessions where id_hash = ? and expires > ?', sha256(t), iso())
    if (!s) return null
    const user = db.get('select * from users where id = ?', s.user)
    let m = db.get('select t.*, m.role from teams t join members m on m.team = t.id where t.id = ? and m.user = ?', s.team, s.user)
    if (!m) {   // removed from that team since
      s.team = db.tx(() => { const to = home(user); db.run('update sessions set team = ? where id_hash = ?', to, s.id_hash); return to })
      m = db.get('select t.*, m.role from teams t join members m on m.team = t.id where t.id = ? and m.user = ?', s.team, s.user)
    }
    return { ...s, user, team: m }
  }
  const tokenOf = s => unseal(config.sessionSecret, 'token', s.token)

  /**
   * Asks GitHub, as the person, which projects they can push to, and remembers exactly that. Projects only ever come in this way, so a
   * team never gets one that none of its people can push to.
   */
  const syncing = new Map()
  function sync(s) {
    if (!s.token) return Promise.resolve()
    if (!syncing.has(s.id_hash)) syncing.set(s.id_hash, (async () => {
      const t = tokenOf(s), theirs = new Set((await github.installsOf(t)).map(i => i.id)), out = []
      for (const i of db.all('select i.* from installs i join members m on m.team = i.team where m.user = ? and i.gone is null', s.user.id))
        out.push([i, theirs.has(i.id) ? (await github.reposOf(t, i.id)).filter(r => r.permissions?.push && !r.archived && !r.disabled) : []])
      db.tx(() => {
        for (const [i, repos] of out) {
          db.run('delete from access where user = ? and project in (select id from projects where install = ?)', s.user.id, i.id)
          for (const r of repos) {
            db.run(`insert into projects(id, team, install, github_id, repo, private, default_branch, open_hint, created) values (?,?,?,?,?,?,?,?,?) on conflict(team, github_id) do update
              set install = excluded.install, repo = excluded.repo, private = excluded.private, default_branch = excluded.default_branch, open_hint = excluded.open_hint, gone = null`, newId(), i.team, i.id, r.id, r.full_name, r.private, r.default_branch, r.open_issues_count ?? 0, iso())
            db.run('insert or ignore into access(user, project) select ?, id from projects where team = ? and github_id = ?', s.user.id, i.team, r.id)
          }
        }
        db.run('update sessions set synced = ? where id_hash = ?', iso(), s.id_hash)
      })
    })().finally(() => syncing.delete(s.id_hash)))
    return syncing.get(s.id_hash)
  }
  async function fresh(s) {
    if (s.synced && s.synced > iso(-FRESH)) return
    try { await sync(s) } catch (e) {
      if (e.status === 401) { db.run('delete from sessions where id_hash = ?', s.id_hash); throw new Plain(401, 'GitHub asks you to sign in again.') }
      log('sync', e.message)
      if (!s.synced || s.synced < iso(-STALE)) throw new Plain(503, 'GitHub is not answering right now. Try again in a minute.')
    }
  }

  /** Connects an installation to a team. The number in the address proves nothing: GitHub is asked, with the person's own sign-in. */
  async function connect(s, id, team) {
    const t = tokenOf(s), i = (await github.installsOf(t)).find(x => x.id === id)
    if (!i) throw new Plain(403, 'GitHub does not say that this installation is yours.')
    const admin = i.account.id === s.user.github_id || (await github.reposOf(t, id)).some(r => r.permissions?.admin)
    if (!admin) throw new Plain(403, `Someone who administers ${i.account.login} has to connect it.`)
    db.tx(() => {
      const had = db.get('select team from installs where id = ?', id)
      if (had && had.team !== team) throw new Plain(409, `${i.account.login} is connected to another team already. Ask that team for an invite.`)
      if (had) return db.run('update installs set gone = null, account = ? where id = ?', i.account.login, id)
      db.insert('installs', { id, team, account: i.account.login, account_id: i.account.id, account_type: i.account.type, created: iso() })
      db.event(team, null, 'install', `${s.user.login} connected ${i.account.login}.`, iso())
    })
    db.run('update sessions set synced = null where team = ?', team)
    await sync(s)
  }

  // ---- how things look from outside ----
  function me(s) {
    const team = db.get('select * from teams where id = ?', s.team.id), now = ctx.now(), n = mergedByHand(db, team.id)
    return {
      user: { login: s.user.login, name: s.user.name, avatar: s.user.avatar }, team: { id: team.id, name: team.name, role: s.team.role },
      teams: db.all('select t.id, t.name from teams t join members m on m.team = t.id where m.user = ? order by t.created', s.user.id), csrf: s.csrf,
      price: team.price_cents, limit: team.limit_cents, used: used(db, team, now), card: Boolean(team.stripe_ready), canAutoMerge: n >= HANDS, mergedByHand: n,
      installed: Boolean(db.get('select 1 from installs where team = ? and gone is null', team.id)), github: Boolean(s.token), blocked: blocked(db, config, team, now), demo: config.demo,
    }
  }
  const project = p => ({
    id: p.id, repo: p.repo, private: Boolean(p.private), on: Boolean(p.on_), autoMerge: Boolean(p.auto_merge), rules: p.rules, setup: p.setup, test: p.test,
    openIssues: p.on_ ? db.get(`select count(*) n from issues where project = ? and state = 'open'`, p.id).n : p.open_hint,
  })
  function job(j, s, all) {
    return {
      id: j.id, project: j.project, issue: j.issue, repo: j.repo, number: j.number, title: j.title, issueUrl: j.issue_url, state: j.state, step: j.step,
      why: j.state === 'queued' ? blocked(db, config, db.get('select * from teams where id = ?', j.team), ctx.now()) : j.why, summary: j.summary, files: parse(j.files) ?? [], tests: parse(j.tests), review: parse(j.review),
      prUrl: j.pr_url, seconds: j.seconds, created: j.created, merged: j.merged, part: Boolean(j.part), cents: j.cents,
      charge: j.c_state ? { cents: j.c_cents, state: j.c_state, due: j.c_due, waived: Boolean(j.c_waived), reason: j.c_reason } : null,
      ...(all && { diff: j.diff, events: db.all('select kind, text, created from events where job = ? order by rowid', j.id) }),
    }
  }
  const missing = () => new Plain(404, 'Not found.')
  const theProject = (s, id) => db.get(`select p.* from projects p where p.id = ? and p.team = ? and p.gone is null and ${SEEN}`, id, s.team.id, s.user.id) ?? (() => { throw missing() })()
  const theJob = (s, id) => db.get(`${JOBS} and j.id = ?`, s.team.id, s.user.id, id) ?? (() => { throw missing() })()
  const shown = (s, id, all = true) => job(theJob(s, id), s, all)
  const owner = s => { if (s.team.role !== 'owner') throw new Plain(403, 'Only an owner of the team can do that.') }

  // ---- starting work ----
  const LATEST = `(select j.id from jobs j where j.issue = i.id order by j.rowid desc limit 1)`
  const approved = i => Boolean(i.approved_hash && i.approved_hash === words(i.title, i.body))
  function queue(s, issueId, yes) {
    return db.tx(() => {
      const i = db.get(`select i.*, p.on_, p.repo, n.account_id from issues i join projects p on p.id = i.project join installs n on n.id = p.install where i.id = ? and p.team = ? and p.gone is null and ${SEEN}`, issueId, s.team.id, s.user.id)
      if (!i) throw missing()
      if (!i.on_) throw new Plain(409, `Turn ${i.repo} on first.`)
      if (i.state !== 'open') throw new Plain(409, 'The issue is closed.')
      if (db.get(`select 1 from jobs where issue = ? and state in ('queued','working','open')`, i.id)) throw new Plain(409, 'Trippy is on this one already.')
      if (!i.trusted && yes !== true && !approved(i)) throw new Plain(409, `${i.author} is not part of ${i.repo}, so this issue needs your yes first.`)
      const no = noRoom(db, db.get('select * from teams where id = ?', s.team.id), ctx.now())
      if (no) throw new Plain(409, no)
      if (yes === true) db.run('update issues set approved = ?, approved_hash = ? where id = ?', iso(), words(i.title, i.body), i.id)
      const id = newId()
      db.insert('jobs', { id, team: s.team.id, project: i.project, issue: i.id, state: 'queued', account: i.account_id, cents: s.team.price_cents, created: iso() })
      db.event(s.team.id, id, 'queued', `${s.user.login} pressed Fix.`, iso())
      return id
    })
  }
  function queueAll(s, only) {
    if (only) theProject(s, only)
    let queued = 0, strangers = 0, before = 0, full = 0, why = null
    for (const i of db.all(`select i.*, (select state from jobs where id = ${LATEST}) last from issues i join projects p on p.id = i.project
      where p.team = ? and ${SEEN} and p.on_ = 1 and p.gone is null and i.state = 'open' and (? is null or p.id = ?) order by p.repo, i.number`, s.team.id, s.user.id, only ?? null, only ?? null)) {
      if (['queued', 'working', 'open'].includes(i.last)) continue
      if (!i.trusted && !approved(i)) strangers++
      else if (i.last && !['failed', 'stopped'].includes(i.last)) before++
      else if (why) full++
      else try { queue(s, i.id); queued++ } catch (e) { if (!(e instanceof Plain)) throw e; why = e.message; full++ }
    }
    const said = [why, strangers && `${strangers} by people outside the project ${strangers === 1 ? 'needs' : 'need'} your yes, one by one.`, before && `${before} ${before === 1 ? 'was' : 'were'} tried before. Press Fix on ${before === 1 ? 'it' : 'one'} to try again.`].filter(Boolean)
    return { queued, skipped: strangers + before + full, why: said.join(' ') || null }
  }

  // ---- live updates ----
  const listeners = new Set()
  let last = null, poll = null
  function pump() {
    try {
      const rows = db.all('select * from feed where seq > ? order by seq', last)
      if (!rows.length) return
      last = rows.at(-1).seq
      for (const l of listeners) {
        const mine = rows.filter(r => r.team === l.team)
        if (!mine.length) continue
        const s = session(l.q)
        if (!s || s.team.id !== l.team) { l.res.end(); continue }   // signed out, removed, or looking at another team now
        for (const id of new Set(mine.map(r => r.job).filter(Boolean))) {
          const j = db.get(`${JOBS} and j.id = ?`, l.team, s.user.id, id)
          if (j) l.res.write(`event: job\ndata: ${JSON.stringify(job(j, s))}\n\n`)
        }
        if (mine.some(r => !r.job)) l.res.write(`event: me\ndata: ${JSON.stringify(me(s))}\n\n`)
      }
    } catch (e) { log('stream', e) }
  }
  function stream(q, res, s) {
    if ([...listeners].filter(l => l.user === s.user.id).length >= 10) throw new Plain(429, 'Too many open pages.')
    res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-store', 'x-accel-buffering': 'no' })
    res.write('retry: 2000\n\n')
    const l = { q, res, team: s.team.id, user: s.user.id }
    if (!poll) { last = db.get('select coalesce(max(seq), 0) n from feed').n; poll = setInterval(pump, 400) }
    listeners.add(l)
    const alive = setInterval(() => session(q) ? res.write(': still here\n\n') : res.end(), 25_000)
    res.on('close', () => { clearInterval(alive); listeners.delete(l); if (!listeners.size) { clearInterval(poll); poll = null } })
  }

  function score() {
    if (!existsSync(config.scoreDir)) return { results: [] }
    const read = f => { try { return JSON.parse(readFileSync(join(config.scoreDir, f), 'utf8')) } catch { return null } }
    const files = readdirSync(config.scoreDir).filter(f => f.endsWith('.json')).sort()
    return files.includes('score.json') ? read('score.json') ?? { results: [] } : { results: files.map(read).filter(Boolean) }
  }

  const safeNext = n => typeof n === 'string' && /^\/(app|join)(\/[\w/-]*)?(\?[\w=&%-]*)?$/.test(n) ? n : '/app'
  const text = (v, most, what) => { if (typeof v !== 'string' || v.length > most) throw new Plain(400, `${what} is too long.`); return v.trim() }
  const later = (s, id, fn) => { const j = theJob(s, id); return fn(hooks.one(j.id)) }

  // Each entry: method, address, what it does, and who may ask. `write` means the x-csrf header is checked before anything else happens.
  const R = [
    ['GET', '/health', () => { db.get('select 1'); return { ok: true } }, {}],
    ['GET', '/api/score', score, {}],
    ...accountRoutes({ ctx, home, cookie, page, esc }),

    ['GET', '/auth/github', q => {
      const f = github.signIn()
      return { go: f.url, cookies: [sealed('flow', { state: f.state, verifier: f.verifier, next: safeNext(q.query.get('next')) })] }
    }, { slow: true }],
    ['GET', '/auth/github/callback', async q => {
      const f = opened(q, 'flow'), gone = cookie('flow', '', 0)
      if (!f || !same(f.state, q.query.get('state'))) throw new Plain(400, 'That sign-in was not started here, or took too long. Try again.')
      if (!q.query.get('code')) return { go: '/', cookies: [gone] }
      let t, u
      try { t = await github.exchange(q.query.get('code'), f.verifier); u = await github.user(t.token) } catch (e) { log('sign-in', e.message); throw new Plain(502, 'GitHub did not finish the sign-in. Try again.') }
      const secret = random(), seconds = Math.min(t.seconds || 14 * 86_400, 14 * 86_400)
      const mine = session(q)
      const s = db.tx(() => {
        if (mine && !mine.user.github_id && !db.get('select 1 from users where github_id = ?', u.id)) db.run('update users set github_id = ?, avatar = ? where id = ?', u.id, u.avatar_url, mine.user.id)
        db.run('insert into users(id, github_id, login, name, avatar, created) values (?,?,?,?,?,?) on conflict(github_id) do update set login = excluded.login, name = excluded.name, avatar = excluded.avatar', newId(), u.id, u.login, u.name, u.avatar_url, iso())
        const user = db.get('select * from users where github_id = ?', u.id), row = { id_hash: sha256(secret), user: user.id, team: home(user), csrf: random(24), token: seal(config.sessionSecret, 'token', t.token), created: iso(), expires: iso(seconds * 1000) }
        db.insert('sessions', row)
        const old = q.cookies[name.session]
        if (old) db.run('delete from sessions where id_hash = ?', sha256(old))
        return { ...row, user }
      })
      await sync(s).catch(e => log('sync', e.message))
      return { go: f.next, cookies: [cookie('session', secret, seconds), gone] }
    }, { slow: true }],
    ['POST', '/api/signout', (q, s) => { db.run('delete from sessions where id_hash = ?', s.id_hash); return { ok: true, cookies: [cookie('session', '', 0)] } }, { write: true }],

    // ---- picking projects on GitHub ----
    ['GET', '/install', (q, s) => {
      if (!s?.token) return { go: '/auth/github?next=/app/projects' }
      const state = random()
      return { go: `${config.github.web}/apps/${config.github.slug}/installations/new?state=${state}`, cookies: [sealed('install', { state, team: s.team.id, user: s.user.id })] }
    }, { maybe: true, slow: true }],

    ['GET', '/join/:id', (q, s, id) => {
      const i = invite(id)
      if (!s) return { go: `/auth/github?next=/join/${id}` }
      return { html: page(`Join ${i.name}`, `<p>You are signed in as ${esc(s.user.login)}. You will see the projects of this team that you can push to on GitHub.</p><form method="post"><input type="hidden" name="csrf" value="${esc(s.csrf)}"><button>Join</button></form><p><a href="/app">Not now</a></p>`) }
    }, { maybe: true, slow: true }],
    ['POST', '/join/:id', async (q, s, id) => {
      const form = new URLSearchParams(q.raw.toString())
      if (!same(form.get('csrf'), s.csrf)) throw new Plain(403, 'This page is too old. Open the link again.')
      db.tx(() => {
        const i = invite(id)
        db.run('update invites set used = ? where token_hash = ?', iso(), i.token_hash)
        db.run('insert or ignore into members(team, user, role) values (?,?,?)', i.team, s.user.id, i.role)
        db.run('update sessions set team = ?, synced = null where id_hash = ?', i.team, s.id_hash)
        db.event(i.team, null, 'team', `${s.user.login} joined.`, iso())
      })
      return { go: '/app' }
    }, { slow: true, form: true }],

    ['GET', '/api/me', (q, s) => me(s), { fresh: true }],
    ['POST', '/api/team/switch', (q, s) => {
      if (!db.get('select 1 from members where team = ? and user = ?', q.body.id, s.user.id)) throw missing()
      db.run('update sessions set team = ? where id_hash = ?', q.body.id, s.id_hash)
      return { ok: true }
    }, { write: true }],

    ['GET', '/api/projects', (q, s) => db.all(`select p.* from projects p where p.team = ? and p.gone is null and ${SEEN} order by p.on_ desc, lower(p.repo)`, s.team.id, s.user.id).map(project), { fresh: true }],
    ['POST', '/api/projects/:id', async (q, s, id) => {
      const p = theProject(s, id), b = q.body, set = {}
      for (const [k, col] of [['on', 'on_'], ['autoMerge', 'auto_merge']]) if (b[k] !== undefined) { if (typeof b[k] !== 'boolean') throw new Plain(400, `${k} must be true or false.`); set[col] = b[k] }
      if (b.rules !== undefined) set.rules = text(b.rules, 4000, 'The rules text')
      for (const k of ['setup', 'test']) if (b[k] !== undefined) set[k] = text(b[k], 500, 'The command')
      if (set.auto_merge && mergedByHand(db, s.team.id) < HANDS) throw new Plain(409, `Merge ${HANDS} fixes yourself first. Then Trippy can do it for you.`)
      if (set.on_ && !p.on_) try { await hooks.syncIssues(p) } catch (e) { log('issues', e.message); throw new Plain(502, 'Could not read the issues from GitHub. Try again in a minute.') }
      const k = Object.keys(set)
      if (k.length) db.tx(() => {
        db.run(`update projects set ${k.map(x => x + ' = ?')} where id = ? and team = ?`, ...Object.values(set), id, s.team.id)
        if (set.on_ === false) hooks.stopQueued('project = ?', 'The project was turned off.', id)
      })
      if (set.auto_merge) for (const j of hooks.jobs(`j.project = ? and j.state = 'open'`, id)) hooks.tryAuto(j.id).catch(e => log('auto-merge', e.message))
      return project(theProject(s, id))
    }, { write: true, fresh: true }],

    ['GET', '/api/issues', (q, s) => {
      const only = q.query.get('project')
      if (only) theProject(s, only)
      return db.all(`select i.*, p.repo, j.id job, j.state job_state from issues i join projects p on p.id = i.project left join jobs j on j.id = ${LATEST}
        where p.team = ? and ${SEEN} and p.on_ = 1 and p.gone is null and i.state = 'open' and (? is null or p.id = ?) order by p.repo, i.number desc limit 1000`, s.team.id, s.user.id, only, only)
        .map(i => ({ id: i.id, project: i.project, repo: i.repo, number: i.number, title: i.title, body: i.body.slice(0, 8000), url: i.url, author: i.author, trusted: Boolean(i.trusted), approved: approved(i), job: i.job ? { id: i.job, state: i.job_state } : null }))
    }, { fresh: true }],
    ['POST', '/api/issues/:id/fix', (q, s, id) => shown(s, queue(s, id, q.body.yes)), { write: true, fresh: true }],
    ['POST', '/api/fix-all', (q, s) => queueAll(s, q.body.project), { write: true, fresh: true }],

    ['GET', '/api/jobs', (q, s) => {
      const st = q.query.get('state')
      return db.all(`${JOBS} and (? is null or j.state = ?) order by j.created desc, j.rowid desc limit 300`, s.team.id, s.user.id, st, st).map(j => job(j, s))
    }, { fresh: true }],
    ['GET', '/api/jobs/:id', (q, s, id) => shown(s, id), { fresh: true }],
    ['POST', '/api/jobs/:id/stop', (q, s, id) => {
      theJob(s, id)
      if (!db.run(`update jobs set state = 'stopped', step = null, lease = null, why = 'You stopped it.', finished = ? where id = ? and state in ('queued','working')`, iso(), id)) throw new Plain(409, 'It is not running any more.')
      db.event(s.team.id, id, 'stopped', `${s.user.login} stopped it.`, iso())
      return shown(s, id)
    }, { write: true, fresh: true }],
    ['POST', '/api/jobs/:id/retry', (q, s, id) => {
      const j = theJob(s, id)
      if (['queued', 'working', 'open', 'merged'].includes(j.state)) throw new Plain(409, 'There is nothing to try again here.')
      return shown(s, queue(s, j.issue))
    }, { write: true, fresh: true }],
    ['POST', '/api/jobs/:id/merge', (q, s, id) => later(s, id, async j => {
      if (j.state !== 'open') throw new Plain(409, 'There is no open pull request to merge.')
      await hooks.mergeByHand(j)
      return shown(s, id)
    }), { write: true, fresh: true }],
    ['POST', '/api/jobs/:id/close', (q, s, id) => later(s, id, async j => {
      if (j.state !== 'open') throw new Plain(409, 'There is no open pull request to close.')
      const pr = await github.closePull(hooks.project(j), j.pr)
      if (pr?.merged) throw new Plain(409, 'It was merged a moment ago.')
      hooks.onClosed(j)
      return shown(s, id)
    }), { write: true, fresh: true }],
    ['POST', '/api/jobs/:id/takeback', (q, s, id) => {
      const j = theJob(s, id)
      if (j.c_state === 'dropped') throw new Plain(409, 'You pay nothing for this one already.')
      if (!takeBack(ctx, id, { reason: `${s.user.login} took it back.` })) throw new Plain(409, j.merged ? `This works for ${WINDOW / DAY} days after the merge, and they are over.` : 'It is not merged, so there is nothing to take back.')
      return shown(s, id)
    }, { write: true, fresh: true }],

    ['GET', '/api/money', (q, s) => moneyPage(ctx, s.team, db.all(`select c.*, p.repo, i.number, i.title, j.pr_url from charges c join jobs j on j.id = c.job join projects p on p.id = j.project join issues i on i.id = j.issue
      where c.team = ? and (? = 'owner' or ${SEEN}) order by c.created desc, c.rowid desc limit 500`, s.team.id, s.team.role, s.user.id)), { fresh: true }],
    ['POST', '/api/money/limit', (q, s) => {
      owner(s)
      const c = q.body.cents
      if (!Number.isInteger(c) || c < 0 || c > 10_000_00) throw new Plain(400, 'The limit is a whole number of cents, up to $10,000.')
      db.run('update teams set limit_cents = ? where id = ?', c, s.team.id)
      db.event(s.team.id, null, 'money', `${s.user.login} set the monthly limit to $${(c / 100).toFixed(2)}.`, iso())
      return me(s)
    }, { write: true }],
    ['POST', '/api/money/card', async (q, s) => {
      owner(s)
      if (!ctx.stripe) throw new Plain(503, 'Cards are not set up on this server yet.')
      return { url: await ctx.stripe.cardPage(db.get('select * from teams where id = ?', s.team.id)) }
    }, { write: true }],

    ['GET', '/api/team', (q, s) => ({
      id: s.team.id, name: s.team.name, role: s.team.role, members: db.all('select u.login, u.name, u.avatar, m.role from members m join users u on u.id = m.user where m.team = ? order by m.role desc, lower(u.login)', s.team.id),
      invites: s.team.role === 'owner' ? db.all('select role, created from invites where team = ? and used is null and created > ? order by created', s.team.id, iso(-7 * DAY)) : [],
    }), {}],
    ['POST', '/api/team/invite', (q, s) => {
      owner(s)
      const role = q.body.role ?? 'member', t = random()
      if (!['owner', 'member'].includes(role)) throw new Plain(400, 'The role is owner or member.')
      db.insert('invites', { token_hash: sha256(t), team: s.team.id, role, by_user: s.user.id, created: iso() })
      return { url: `${config.publicUrl}/join/${t}` }
    }, { write: true }],
    ['POST', '/api/team/remove', (q, s) => {
      const m = db.get('select m.*, u.login from members m join users u on u.id = m.user where m.team = ? and lower(u.login) = lower(?)', s.team.id, String(q.body.login ?? ''))
      if (m?.user !== s.user.id) owner(s)   // anyone may leave
      if (!m) throw missing()
      db.tx(() => {
        if (m.role === 'owner' && db.get(`select count(*) n from members where team = ? and role = 'owner'`, s.team.id).n < 2) throw new Plain(409, 'A team needs an owner.')
        db.run('delete from members where team = ? and user = ?', s.team.id, m.user)
        db.run('delete from access where user = ? and project in (select id from projects where team = ?)', m.user, s.team.id)
        db.event(s.team.id, null, 'team', `${m.login} is no longer in the team.`, iso())
      })
      return { ok: true }
    }, { write: true }],
    ['GET', '/api/stream', (q, s) => ({ stream: res => stream(q, res, s) }), { fresh: true }],
  ].map(([method, path, run, may]) => ({ method, run, may, match: new RegExp('^' + path.replace(':id', '([\\w-]{1,100})') + '$') }))

  const invite = t => db.get('select i.*, t.name from invites i join teams t on t.id = i.team where i.token_hash = ? and i.used is null and i.created > ?', sha256(t), iso(-7 * DAY)) ?? (() => { throw new Plain(404, 'This invite was used already, or is older than a week. Ask for a new one.') })()

  return {
    list: R, session, fresh,
    /** GitHub sends people back to /app with an installation number. Returns where to go next, or null when there is none. */
    async backFromGitHub(q, s) {
      const id = Number(q.query.get('installation_id'))
      if (!Number.isSafeInteger(id) || id <= 0) return null
      if (!s?.token) return { go: `/auth/github?next=${encodeURIComponent(`/app?installation_id=${id}`)}` }
      const f = opened(q, 'install'), asked = f && f.user === s.user.id && same(f.state, q.query.get('state'))
      let team = s.team.id
      // Without our own note they may have followed someone's link, so it only goes to a team that is theirs to decide about.
      if (asked && db.get('select 1 from members where team = ? and user = ?', f.team, s.user.id)) team = f.team
      else if (s.team.role !== 'owner') throw new Plain(403, 'An owner of the team has to connect projects.')
      try { await connect(s, id, team) } catch (e) { if (e instanceof Plain) throw e; log('connect', clean(e.message)); throw new Plain(502, 'GitHub did not answer. Reload the page to try again.') }
      return { go: '/app/projects', cookies: [cookie('install', '', 0)] }
    },
    close() { clearInterval(poll); for (const l of listeners) l.res.end() },
  }
}
