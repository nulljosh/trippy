// The hero is Trippy's own window, and the headline and Download sit in its main pane. Without scripts the plain headline and picture stay.
// Pick issues, press Sweep, merge. Tests has the red ones, App Store the app Apple turned down. Made-up projects, nothing leaves the page.
(() => {
  const box = document.querySelector('#demo'), home = document.querySelector('.hero-copy'); if (!box || !home) return
  const issue = ([repo, n, title, file, diff, why]) => ({ repo, n, title, file, diff, why, stage: file ? 'open' : 'person', step: 0, lines: 0 })
  const first = () => [
    ['harbour', 12, 'Tide times are an hour out after the clocks change', 'Sources/Tides.swift', [' func next(after date: Date) -> Tide? {', '-  let offset = TimeZone.current.secondsFromGMT()', '+  // the offset on that day, not today’s', '+  let offset = zone.secondsFromGMT(for: date)', '   return table.first { $0.time + offset > date }'], 'Days after a clock change used today’s offset. Now each day uses its own.'],
    ['ferry', 31, 'Search misses names with accents', 'src/search.ts', [' export function matches(name, query) {', '-  return name.includes(query)', '+  const plain = s => s.normalize("NFD")', '+    .replace(/\\p{M}/gu, "").toLowerCase()', '+  return plain(name).includes(plain(query))', ' }'], '“Jose” finds “José” now, in either case.'],
    ['lantern', 4, 'Export button does nothing in Safari', 'web/export.js', [' const link = document.createElement("a")', '-link.click()', '+document.body.append(link)', '+link.click()', '+link.remove()'], 'Safari ignores clicks on a link that is not on the page.'],
    ['harbour', 15, 'Add Command R to refresh', 'Sources/Menu.swift', [' Button("Refresh") { board.refresh() }', '+  .keyboardShortcut("r")'], 'The menu item has its shortcut.'],
    ['harbour', 3, 'Pick a better name', 0, 0, 'The name is yours to pick, so Trippy parks this one.']
  ].map(issue)
  const testRows = () => [
    { id: 't1', repo: 'lantern', name: 'Tests', state: 'red', log: ['✓ exports a page', '✗ exports an empty page', '  expected 0 files, got undefined'], fix: ['lantern', 41, 'Tests are failing on main', 'web/export.js', [' export function files(page) {', '-  return page.parts.map(save)', '+  return (page.parts ?? []).map(save)', ' }'], 'An empty page has no parts, so the export stopped. It now gives an empty list, and the test passes.'] },
    { id: 't2', repo: 'ferry', name: 'Tests', state: 'running', log: ['Running for 40 seconds'] },
    { id: 't3', repo: 'harbour', name: 'Tests', state: 'green', log: ['131 tests passed'] },
    { id: 't4', repo: 'ferry', name: 'Site', state: 'green', log: ['Every link works'] }
  ]
  const appRows = () => [
    { id: 'a1', repo: 'harbour', name: 'Harbour', ver: 'iPhone 2.4', state: 'red', rule: '5.1.1 Legal: Privacy', asks: 'The purpose string for location does not say how the app uses it. Explain how the app will use the data and give an example.',
      fix: ['harbour', 42, 'App Store: Harbour 2.4 for iPhone was rejected', 'Harbour/Info.plist', [' <key>NSLocationWhenInUseUsageDescription</key>', '-<string>Harbour needs your location.</string>', '+<string>Harbour uses your location to show the', '+tide at the nearest station. On a beach it opens', '+on that beach’s times.</string>'], 'The text now says what the location is for and gives an example, as Apple asked.'],
      reply: 'Hello, the purpose string now explains that Harbour uses the location to show the tide at the nearest station, with an example. This is in the new build. Thank you.',
      words: ['tide, times, boat, sailing,boat', 'sailing,boat,tides,marine,moon,surf,fishing,beach,coast,weather,wind,swell,anchor,knots,nautical'], bad: ['Already in the name or subtitle: tide, times.', 'Listed twice: boat.', '69 letters are unused.'] },
    { id: 'a2', repo: 'ferry', name: 'Ferry', ver: 'iPhone 1.9', state: 'running' },
    { id: 'a3', repo: 'lantern', name: 'Lantern', ver: 'iPhone 3.0, Mac 3.1', state: 'green' }
  ]
  let L = first(), T = testRows(), A = appRows()
  const words = { open: 'To do', working: 'Working', pr: 'Pull request open', merged: 'Merged', person: 'Parked' }
  const steps = ['Get the code', 'Write the fix', 'Check it', 'Pull request']
  const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e }
  const btn = (cls, text, go, on) => { const b = el('button', cls, text); b.type = 'button'; b.onclick = go; if (on != null) b.setAttribute('aria-pressed', on); return b }
  const app = el('div', 'tr'), side = el('div', 'tr-side'), list = el('div', 'tr-list'), page = el('div', 'tr-page')
  app.setAttribute('role', 'group'); app.setAttribute('aria-label', 'A working sample of Trippy'); app.append(side, list, page)
  let show = 'Issues', at = null, timer, todo = []
  const said = { Tests: { red: 'Failing', running: 'Running', green: 'Passing' }, 'App Store': { red: 'Rejected', running: 'With Apple', green: 'Live' } }
  const isTest = r => T.includes(r), rowsOf = k => k === 'Tests' ? T : k === 'App Store' ? A : null
  const views = { 'Issues': () => true, 'Pull requests': i => i.stage === 'pr' }
  const pick = i => views[show] ? views[show](i) : i.repo === show
  function draw() {
    const was = app.contains(document.activeElement) && document.activeElement.dataset.k, tops = [list.querySelector('.tr-rows')?.scrollTop, page.scrollTop]
    const nav = k => { const b = btn('', k, () => { show = k; const r = rowsOf(k); if (r) at = r[0]; else if (rowsOf('Tests').includes(at) || A.includes(at)) at = L[0]; draw() }, !!at && show === k); b.dataset.k = k; b.append(el('small', rowsOf(k) ? 'bad' : '', rowsOf(k) ? rowsOf(k).filter(r => r.state === 'red').length || '' : L.filter(i => (views[k] ? views[k](i) : i.repo === k) && i.stage !== 'merged').length)); return b }
    const dots = el('div', 'tr-dots'); dots.append(el('i'), el('i'), el('i'))
    const hi = btn('', 'Trippy', () => { at = null; app.classList.remove('open'); draw() }, !at); hi.dataset.k = 'home'
    side.replaceChildren(dots, hi, ...Object.keys(views).map(nav), nav('Tests'), nav('App Store'), el('p', '', 'Projects'), ...['harbour', 'ferry', 'lantern'].map(nav))
    const left = L.filter(i => i.stage === 'open').length, green = L.filter(i => i.stage === 'pr').length
    const top = el('div', 'tr-top'), head = el('div'), rows = el('div', 'tr-rows')
    const red = rowsOf(show)?.filter(r => r.state === 'red').length
    head.append(el('b', '', show), el('small', '', red == null ? `${L.filter(i => i.stage !== 'merged').length} open, ${left} to try` : red ? `${red} ${said[show].red.toLowerCase()}` : show === 'Tests' ? 'Nothing is failing' : 'Nothing is rejected'))
    const go = timer ? btn('tr-go', 'Stop', stop) : green && !left ? btn('tr-go', `Merge ${green}`, () => { L.forEach(i => { if (i.stage === 'pr') merge(i) }); draw() })
      : left ? btn('tr-go', 'Sweep', start) : btn('tr-go', 'Start over', () => { L = first(); T = testRows(); A = appRows(); show = 'Issues'; at = null; app.classList.remove('open'); draw() })
    go.dataset.k = 'go'; top.append(head); if (red == null) top.append(go)
    const tabs = el('div', 'tr-tabs'); tabs.append(...['Issues', 'Tests', 'App Store'].map(k => { const b = btn('', k, () => { show = k; draw() }, show === k); b.dataset.k = 'tab ' + k; return b }))
    if (red != null) for (const r of rowsOf(show)) {
      const b = btn('tr-row', null, () => { at = r; app.classList.add('open'); draw() }, at === r), t = el('span', '', show === 'Tests' ? r.repo : r.name)
      b.dataset.k = r.id; t.append(el('small', '', `${show === 'Tests' ? r.name : r.ver}, ${said[show][r.state].replace(/^./, c => c.toLowerCase())}`)); if (r.state === 'red') t.lastChild.className = 'bad'; b.append(t); rows.append(b)
    }
    else    for (const i of L.filter(pick)) {
      const b = btn('tr-row', null, () => { at = i; app.classList.add('open'); draw() }, at === i), t = el('span', '', i.title)
      b.dataset.k = i.n; t.append(el('small', '', `${i.repo} #${i.n}, ${i.stage === 'working' ? steps[i.step].toLowerCase() : words[i.stage].toLowerCase()}`)); if (i.stage === 'working') t.lastChild.className = 'wait'; b.append(t); rows.append(b)
    }
    if (!rows.children.length) rows.append(el('small', '', 'Nothing here yet. Press Sweep.'))
    list.replaceChildren(top, tabs, rows)
    app.classList.toggle('home', !at)
    if (!at) { if (home.parentNode !== page) page.replaceChildren(home); list.querySelector('.tr-rows').scrollTop = tops[0] || 0; if (was) app.querySelector(`[data-k="${was}"]`)?.focus({ preventScroll: true }); return }
    const back = btn('tr-back', show, () => { app.classList.remove('open'); at = null; draw() }), bar = el('div', 'tr-steps')
    if (!L.includes(at)) { back.textContent = show; page.replaceChildren(back); isTest(at) ? testPage(at) : appPage(at); keep(was, tops); return }
    page.replaceChildren(back, el('small', '', `${at.repo} #${at.n}`), el('h3', '', at.title), el('span', 'tr-pill', words[at.stage]))
    if (at.file && at.stage !== 'open') { steps.forEach((s, n) => bar.append(el('span', at.stage !== 'working' || n < at.step ? 'on' : n === at.step ? 'now' : '', s))); page.append(bar) }
    if (at.lines) { const d = el('div', 'tr-diff'); d.append(el('b', '', at.file), ...at.diff.slice(0, at.lines).map(t => el('code', t[0] === '+' ? 'a' : t[0] === '-' ? 'r' : '', t))); page.append(d) }
    page.append(el('p', '', at.stage === 'open' ? 'Trippy has not tried this one yet.' : at.stage === 'working' ? 'The code shows up here as it is written.' : at.why))
    if (at.stage === 'open' && !timer) page.append(btn('tr-go', 'Fix', () => start(at)))
    if (at.stage === 'pr') page.append(btn('tr-go', 'Merge', () => { merge(at); draw() }))
    keep(was, tops)
  }
  function keep(was, tops) {
    list.querySelector('.tr-rows').scrollTop = tops[0] || 0; page.scrollTop = tops[1]
    if (was) app.querySelector(`[data-k="${was}"]`)?.focus({ preventScroll: true })
  }
  // A red test or a rejection turns into an issue, and from there it goes like any other.
  function file(r) { if (!r.issue) { r.issue = issue(r.fix); L.unshift(r.issue) } at = r.issue; show = 'Issues'; app.classList.add('open'); if (r.issue.stage !== 'open') draw(); else if (timer) { todo.unshift(r.issue); draw() } else start(r.issue) }
  function merge(i) { i.stage = 'merged'; for (const r of [...T, ...A]) if (r.issue === i) { r.fixed = true; if (isTest(r)) { r.state = 'green'; r.log = ['Every test passed'] } } }
  const fixer = r => btn('tr-go', r.issue ? 'Open its issue' : 'Fix', () => file(r))
  function testPage(r) {
    const d = el('div', 'tr-diff'); d.append(el('b', '', 'main'), ...r.log.map(t => el('code', t[0] === '✗' ? 'r' : t[0] === '✓' ? 'a' : '', t)))
    page.append(el('small', '', r.repo), el('h3', '', r.name), el('span', 'tr-pill', said.Tests[r.state]), d)
    if (r.state === 'red') page.append(el('p', '', 'Trippy reads the log, corrects the code and opens a pull request.'), fixer(r))
  }
  function appPage(r) {
    page.append(el('small', '', r.ver), el('h3', '', r.name), el('span', 'tr-pill', said['App Store'][r.state]))
    if (r.state === 'red') {
      page.append(el('h4', '', 'What Apple wants'), el('p', '', r.rule + '. ' + r.asks))
      if (!r.fixed) page.append(fixer(r))
      else if (!r.draft) page.append(el('p', '', 'The fix is merged.'), btn('tr-go', 'Answer Apple', () => { r.draft = true; draw() }))
      else page.append(el('blockquote', '', r.reply), btn('tr-go', 'Send', () => { r.state = 'running'; draw() }))
    } else page.append(el('p', '', r.state === 'running' ? 'The next word is Apple’s.' : 'Nothing to do here.'))
    if (!r.words) return
    const box = el('div', 'tr-words'); box.append(el('code', '', r.words[r.better ? 1 : 0])); if (!r.better) r.bad.forEach(t => box.append(el('small', '', t)))
    page.append(el('h4', '', `Search words, ${r.words[r.better ? 1 : 0].length} of 100 letters`), box, r.better ? el('p', '', 'Nothing repeats, and the room is used.') : btn('tr-quiet', 'Improve', () => { r.better = true; draw() }))
  }
  function stop() { clearInterval(timer); timer = 0; L.forEach(i => { if (i.stage === 'working') Object.assign(i, { stage: 'open', step: 0, lines: 0 }) }); draw() }
  function start(one) {
    todo = one && one.file ? [one] : L.filter(i => i.stage === 'open')
    timer = setInterval(() => {
      const busy = todo.filter(i => i.stage === 'working')
      for (const i of busy) { if (i.step === 1 && i.lines < i.diff.length) i.lines++; else if (++i.step > 3) i.stage = 'pr' }
      const next = todo.find(i => i.stage === 'open'); if (next && busy.length < 2) next.stage = 'working'
      if (todo.every(i => i.stage !== 'open' && i.stage !== 'working')) { clearInterval(timer); timer = 0 }
      draw()
    }, 600)
    todo[0].stage = 'working'; draw()
  }
  draw(); box.replaceWith(app)
  if (!matchMedia('(prefers-reduced-motion: reduce)').matches) setTimeout(() => { if (!timer && L[0].stage === 'open') start() }, 1500)
})()
