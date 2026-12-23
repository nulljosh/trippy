// The words, sums and sorting behind every screen. No page in here, so all of it can be tested on its own.
import { clean } from './dom.js'

const DAY = 864e5
export const TAKE_BACK_DAYS = 14
export const BY_HAND = 5   // fixes a team merges itself before auto-merge can be turned on

export const num = n => (Number(n) || 0).toLocaleString('en-US')
export const plural = (n, one, many = one + (/[sx]$/.test(one) ? 'es' : 's')) => `${num(n)} ${n === 1 ? one : many}`
export function money(cents) {
  const c = Math.round(Number(cents) || 0)
  return (c < 0 ? '-' : '') + '$' + (Math.abs(c) / 100).toLocaleString('en-US', { minimumFractionDigits: c % 100 ? 2 : 0, maximumFractionDigits: 2 })
}
export const usd = n => '$' + (Number(n) || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
/** "50", "$50" or "50.00" in cents. null when it is not an amount. */
export function cents(text) {
  const m = /^\$?\s*(\d{1,3}(?:,\d{3})+|\d{1,7})(?:\.(\d{1,2}))?$/.exec(String(text).trim())
  return m ? Number(m[1].replaceAll(',', '')) * 100 + Number((m[2] ?? '0').padEnd(2, '0')) : null
}

const time = iso => { const t = Date.parse(iso); return Number.isFinite(t) ? t : null }
export function day(iso, now = Date.now()) {
  const t = time(iso); if (t == null) return ''
  const same = Math.abs(t - now) < 180 * DAY
  return new Date(t).toLocaleDateString('en-US', { day: 'numeric', month: 'long', ...(same ? {} : { year: 'numeric' }) })
}
/** "2026-12" as "December 2026" */
export const monthName = m => /^\d{4}-\d\d$/.test(m ?? '') ? new Date(m + '-15T12:00:00Z').toLocaleDateString('en-US', { month: 'long', year: 'numeric', timeZone: 'UTC' }) : ''
/** [short, spoken]: ["8d", "8 days ago"] */
export function ago(iso, now = Date.now()) {
  const t = time(iso); if (t == null) return ['', '']
  const s = Math.max(0, (now - t) / 1000)
  for (const [size, letter, word] of [[604800, 'w', 'week'], [86400, 'd', 'day'], [3600, 'h', 'hour'], [60, 'm', 'minute']]) if (s >= size) { const n = Math.floor(s / size); return [n + letter, plural(n, word) + ' ago'] }
  return ['now', 'just now']
}
export function clock(seconds) {
  const s = Math.max(0, Math.floor(Number(seconds) || 0)), p = n => String(n).padStart(2, '0')
  return s >= 3600 ? `${Math.floor(s / 3600)}:${p(Math.floor(s / 60) % 60)}:${p(s % 60)}` : `${Math.floor(s / 60)}:${p(s % 60)}`
}
export function took(seconds) {
  const s = Math.round(Number(seconds) || 0)
  if (s < 60) return plural(s, 'second')
  const m = Math.round(s / 60)
  return m < 60 ? plural(m, 'minute') : `${plural(Math.floor(m / 60), 'hour')}${m % 60 ? ` ${plural(m % 60, 'minute')}` : ''}`
}
/** When work on it began: its own time, or that of the first thing it did after waiting in line. */
export const began = job => job?.started ?? job?.events?.find(e => e.kind !== 'queued')?.created ?? null
export const since = (job, now = Date.now()) => { const t = time(began(job)); return t == null ? null : (now - t) / 1000 }

export const shortRepo = repo => clean(repo).split('/').pop()
export const issueUrl = (repo, number) => /^[\w.-]+\/[\w.-]+$/.test(repo ?? '') && Number.isInteger(number) ? `https://github.com/${repo}/issues/${number}` : null

export const STEPS = [['setup', 'Set up', 'Getting the code and its packages'], ['write', 'Write the fix', 'Writing the fix'], ['test', 'Run the tests', 'Running the tests'], ['review', 'Last read', 'A second reader is checking it']]
/** 0 to 3 for the step it is at. 4 when all are behind it and the pull request is being opened. */
export const stepAt = step => step === 'push' ? 4 : Math.max(0, STEPS.findIndex(s => s[0] === step))

// state: [words, icon, colour]
export const STATES = {
  queued: ['In line', 'clock', 'quiet'], working: ['Being fixed', 'hammer', 'wait'], open: ['Ready to merge', 'pull', 'live'],
  merged: ['Merged', 'merged', 'merged'], closed: ['Closed', 'cross', 'quiet'], done: ['Nothing to change', 'check', 'quiet'],
  person: ['Needs you', 'person', 'wait'], failed: ['Not fixed', 'cross', 'bad'], stopped: ['Stopped', 'dash', 'quiet'], reverted: ['Taken back', 'undo', 'quiet']
}
export const stateOf = job => STATES[job?.state] ?? STATES.queued

/** What a fix costs, in one line. */
export function price(job, cost, now = Date.now()) {
  const c = job.charge
  if (job.state === 'open') return `${money(cost)} if you merge it. Free if you close it and do not use it.`
  if (['queued', 'working'].includes(job.state)) return `${money(cost)} if you merge it. Nothing for the try.`
  if (job.state === 'reverted') return 'Taken back. No charge.'
  if (job.state === 'closed' && c?.state === 'waiting') return `You closed it, and the same change was then used. ${money(c.cents)}, final on ${day(c.due, now)}.`
  if (job.state !== 'merged') return 'No charge.'
  if (!c || c.waived || !c.cents) return 'Free. It would have gone over your limit.'
  if (c.state === 'waiting') return `${money(c.cents)}, final on ${day(c.due, now)}.`
  if (c.state === 'dropped') return 'Charge dropped. You pay nothing.'
  return c.state === 'billed' ? `${money(c.cents)}, on your bill.` : `${money(c.cents)}, final.`
}

export function may(job, now = Date.now()) {
  const s = job.state, merged = time(job.merged)
  return {
    stop: s === 'queued' || s === 'working', merge: s === 'open', close: s === 'open',
    retry: ['closed', 'person', 'failed', 'stopped', 'reverted'].includes(s),
    takeback: ['merged', 'closed'].includes(s) && job.charge?.state === 'waiting' && (merged == null || now - merged < TAKE_BACK_DAYS * DAY)
  }
}

/** The lists on the Work page. An issue is shown once: under its newest try, or as waiting. */
export function piles(issues, jobs, project) {
  const out = { ready: [], now: [], waiting: [], strangers: [], stuck: [], done: [] }, seen = new Set()
  const name = x => `${x.repo}#${x.number}`
  for (const j of jobs) {
    if (project && j.repo !== project) continue
    if (seen.has(name(j)) && j.state !== 'merged') continue
    seen.add(name(j))
    out[j.state === 'open' ? 'ready' : ['queued', 'working'].includes(j.state) ? 'now' : ['person', 'failed'].includes(j.state) ? 'stuck' : 'done'].push(j)
  }
  out.now.sort((a, b) => (a.state === 'queued') - (b.state === 'queued') || String(a.created).localeCompare(String(b.created)))
  for (const i of issues) if (!i.job && !seen.has(name(i)) && (!project || i.repo === project)) out[i.trusted || i.approved ? 'waiting' : 'strangers'].push(i)
  return out
}

export const fits = me => Math.max(0, Math.floor((me?.used?.left ?? 0) / (me?.price || 500)))
export const isOwner = me => me?.team?.role === 'owner'

/** Why nothing new can start, and the one thing that clears it: { why, by: 'limit' | 'card' | 'open' | null }. null when it can. */
export function blocked(me, ready = 0) {
  if (!me) return null
  const why = me.blocked ? clean(me.blocked) : null, over = fits(me) < 1
  if (!why && !over) return null
  if (over && !why) return { by: 'limit', why: me.limit ? `Your ${money(me.limit)} limit for this month is taken.` : 'Nothing starts until you set a monthly limit.' }
  const by = /\blimit\b/i.test(why) && over ? 'limit' : /\bcard\b/i.test(why) && (!me.card || /\bupdate\b/i.test(why)) ? 'card' : /\b(merge|close|open|pull request)/i.test(why) && ready ? 'open' : over ? 'limit' : null
  return { by, why }
}

/** The tests, before and after, as [ok, words] each. null when there were none to run. */
export function testWords(tests) {
  if (!tests?.command && !tests?.before && !tests?.after?.length) return null
  const say = t => !t ? [null, 'Not run'] : t.failed ? [false, `${num(t.failed)} failed, ${num(t.passed)} passed`] : t.ok === false ? [false, 'Did not pass'] : [true, t.passed ? `${num(t.passed)} passed` : 'Passed']
  const after = [tests.after ?? []].flat()
  return { command: tests.command, before: say(tests.before), after: say(after.find(t => !t.ok) ?? after.at(-1)), runs: after.length, proof: Boolean(tests.proof) }
}

export const chargeWords = (c, now) => c.waived || !c.cents ? ['Free, over your limit', 'quiet'] : c.state === 'dropped' ? ['Dropped, you pay nothing', 'quiet']
  : c.state === 'waiting' ? [`Final on ${day(c.due, now)}`, 'wait'] : c.state === 'billed' ? ['Billed', 'merged'] : ['Final, on the next bill', 'merged']
