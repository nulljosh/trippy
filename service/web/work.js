// Work: what is ready, what is being fixed, what waits. And the page of one fix.
import { h, icon, clean, safeUrl } from './dom.js'
import { store, call, loadJob, refresh } from './api.js'
import { ui, act, ask, send, head, loading, failed, blank, notice } from './ui.js'
import { say, where, ticking, steps, doing, diff, fix, link, button, hidden, row } from './parts.js'
import { piles, plural, num, money, price, may, blocked, isOwner, issueUrl } from './words.js'
import { go } from './app.js'

const at = id => `/app/fix/${encodeURIComponent(id)}`
export const full = job => ({ ...job, ...store.detail[job.id] })

// Trying again makes a new try with its own page, so the answer says where to go.
const post = (job, what, words) => act(`${what} ${job.id}`, async () => { const got = await call(`/api/jobs/${encodeURIComponent(job.id)}/${what}`, {}); if (got?.id && got.id !== job.id) { await refresh('jobs', 'issues', 'me'); return go(at(got.id)) } await Promise.allSettled([loadJob(job.id), refresh('jobs', 'me', 'issues')]) }, words)

export async function startFix(issue) {
  const stranger = !issue.trusted && !issue.approved
  const ok = await act('fix ' + issue.id, async () => { const got = await call(`/api/issues/${encodeURIComponent(issue.id)}/fix`, stranger ? { yes: true } : {}); await refresh('jobs', 'issues', 'me'); return got }, 'Started.')
  return ok && (store.jobs?.find(j => j.id === ok.id) ?? store.jobs?.find(j => j.repo === issue.repo && j.number === issue.number))
}
const fixAll = () => act('all', async () => { const id = store.projects?.find(p => p.repo === ui.project)?.id; const got = await call('/api/fix-all', id ? { project: id } : {}); await refresh('jobs', 'issues', 'me'); return got },
  got => [got.queued ? `${plural(got.queued, 'fix')} started.` : 'Nothing was started.', got.skipped ? `${num(got.skipped)} left for later${got.why ? ': ' + clean(got.why) : '.'}` : !got.queued && got.why ? clean(got.why) : ''].filter(Boolean).join(' '))

/** Why nothing new can start, with the one button that clears it. */
export function stopped(ready) {
  const b = blocked(store.me, ready.length); if (!b) return null
  const own = isOwner(store.me), next = ready[0]
  const way = b.by === 'open' && next ? h('a', { class: 'btn quiet', href: at(next.id) }, 'Read the next fix')
    : b.by === 'card' && own ? send('card', store.me.card ? 'Update the card' : 'Add a card', 'quiet', addCard) : b.by === 'limit' && own ? h('a', { class: 'btn quiet', href: '/app/money' }, store.me.limit ? 'Raise the limit' : 'Set a limit') : null
  return notice('wait', 'clock', [say(b.why), (b.by === 'card' || b.by === 'limit') && !own ? ' Ask an owner of the team.' : ''], way)
}
export const addCard = () => act('card', async () => {
  const { url } = await call('/api/money/card', {}), to = new URL(url, location.href)
  if (to.protocol !== 'https:' && to.origin !== location.origin) throw new Error('The card page has a wrong address.')
  location.assign(to.href)
})

const jobRow = (job, here) => h('li', { key: job.id }, row(full(job), { href: at(job.id), here: job.id === here, price: store.me?.price }))
function issueRow(issue, stop, main) {
  const own = issue.trusted || issue.approved, url = safeUrl(issue.url) ?? issueUrl(issue.repo, issue.number)
  return h('li', { key: 'i' + issue.id }, h('div', 'row', icon('issue', own ? 'live' : 'wait'),
    h('span', 'row-main', url ? link(url, 'row-title', say(issue.title)) : h('span', 'row-title', say(issue.title)), h('span', 'row-sub', where(issue), !own && [', from ', say(issue.author)])),
    !stop && send('fix ' + issue.id, own ? 'Fix' : 'Yes, fix it', main === 'first' ? 'go small' : 'quiet small', async () => { const job = await startFix(issue); if (job && main) go(at(job.id)) }, { 'aria-label': `${own ? 'Fix' : 'Yes, fix'} ${clean(issue.title)}` })))
}
export const STRANGERS = 'Written by people outside your team. Read each one first: the text of an issue can try to mislead Trippy.'
export const issueRows = (issues, main) => h('ul', 'rows', issues.map((i, n) => issueRow(i, false, main && (n ? 'rest' : 'first'))))

