// The app: which page is open, the menu around it, and the news that comes in.
import { h, icon, morph, clean } from './dom.js'
import { store, listen, tell, load, loadJob, refresh, put, stream } from './api.js'
import { ui, toast, blank, failed, loading } from './ui.js'
import { say, TERMS } from './parts.js'
import { clock, num, piles, shortRepo, stateOf } from './words.js'
import { work } from './work.js'
import { starting, start } from './start.js'
import { projects } from './projects.js'
import { money } from './money.js'
import { team, face, teamPick, signOut } from './team.js'

const PAGES = [['/app', 'Work', 'issue'], ['/app/projects', 'Projects', 'folder'], ['/app/money', 'Money', 'money'], ['/app/team', 'Team', 'team']]
const NEEDS = { '/app': ['issues', 'jobs', 'projects'], '/app/projects': ['projects'], '/app/money': ['money', 'jobs'], '/app/team': ['team'] }
const fixId = () => { const m = /^\/app\/fix\/([^/]+)$/.exec(ui.path); try { return m && decodeURIComponent(m[1]) } catch { return null } }
const top = () => document.getElementById(fixId() ? 'fix-top' : 'top')
const page = () => fixId() ? '/app' : PAGES.some(p => p[0] === ui.path) ? ui.path : null

/** Opens a page of the app. With no address it only draws again. */
export function go(to, back = false) {
  if (!to) return redraw()
  if (!back) history.pushState(null, '', to)
  const before = ui.path; read()
  for (const n of NEEDS[page()] ?? []) if (!store[n] || n === 'money' || n === 'team') load(n).catch(() => {})
  if (fixId()) loadJob(fixId()).catch(() => {})
  draw()
  if (before !== ui.path) { if (!back) { scrollTo(0, 0); document.querySelector('.work-pane')?.scrollTo(0, 0) } top()?.focus({ preventScroll: true }) }
}
function read() { ui.path = location.pathname.replace(/\/$/, '') || '/app'; if (!fixId()) ui.project = new URLSearchParams(location.search).get('project') }

function side() {
  const { me } = store, here = page(), p = piles(store.issues ?? [], store.jobs ?? [])
  const on = (store.projects ?? []).filter(x => x.on), count = r => (store.issues ?? []).filter(i => i.repo === r && !i.job).length
  const nav = PAGES.map(([to, name, pic]) => h('a', { href: to, 'aria-current': here === to && !(to === '/app' && ui.project) ? 'page' : null }, icon(pic), h('span', '', name), to === '/app' && p.ready.length > 0 && h('span', 'badge', num(p.ready.length), h('span', 'sr', ' ready to merge'))))
  return [h('a', { class: 'brand', href: '/app' }, h('img', { src: '/icon.svg', alt: '', width: 26, height: 26 }), h('span', '', 'Trippy')), h('nav', { class: 'tabs', 'aria-label': 'Main' }, nav),
    on.length > 1 && h('nav', { class: 'repos', 'aria-label': 'Projects' }, h('h2', '', 'Projects'), on.slice(0, 40).map(x => h('a', { key: x.id, href: `/app?project=${encodeURIComponent(x.repo)}`, 'aria-current': here === '/app' && ui.project === x.repo ? 'page' : null }, h('span', '', say(shortRepo(x.repo))), count(x.repo) > 0 && h('small', '', num(count(x.repo)), h('span', 'sr', ' waiting'))))),
    me && h('div', 'who', me.demo && h('p', 'demo', 'Demo. Nothing here is real.'), teamPick('team-side'), h('div', 'who-me', face(me.user), h('span', '', say(me.user.login)), h('button', { type: 'button', class: 'btn plain small', on: { click: signOut } }, 'Sign out')))]
}

// After signing in, GitHub sends people back to the page they were on.
const door = () => `/auth/github?next=${encodeURIComponent(location.pathname)}`
const signIn = title => h('div', 'gate', h('img', { src: '/icon.svg', alt: '', width: 56, height: 56 }), h('h1', { id: 'top', class: 'title', tabindex: '-1' }, title), h('p', 'dim', TERMS.code), h('a', { class: 'btn go', href: door() }, 'Connect GitHub'), h('a', { class: 'on', href: '/' }, 'What Trippy does'))

