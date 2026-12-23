// The sample on the front page: the same rows and the same fix page as the app, with made-up projects and no server.
import { h, morph } from './dom.js'
import { fix, row, button, say, where } from './parts.js'
import { icon } from './dom.js'
import { price, clock } from './words.js'

const COST = 500, DAY = 864e5, now = Date.now(), at = ms => new Date(now - ms).toISOString()
const pass = (command, before, after, proof = true) => ({ command, before: { ok: !before[1], passed: before[0], failed: before[1] }, after: [1, 2].map(() => ({ ok: true, passed: after, failed: 0 })), proof })
const step = (...lines) => lines.map(text => ({ text, created: at(0) }))
const jobs = [
  { id: 1, repo: 'harbour', number: 9, title: 'Settings sheet cuts off its last row on a small phone', state: 'open', created: at(3 * 36e5), seconds: 412, tests: pass('swift test', [41, 1], 43),
    body: 'On the smallest iPhone the Settings sheet stops at Notifications. There is no way to reach Sign out below it.',
    summary: 'The sheet had a fixed height, so a small phone cut off the last row. It now takes the height it has, and scrolls when the rows do not fit.',
    review: { verdict: 'merge', why: 'Nothing else in the view changed, and the new test covers the smallest phone.' },
    diff: 'diff --git a/Sources/Settings.swift b/Sources/Settings.swift\n--- a/Sources/Settings.swift\n+++ b/Sources/Settings.swift\n@@ -31,4 +31,4 @@ struct Settings {\n     var body: some View {\n-        VStack { rows }\n-            .frame(height: 420)\n+        ScrollView { VStack { rows } }\n+            .frame(maxHeight: .infinity)\n     }\n' },
  { id: 2, repo: 'ferry', number: 31, title: 'Search misses names with accents', state: 'working', step: 'test', started: at(195000), created: at(4e5),
    body: 'Searching for Jose does not find José.', summary: '',
    done: { seconds: 268, tests: pass('swift test', [58, 1], 60), summary: 'The search compared letters one by one, so an accent made a name different. It now looks past accents and capitals.', review: { verdict: 'merge', why: 'Small, and the new test fails without it.' } },
    diff: 'diff --git a/Sources/Search.swift b/Sources/Search.swift\n--- a/Sources/Search.swift\n+++ b/Sources/Search.swift\n@@ -41,3 +41,4 @@ struct Search {\n     func matches(_ name: String, _ query: String) -> Bool {\n-        name.lowercased().contains(query.lowercased())\n+        let how: String.CompareOptions = [.diacriticInsensitive, .caseInsensitive]\n+        return name.range(of: query, options: how) != nil\n     }\n',
    events: step('Got the code', 'Read Sources/Index.swift', 'Edited Sources/Search.swift', 'Running swift test') },
  { id: 3, repo: 'ferry', number: 28, title: 'Dark mode flashes white when a page opens', state: 'merged', created: at(2.2 * DAY), merged: at(2 * DAY), charge: { cents: COST, state: 'waiting', due: at(-12 * DAY) }, tests: pass('npm test', [30, 1], 32),
    summary: 'The colours are set before the page is first drawn, not after it.', review: { verdict: 'merge', why: 'Two lines moved, nothing else.' },
    diff: 'diff --git a/web/theme.js b/web/theme.js\n--- a/web/theme.js\n+++ b/web/theme.js\n@@ -1,3 +1,4 @@\n const saved = localStorage.theme\n-addEventListener("load", setTheme)\n+// before the first paint, not after it\n+setTheme()\n \n' }
]
const issues = [
  { id: 4, repo: 'harbour', number: 15, title: 'Add Command R to refresh', summary: 'The menu item has its shortcut.', diff: 'diff --git a/Sources/Menu.swift b/Sources/Menu.swift\n--- a/Sources/Menu.swift\n+++ b/Sources/Menu.swift\n@@ -12,3 +12,4 @@ struct Menu {\n     Button("Refresh") { board.refresh() }\n+        .keyboardShortcut("r")\n     Divider()\n     Button("Quit") { quit() }\n', file: 'Sources/Menu.swift', command: 'swift test' },
  { id: 5, repo: 'cedar', number: 8, title: 'Export keeps the old name after a rename', summary: 'The file takes the name the note has now.', diff: 'diff --git a/src/export.py b/src/export.py\n--- a/src/export.py\n+++ b/src/export.py\n@@ -20,2 +20,2 @@ class Export:\n     def path(self, note):\n-        return FOLDER / note.saved_name\n+        return FOLDER / f"{note.title}.md"\n', file: 'src/export.py', command: 'pytest' }
]