const FEW = 30
function group(name, title, list, draw, more = {}) {
  if (!list.length) return null
  const shown = ui.all[name] ? list : list.slice(0, more.few ?? FEW), id = 'g-' + name
  return h('section', { key: name, 'aria-labelledby': id, class: 'group' }, h('h2', { id }, title, ' ', h('span', '', num(list.length))), more.note && h('p', 'note-line', more.note), h('ul', 'rows', shown.map(draw)),
    shown.length < list.length && button(`Show ${num(list.length - shown.length)} more`, 'plain', () => { ui.all[name] = true; go() }))
}

function list(here) {
  const { me, issues, jobs, projects } = store
  if (!jobs || !issues) return store.wrong.jobs || store.wrong.issues ? failed('your work', store.wrong.jobs ?? store.wrong.issues, () => refresh('jobs', 'issues', 'projects', 'me')) : [head('Work'), loading(6)]
  const words = ui.find.trim().toLowerCase(), hit = x => !words || `${x.title} ${x.repo} #${x.number}`.toLowerCase().includes(words)
  const p = piles(issues, jobs, ui.project), stop = stopped(p.ready.length ? p.ready : jobs.filter(j => j.state === 'open')), total = issues.length + jobs.length
  for (const k in p) p[k] = p[k].filter(hit)
  const open = p.waiting.length + p.strangers.length, names = projects?.filter(x => x.on).map(x => x.repo) ?? []
  const none = !Object.values(p).some(l => l.length)
  return [
    head('Work', none ? '' : open || p.ready.length ? `${plural(open, 'issue')} waiting, ${num(p.ready.length)} ready to merge` : 'Nothing waiting. New issues on GitHub show up here.', !stop && p.waiting.length > 1 && send('all', 'Fix all', here ? 'quiet' : 'go', fixAll)),
    me?.demo && h('p', 'demo phone-only', 'Demo. Nothing here is real.'),
    me && me.installed === false && notice('wait', 'warn', 'Trippy can no longer reach your projects on GitHub.', h('a', { class: 'btn quiet', href: '/install' }, 'Connect again')),
    stop,
    (names.length > 1 || total > 8) && h('div', 'filter',
      names.length > 1 && h('label', 'pick', hidden('Project'), h('select', { on: { change: e => go(e.target.value ? `/app?project=${encodeURIComponent(e.target.value)}` : '/app') } }, h('option', { value: '', selected: !ui.project }, 'All projects'), names.map(n => h('option', { value: n, selected: ui.project === n }, clean(n))))),
      total > 8 && h('label', 'find', icon('search'), hidden('Search'), h('input', { type: 'search', placeholder: 'Search', value: ui.find, autocomplete: 'off', on: { input: e => { ui.find = e.target.value; go() } } }))),
    group('ready', 'Ready to merge', p.ready, j => jobRow(j, here)),
    group('now', 'Being fixed now', p.now, j => jobRow(j, here)),
    group('stuck', 'Not fixed', p.stuck, j => jobRow(j, here)),
    group('waiting', 'Waiting', p.waiting, i => issueRow(i, stop)),
    group('strangers', 'From strangers', p.strangers, i => issueRow(i, stop), { note: STRANGERS }),
    group('done', 'Done', p.done, j => jobRow(j, here), { few: 10 }),
    none && (words ? blank('search', 'Nothing found', `No issue has \u201c${clean(ui.find).slice(0, 60)}\u201d in it.`) : blank('check', 'No open issues', 'New issues on GitHub show up here.'))
  ]
}