function body() {
  if (!store.me) return store.ended ? signIn('Sign in to see your work') : store.wrong.me ? failed('Trippy', store.wrong.me, () => first().then(listenIn)) : h('div', 'page', loading(6))
  switch (page()) {
    case '/app': return starting() && !fixId() ? start() : work(fixId())
    case '/app/projects': return projects()
    case '/app/money': return money()
    case '/app/team': return team()
    default: return h('div', 'page', blank('search', 'There is no page here', '', h('a', { class: 'btn quiet', href: '/app' }, 'Go to Work')))
  }
}
function strip() {
  if (store.ended && store.me) return h('div', 'strip', h('span', '', 'You are signed out. What you see may be old.'), h('a', { href: door() }, 'Sign in'))
  if (store.offline) return h('div', 'strip', h('span', '', store.at ? `No connection. This is how it was at ${new Date(store.at).toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' })}.` : 'No connection.'), h('button', { type: 'button', on: { click: () => catchUp() } }, 'Try again'))
}

let asked = false
function redraw() { if (!asked) { asked = true; queueMicrotask(draw) } }
ui.redraw = redraw
function draw() {
  asked = false
  const out = document.body, gate = !store.me
  out.classList.toggle('gated', gate); out.classList.toggle('on-fix', Boolean(fixId()))
  morph(document.getElementById('side'), gate ? [] : side())
  morph(document.getElementById('strip'), strip() ?? [])
  morph(document.getElementById('main'), body())
  const job = fixId() && (store.detail[fixId()] ?? store.jobs?.find(j => j.id === fixId()))
  document.title = `${job ? clean(job.title).slice(0, 80) : PAGES.find(p => p[0] === page())?.[1] ?? 'Not here'}. Trippy`
}

// A fix that is going has its latest line and code on its own address, so it is read again when it changes.
const later = {}
const soon = id => { later[id] ??= setTimeout(() => { delete later[id]; loadJob(id).catch(() => {}) }, 250) }
const watched = job => job.id === fixId() || (page() === '/app' && job.state === 'working')
function look() { (store.jobs ?? []).filter(j => j.state === 'working').slice(0, 4).forEach(j => { if (!store.detail[j.id] && !store.wrong['job ' + j.id]) soon(j.id) }) }

const first = () => { store.wrong = {}; return refresh('me').then(() => store.me && Promise.allSettled([refresh(...new Set(['jobs', 'issues', 'projects', ...NEEDS[page()] ?? []])), fixId() && loadJob(fixId())])).then(look) }
const catchUp = () => store.me ? refresh(...new Set(['me', 'jobs', 'issues', ...NEEDS[page()] ?? []])).then(() => { (store.jobs ?? []).filter(watched).slice(0, 4).forEach(j => soon(j.id)) }) : first()

read(); listen(redraw); draw()
document.addEventListener('click', e => {
  const a = e.target.closest?.('a[href^="/app"]')
  if (!a || e.defaultPrevented || e.button || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return
  e.preventDefault(); go(a.getAttribute('href'))
})
addEventListener('popstate', () => go(location.pathname + location.search, true))
setInterval(() => { for (const el of document.querySelectorAll('[data-since]')) el.textContent = clock((Date.now() - Date.parse(el.dataset.since)) / 1000) }, 1000)
setInterval(() => { if (store.me && !store.ended && document.visibilityState === 'visible') refresh('issues') }, 60000)

// Skipping the menu on the page of a fix also skips the list beside it.
document.querySelector('.skip').addEventListener('click', e => { if (fixId() && top()) { e.preventDefault(); top().focus() } })

let live = false
const listenIn = () => { if (live || !store.me) return; live = true
  stream({
    job(job) {
      const old = store.jobs?.find(j => j.id === job.id); put(job)
      if (watched(job)) soon(job.id)
      if (old?.state !== job.state) { refresh('issues', 'me'); if (['open', 'person', 'failed'].includes(job.state) && old) toast(`${stateOf(job)[0]}: ${clean(job.title)}`) }
      tell()
    },
    me() { refresh('me', ...(page() === '/app/money' ? ['money'] : [])) },
    open: catchUp, poll: catchUp
  })
}
first().then(() => {
  // GitHub brings a new team back to Projects. Until its first fix, the three steps are the better place.
  if (starting() && ui.path === '/app/projects') { history.replaceState(null, '', '/app'); read(); draw() }
  listenIn()
})