export function sample(box, { still }) {
  let open = 1
  const draw = () => {
    const of = s => jobs.filter(j => s.includes(j.state)), job = jobs.find(j => j.id === open)
    const group = (title, list, one) => list.length > 0 && h('section', { key: title, class: 'group' }, h('h3', '', title, ' ', h('span', '', list.length)), h('ul', 'rows', list.map(one)))
    const line = j => h('li', { key: j.id }, row(j, { here: j.id === open, price: COST, open: () => { open = j.id; draw(); if (matchMedia('(max-width: 760px)').matches) box.querySelector('.s-pane').scrollIntoView({ block: 'start', behavior: still ? 'auto' : 'smooth' }) } }))
    morph(box, [
      h('div', 's-list', group('Ready to merge', of(['open']), line), group('Being fixed now', of(['queued', 'working']), line),
        group('Waiting', issues, i => h('li', { key: 'i' + i.id }, h('div', 'row', icon('issue', 'live'), h('span', 'row-main', h('span', 'row-title', say(i.title)), h('span', 'row-sub', where(i))), button('Fix', 'quiet small', () => begin(i), { 'aria-label': `Fix ${i.title}` })))),
        group('Done', of(['merged', 'closed', 'stopped', 'reverted']), line)),
      h('div', 's-pane', h('div', { class: 'fix', key: open }, fix(job, { heading: 'h3' })), h('div', { class: 'bar', key: 'bar' }, h('p', 'dim', price(job, COST)), h('div', 'ends',
        job.state === 'open' && [button('Close', 'quiet', () => set(job, { state: 'closed' })), button('Merge', 'go', () => set(job, { state: 'merged', merged: new Date().toISOString(), charge: { cents: COST, state: 'waiting', due: new Date(Date.now() + 14 * DAY).toISOString() } }))],
        job.state === 'working' && button('Stop', 'quiet', () => set(job, { state: 'stopped' })),
        job.state === 'merged' && job.charge?.state === 'waiting' && button('Take back', 'quiet', () => set(job, { state: 'reverted' })))))
    ])
  }
  const set = (job, more) => { Object.assign(job, more); draw() }
  const say2 = (job, text, more) => set(job, { ...more, events: [...job.events, ...step(text)] })
  // A fix that goes: one line every few moments, much faster than a real one.
  const go = (job, list) => { const [first, ...rest] = list; setTimeout(() => { if (job.state !== 'working') return; first(); if (rest.length) go(job, rest) }, 2600) }
  const end = job => [() => say2(job, 'A second reader is checking it', { step: 'review' }), () => set(job, { state: 'open', step: null, ...job.done })]
  const begin = i => {
    issues.splice(issues.indexOf(i), 1)
    const job = { id: i.id, repo: i.repo, number: i.number, title: i.title, state: 'working', step: 'setup', started: new Date().toISOString(), created: new Date().toISOString(), events: step('Getting the code'), done: { diff: i.diff, summary: i.summary, seconds: 184, tests: pass(i.command, [27, 1], 29), review: { verdict: 'merge', why: 'It does what the issue asks, and no more.' } } }
    jobs.unshift(job); open = job.id; draw()
    go(job, [() => say2(job, `Read ${i.file}`, { step: 'write' }), () => say2(job, `Edited ${i.file}`, { diff: i.diff }), () => say2(job, `Running ${i.command}`, { step: 'test' }), ...end(job)])
  }
  draw()
  setInterval(() => { for (const el of box.querySelectorAll('[data-since]')) el.textContent = clock((Date.now() - Date.parse(el.dataset.since)) / 1000) }, 1000)
  if (!still) new IntersectionObserver((seen, watch) => { if (seen.some(s => s.isIntersecting)) { watch.disconnect(); go(jobs.find(j => j.id === 2), [() => {}, ...end(jobs.find(j => j.id === 2))]) } }, { threshold: .4 }).observe(box)
}
