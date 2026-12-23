// Talks to the server and keeps what it said. Every page draws from `store`; every change calls the listeners.
export const store = { me: undefined, issues: undefined, jobs: undefined, projects: undefined, money: undefined, team: undefined, detail: {}, wrong: {}, offline: false, ended: false, at: null }

const listeners = new Set()
export const listen = fn => listeners.add(fn)
export const tell = () => { for (const fn of listeners) fn() }

export class Fault extends Error { constructor(words, status) { super(words); this.status = status } }

const PLAIN = { 403: 'You are not allowed to do that. Ask an owner of the team.', 404: 'That is not here any more.', 429: 'Too many tries. Wait a minute.' }

/** GET, or POST when there is a body. Throws a Fault with words fit to show. */
export async function call(path, body, again = true) {
  let res
  try {
    res = await fetch(path, { method: body ? 'POST' : 'GET', credentials: 'same-origin', cache: 'no-store', headers: { accept: 'application/json', ...(body ? { 'content-type': 'application/json', 'x-csrf': store.me?.csrf ?? '' } : {}) }, body: body && JSON.stringify(body) })
  } catch { store.offline = true; tell(); throw new Fault('No connection. Nothing was changed.', 0) }
  if (store.offline) { store.offline = false; tell() }
  const data = await res.json().catch(() => null)
  if (res.status === 401) { store.ended = true; tell(); throw new Fault('You are signed out. Sign in to go on.', 401) }
  if (res.status === 403 && body && again) {   // signed in again in another tab: the old key no longer fits
    const old = store.me?.csrf; await load('me').catch(() => {})
    if (store.me?.csrf !== old) return call(path, body, false)
  }
  if (!res.ok) throw new Fault(typeof data?.error === 'string' && data.error ? data.error : PLAIN[res.status] ?? 'Something went wrong on our side. Try again.', res.status)
  if (data === null) throw new Fault('The answer could not be read. Try again.', res.status)
  return data
}

const PATHS = { me: '/api/me', issues: '/api/issues', jobs: '/api/jobs', projects: '/api/projects', money: '/api/money', team: '/api/team' }
const LISTS = ['issues', 'jobs', 'projects']

/** Reads one thing again. What was there stays on screen when it fails, with the reason in store.wrong. */
export async function load(name) {
  try {
    const data = await call(PATHS[name])
    store[name] = LISTS.includes(name) ? (Array.isArray(data) ? data : []) : name === 'team' && Array.isArray(data) ? { members: data } : data
    delete store.wrong[name]; store.at = Date.now()
  } catch (e) { store.wrong[name] = e; throw e } finally { tell() }
}
export const refresh = (...names) => Promise.allSettled(names.map(load))

const asked = {}
export async function loadJob(id) {
  const turn = asked[id] = (asked[id] ?? 0) + 1
  try { const job = await call(`/api/jobs/${encodeURIComponent(id)}`); if (turn === asked[id]) { store.detail[id] = job; put(job) } delete store.wrong['job ' + id] }
  catch (e) { store.wrong['job ' + id] = e; throw e } finally { tell() }
}

/** A changed job, from the stream or a reload. Its diff and history stay with the page that asked for them. */
export function put(job) {
  if (!job?.id) return
  const { diff, events, ...rest } = job
  if (store.jobs) { const at = store.jobs.findIndex(j => j.id === job.id); if (at < 0) store.jobs.unshift(rest); else store.jobs[at] = { ...store.jobs[at], ...rest } }
  if (store.detail[job.id]) store.detail[job.id] = { ...store.detail[job.id], ...job }
}

/** Live news. While the stream is down, `on.poll` runs every few seconds instead. */
export function stream(on) {
  let es, poll, again, wait = 1000, started = false
  const seen = () => document.visibilityState === 'visible'
  const slow = () => { poll ??= setInterval(() => { if (seen() && !store.ended) on.poll() }, 5000) }
  const start = () => {
    clearTimeout(again); es?.close()
    if (store.ended || typeof EventSource === 'undefined') return slow()
    es = new EventSource('/api/stream')
    const late = setTimeout(slow, 4000)   // a proxy that holds the stream back
    es.onopen = () => { clearTimeout(late); clearInterval(poll); poll = undefined; wait = 1000; if (started) on.open(); started = true }   // what was missed while it was down
    es.onerror = () => { clearTimeout(late); started = true; slow(); if (es.readyState === 2) { again = setTimeout(start, wait); wait = Math.min(wait * 2, 60000) } }
    const read = fn => e => { try { fn(JSON.parse(e.data)) } catch { /* a line that is not JSON changes nothing */ } }
    es.addEventListener('job', read(on.job)); es.addEventListener('me', () => on.me())
  }
  start()
  addEventListener('online', start)
  addEventListener('offline', () => { store.offline = true; tell() })
  document.addEventListener('visibilitychange', () => { if (seen() && !store.ended) on.poll() })
}