function nowPane() {
  const p = piles(store.issues ?? [], store.jobs ?? [], ui.project), working = p.now.filter(j => j.state === 'working').map(full), line = p.now.length - working.length
  if (!store.jobs) return loading(3)
  if (working.length) return [h('h2', 'title', 'Being fixed now'), line > 0 && h('p', 'dim', `${num(line)} more in line`), working.map(j => h('article', { key: j.id, class: 'card' },
    h('div', 'card-top', h('div', '', h('h3', '', h('a', { href: at(j.id) }, say(j.title))), h('p', 'dim', where(j))), ticking(j)), steps(j), h('p', { translate: 'no' }, say(doing(j))), j.diff && diff(j.diff)))]
  if (p.ready.length) return blank('pull', p.ready.length === 1 ? 'One fix is ready to merge' : `${num(p.ready.length)} fixes are ready to merge`, 'Read the change, then merge it or close it.', h('a', { class: 'btn quiet', href: at(p.ready[0].id) }, 'Read the next fix'))
  if (line) return blank('clock', `${plural(line, 'fix')} in line`, 'The first one starts in a moment.')
  return blank('hammer', 'Nothing is being fixed', p.waiting.length ? 'Pick an issue from the list.' : 'New issues on GitHub show up here.')
}

function bar(job) {
  const can = may(job), key = w => `${w} ${job.id}`, cost = money(store.me?.price ?? 500), stop = can.retry && stopped((store.jobs ?? []).filter(j => j.state === 'open'))
  const ends = [
    can.stop && send(key('stop'), 'Stop', 'quiet', () => post(job, 'stop', 'Stopped. No charge.')),
    can.close && send(key('close'), 'Close', 'quiet', () => post(job, 'close', 'Closed. No charge.')),
    can.merge && send(key('merge'), 'Merge', 'go', () => post(job, 'merge', 'Merged.')),
    can.retry && !stop && send(key('retry'), 'Try again', 'go', () => post(job, 'retry', 'Started again.')),
    can.takeback && send(key('takeback'), 'Take back', 'quiet', () => ask({ title: 'Take this fix back?', text: `You do not pay the ${money(job.charge?.cents ?? store.me?.price)}. The change stays in your project until you undo it on GitHub.`, yes: 'Take back', bad: true, go: () => post(job, 'takeback', 'Taken back. No charge.') }))
  ].filter(Boolean)
  return h('footer', { class: 'bar', key: 'bar' }, stop || h('p', 'dim', price(job, store.me?.price)), ends.length > 0 && h('div', 'ends', ends))
}

function fixPane(id) {
  const known = store.jobs?.find(j => j.id === id), detail = store.detail[id], wrong = store.wrong['job ' + id]
  const job = known || detail ? { ...known, ...detail } : null
  if (job) job.body ??= store.issues?.find(i => i.id === job.issue)?.body
  if (!job || (wrong?.status === 404 && !detail)) return wrong ? wrong.status === 404 ? blank('search', 'This fix is not here', 'It may belong to another team.', h('a', { class: 'btn quiet', href: '/app' }, 'Back to Work')) : failed('this fix', wrong, () => loadJob(id).catch(() => {})) : loading(5)
  return [h('div', { class: 'fix', key: 'fix ' + id }, fix(job, { id: 'fix-top' }), !detail && (wrong ? failed('the code', wrong, () => loadJob(id).catch(() => {})) : loading(3))), bar(job)]
}

export function work(id) {
  return h('div', `work ${id ? 'one' : ''}`,
    h('div', { class: 'work-list', key: 'list' }, list(id)),
    h('div', { class: 'work-pane', key: 'pane' }, id && h('a', { class: 'back', href: ui.project ? `/app?project=${encodeURIComponent(ui.project)}` : '/app' }, icon('back'), 'Work'), id ? fixPane(id) : nowPane()))
}
