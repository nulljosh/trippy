// Who owes what. Whole cents everywhere, and every rule is checked inside the transaction that acts on it.
import { newId } from './db.js'
import { log } from './config.js'

// ponytail: judged by the file's path, and sized once, when the pull request is opened.
const TEST = /(^|\/)(tests?|specs?|__tests__|[^/]*Tests)\/|[._-](test|spec)\.|Tests?\.\w+$|(^|\/)test_/
/** What a fix costs if merged, by the lines it changes outside tests: up to 30, up to 200, more. */
export function priceOf(diff) {
  let n = 0, counted = false, body = false
  for (const l of String(diff).split('\n')) {
    if (l.startsWith('diff --git ')) { counted = !TEST.test(l.slice(l.lastIndexOf(' b/') + 3).replace(/"$/, '')); body = false }
    else if (l.startsWith('@@')) body = true
    else if (body && counted && (l[0] === '+' || l[0] === '-')) n++
  }
  return n <= 30 ? 300 : n <= 200 ? 800 : 2000
}

export const WINDOW = 14 * 864e5
export const month = d => new Date(d).toISOString().slice(0, 7)
const start = d => month(d) + '-01T00:00:00.000Z'
const dollars = c => '$' + (c / 100).toFixed(c % 100 ? 2 : 0)

/**
 * What of the monthly limit is taken. Everything still inside its 14 days counts, whatever month it merged in, together with what
 * became due this month. A charge is billed in the month it becomes due, so a bill can never be more than the limit.
 */
export function used(db, team, now, { except = '', states = ['queued', 'working', 'open'] } = {}) {
  const c = db.get(`select coalesce(sum(case when state in ('due','billed') and due >= ? then cents end), 0) charged, coalesce(sum(case when state = 'waiting' then cents end), 0) waiting from charges where team = ?`, start(now), team.id)
  const { open } = db.get(`select coalesce(sum(cents), 0) open from jobs where team = ? and id <> ? and state in (${states.map(() => '?')})`, team.id, except, ...states)
  return { ...c, open, left: Math.max(0, team.limit_cents - c.charged - c.waiting - open) }
}

/** Why the money limit has no room for one more fix, or null. */
export function noRoom(db, team, now, o) {
  if (!team.limit_cents) return 'Set a monthly limit first. Nothing starts without one.'
  const u = used(db, team, now, o)
  if (u.left >= team.price_cents) return null
  return `Your monthly limit of ${dollars(team.limit_cents)} is taken: ${dollars(u.charged)} charged, ${dollars(u.waiting)} waiting and ${dollars(u.open)} in fixes that are still open.`
}

/**
 * Rule 11. Tries that nobody pays for cost us money, so they are counted by who is behind them: this team, every team the same person
 * made, and every team that ever worked on the same GitHub accounts. A new team or a new installation starts no new allowance.
 */
function tries(db, team, now, except = '') {
  return db.get(`with mine as (select j.id, j.state, j.pr, j.cost_usd, coalesce(j.started, j.created) created, c.cents, c.state charge, c.waived, c.created charged from jobs j left join charges c on c.job = j.id
      where j.id <> ? and (j.team in (select id from teams where creator = ?) or j.account in (select account_id from installs where team = ?)))
    select coalesce(sum(state in ('working','open')), 0) open, coalesce(sum(state = 'merged' and (charge <> 'dropped' or waived = 1)), 0) merged, coalesce(sum(pr is not null or state = 'working'), 0) fixes,
      coalesce(sum(case when created >= ? and (charge is null or charge = 'dropped') then cost_usd end), 0) unpaid, coalesce(sum(case when charged >= ? and charge <> 'dropped' then cents end), 0) paid from mine`,
    except, team.creator, team.id, start(now), start(now))
}

/** Why nothing new can start now, in plain words, or null. A queued job waits for as long as this says something. */
export function blocked(db, config, team, now, { except } = {}) {
  if (team.paused) return team.paused
  const no = noRoom(db, team, now, { except, states: ['working', 'open'] })
  if (no) return no
  const t = tries(db, team, now, except), most = Math.min(config.maxOpen, config.freeOpen + t.merged)
  if (config.stripe.key && !team.stripe_ready && t.fixes >= config.noCardFixes) return `The first ${config.noCardFixes} fixes need no card. Add one to go on.`
  if (t.open >= most) return `${most} ${most === 1 ? 'pull request is' : 'pull requests are'} open, which is the most you can have for now. Merge or close one to go on. Each fix you merge adds one more, up to ${config.maxOpen}.`
  if (t.unpaid >= config.freeCostUsd + t.paid / 100) return 'Many tries this month ended without a merged fix, so new ones wait. Merge a fix that is open, or wait for next month.'
  return null
}

export const mergedByHand = (db, team) => db.get(`select count(*) n from jobs where team = ? and state = 'merged' and by_hand = 1`, team).n
export const HANDS = 5   // merges by hand before auto-merge can be turned on

/** A pull request that Trippy opened is merged. However often GitHub says so, there is one charge. True the first time. */
export function merged(ctx, jobId, { sha, at, byHand, words }) {
  const { db } = ctx, now = ctx.now()
  return db.tx(() => {
    const job = db.get('select * from jobs where id = ?', jobId)
    if (!job?.pr || !['open', 'closed'].includes(job.state)) return false
    const team = db.get('select * from teams where id = ?', job.team), when = new Date(at ?? now).toISOString()
    db.run(`update jobs set state = 'merged', merge_sha = ?, merged = ?, closed = null, by_hand = ?, why = null, step = null where id = ?`, sha, when, byHand, job.id)
    // Asked with this job out of the way, because it is what is being paid for now. Other open fixes do not matter: they are not merged yet.
    const u = used(db, team, now, { states: ['none'] }), free = u.charged + u.waiting + job.cents > team.limit_cents
    db.insert('charges', {
      id: newId(), team: job.team, job: job.id, cents: job.cents, state: free ? 'dropped' : 'waiting', waived: free, created: now.toISOString(),
      due: new Date(+now + WINDOW).toISOString(),   // from when we heard, so a late message takes no days away from the customer
      dropped: free ? now.toISOString() : null, reason: free ? 'It would have passed your limit, so it is free.' : null,
    })
    db.event(job.team, job.id, 'merged', (words || (byHand ? 'Merged.' : 'Merged by Trippy, because auto-merge is on.')) + (free ? ' It would have passed your limit, so it is free.' : ` ${dollars(job.cents)} is charged in 14 days if it stays in.`), now.toISOString())
    return true
  })
}

/** The fix is gone again, or the customer wants the money back. After 14 days the charge stays. Returns whether a charge was dropped. */
export function takeBack(ctx, jobId, { reverted, reason, inTime }) {
  const { db } = ctx, now = ctx.now(), iso = now.toISOString()
  return db.tx(() => {
    const job = db.get('select * from jobs where id = ?', jobId), c = db.get('select * from charges where job = ?', jobId)
    if (!job || job.state !== 'merged') return false
    // The clock decides, not whether the daily tick has already been round.
    const drop = c && ['waiting', 'due'].includes(c.state) && !c.bill && (inTime || c.due > iso)
    if (drop) db.run(`update charges set state = 'dropped', dropped = ?, reason = ? where id = ?`, iso, reason, c.id)
    if (reverted) db.run(`update jobs set state = 'reverted', why = ? where id = ?`, reason, job.id)
    if (drop || reverted) db.event(job.team, job.id, reverted ? 'reverted' : 'takeback', reason + (drop ? ' You pay nothing for it.' : ''), iso)
    return Boolean(drop)
  })
}

/** Run often, does something once: moves what has waited 14 days to due, and sends the bills of months that are over. */
export async function tick(ctx) {
  const { db } = ctx, now = ctx.now(), iso = now.toISOString()
  for (const c of db.all(`select c.id, c.job from charges c where c.state = 'waiting' and c.due <= ? order by c.due`, iso)) {
    // A revert whose webhook got lost still counts, so look once more before asking for money.
    try { if (await ctx.revertedInTime?.(c.job)) continue } catch (e) { log('could not look for a revert', c.job, e.message) }
    db.run(`update charges set state = 'due' where id = ? and state = 'waiting'`, c.id)
  }
  // One bill a month for a team, with a line for each fix, so the card fee is paid once.
  for (const r of db.all(`select distinct team, substr(due, 1, 7) month from charges where state = 'due' and bill is null and due < ? order by 2`, start(now))) {
    db.tx(() => {
      const sum = db.get(`select sum(cents) cents from charges where team = ? and state = 'due' and bill is null and substr(due, 1, 7) = ?`, r.team, r.month).cents
      let bill = db.get('select * from bills where team = ? and month = ?', r.team, r.month)
      if (!sum || (bill && bill.state !== 'new')) return
      if (!bill) db.insert('bills', { id: (bill = { id: newId() }).id, team: r.team, month: r.month, cents: 0, state: 'new', created: iso })
      if (bill.invoice) return   // already being written at Stripe
      db.run('update bills set cents = cents + ? where id = ?', sum, bill.id)
      db.run(`update charges set bill = ? where team = ? and state = 'due' and bill is null and substr(due, 1, 7) = ?`, bill.id, r.team, r.month)
    })
  }
  if (ctx.stripe) for (const b of db.all(`select id from bills where state in ('new','sent') order by created`)) {
    try { await ctx.stripe.send(b.id) } catch (e) { log('bill not sent, will try again', b.id, e.message) }
  }
  const old = new Date(now - 90 * 864e5).toISOString()
  db.run('delete from deliveries where created < ?', old)
  db.run('delete from sessions where expires < ?', iso)
  db.run('delete from feed where seq < (select max(seq) from feed) - 5000')
}

export function moneyPage(ctx, team, jobRows) {
  const { db } = ctx, now = ctx.now(), u = used(db, team, now)
  const s = db.get(`select coalesce(sum(case when waived = 0 then cents end), 0) dropped, coalesce(sum(case when waived = 1 then cents end), 0) waived from charges where team = ? and state = 'dropped' and dropped >= ?`, team.id, start(now))
  return {
    price: team.price_cents, limit: team.limit_cents, month: { charged: u.charged, waiting: u.waiting, dropped: s.dropped, waived: s.waived },
    charges: jobRows.map(c => ({ id: c.id, repo: c.repo, number: c.number, title: c.title, prUrl: c.pr_url, cents: c.cents, state: c.state, waived: Boolean(c.waived), reason: c.reason, created: c.created, due: c.due })),
    bills: db.all('select id, month, cents, state, url, created from bills where team = ? order by month desc', team.id),
  }
}
