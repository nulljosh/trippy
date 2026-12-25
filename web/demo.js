// The hero is Trippy's own window at work, under a short headline. Without scripts the plain headline and picture stay.
// Left alone it goes round by itself: issues, red tests, App Store, money. A click takes over. Press Start, merge. Tests has the red ones, App Store the app Apple turned down. Made-up projects, nothing leaves the page.
(() => {
  const box = document.querySelector('#demo'), home = document.querySelector('.hero-copy'); if (!box || !home) return
  const issue = ([repo, n, title, file, diff, why]) => ({ repo, n, title, file, diff, why, stage: file ? 'open' : 'person', step: 0, lines: 0, t: 0 })
  const first = () => [
    ['harbour', 12, 'Tide times are an hour out after the clocks change', 'Sources/Tides.swift', [' func next(after date: Date) -> Tide? {', '-  let offset = TimeZone.current.secondsFromGMT()', '+  // the offset on that day, not today’s', '+  let offset = zone.secondsFromGMT(for: date)', '   return table.first { $0.time + offset > date }'], 'Days after a clock change used today’s offset. Now each day uses its own.'],
    ['ferry', 31, 'Search misses names with accents', 'src/search.ts', [' export function matches(name, query) {', '-  return name.includes(query)', '+  const plain = s => s.normalize("NFD")', '+    .replace(/\\p{M}/gu, "").toLowerCase()', '+  return plain(name).includes(plain(query))', ' }'], '“Jose” finds “José” now, in either case.'],
    ['lantern', 4, 'Export button does nothing in Safari', 'web/export.js', [' const link = document.createElement("a")', '-link.click()', '+document.body.append(link)', '+link.click()', '+link.remove()'], 'Safari ignores clicks on a link that is not on the page.'],
    ['harbour', 15, 'Add Command R to refresh', 'Sources/Menu.swift', [' Button("Refresh") { board.refresh() }', '+  .keyboardShortcut("r")'], 'The menu item has its shortcut.'],
    ['cedar', 8, 'Dark mode flashes white when a page opens', 'web/theme.js', ['-addEventListener("load", setTheme)', '+// before the first paint, not after it', '+setTheme()'], 'The theme is set before the page is drawn.'],
    ['anchor', 21, 'Export keeps the old name after a rename', 'src/export.py', [' def path(note):', '-    return FOLDER / note.saved_name', '+    return FOLDER / f"{note.title}.md"'], 'The file takes the title the note has now.'],
    ['harbour', 3, 'Pick a better name', 0, 0, 'Which name should the app have?']
  ].map(issue).map((i, n) => Object.assign(i, [{ stage: 'working', step: 1, lines: 3, t: 31 }, { stage: 'working', step: 1, lines: 1, t: 12 }][n]))   // it opens in the middle of a sweep
  const testRows = () => [
    { id: 't1', repo: 'lantern', name: 'Tests', state: 'red', log: ['✓ exports a page', '✗ exports an empty page', '  expected 0 files, got undefined'], fix: ['lantern', 41, 'Tests are failing on main', 'web/export.js', [' export function files(page) {', '-  return page.parts.map(save)', '+  return (page.parts ?? []).map(save)', ' }'], 'An empty page has no parts, so the export stopped. It now gives an empty list, and the test passes.'] },
    { id: 't5', repo: 'harbour', name: 'Release', state: 'red', log: ['✓ builds', '✗ version check', '  README says 2.3, the app says 2.4'], fix: ['harbour', 43, 'Release is failing on main', 'README.md', [' # Harbour', '-Version 2.3', '+Version 2.4'], 'The README names the version the app has.'] },
    { id: 't2', repo: 'ferry', name: 'Tests', state: 'running', log: ['Running for 40 seconds'] },
    { id: 't3', repo: 'harbour', name: 'Tests', state: 'green', log: ['131 tests passed'] },
    { id: 't4', repo: 'ferry', name: 'Site', state: 'green', log: ['Every link works'] }
  ]
  const appRows = () => [
    { id: 'a1', repo: 'harbour', name: 'Harbour', ver: 'iPhone 2.4', state: 'red', rule: '5.1.1 Legal: Privacy', asks: 'The purpose string for location does not say how the app uses it. Explain how the app will use the data and give an example.',
      fix: ['harbour', 42, 'App Store: Harbour 2.4 for iPhone was rejected', 'Harbour/Info.plist', [' <key>NSLocationWhenInUseUsageDescription</key>', '-<string>Harbour needs your location.</string>', '+<string>Harbour uses your location to show the', '+tide at the nearest station. On a beach it opens', '+on that beach’s times.</string>'], 'The text now says what the location is for and gives an example, as Apple asked.'],
      reply: 'Hello, the purpose string now explains that Harbour uses the location to show the tide at the nearest station, with an example. This is in the new build. Thank you.',
      words: ['tide, times, boat, sailing,boat', 'sailing,boat,tides,marine,moon,surf,fishing,beach,coast,weather,wind,swell,anchor,knots,nautical'], bad: ['Already in the name or subtitle: tide, times.', 'Listed twice: boat.', '69 letters are unused.'] },
    { id: 'a2', repo: 'ferry', name: 'Ferry', ver: 'iPhone and Mac 1.9', state: 'running' },
    { id: 'a3', repo: 'lantern', name: 'Lantern', ver: 'iPhone 3.0, Mac 3.1', state: 'green' }
  ]
  let L = first(), T = testRows(), A = appRows(), tab = 'Overview', thin = false
  const set = { by: 'Claude', back: true, merge: false }
  // What the other pages of an app hold, the same made-up answers for every app.
  const pages = {
    Builds: [['Build 88', 'Ready to send'], ['Build 87', 'Turned down'], ['Build 81', 'Live']],
    TestFlight: [['Friends', '12 testers, build 88'], ['Mara', '“The widget is late by a minute.”'], ['Public link', 'On, 40 places left']],
    Reviews: [['★★★★★ Right every time', 'Canada, 2.3'], ['★★★☆☆ Wants a widget', 'France, 2.3']]
  }
  const words = { open: 'To do', working: 'Working', pr: 'Pull request open', merged: 'Merged', person: 'Has a question' }
  const steps = ['Get the code', 'Write the fix', 'Check it', 'Pull request']
  const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e }
  const btn = (cls, text, go, on) => { const b = el('button', cls, text); b.type = 'button'; b.onclick = go; if (on != null) b.setAttribute('aria-pressed', on); return b }
  const app = el('div', 'tr'), side = el('div', 'tr-side'), list = el('div', 'tr-list'), page = el('div', 'tr-page')
  app.setAttribute('role', 'group'); app.setAttribute('aria-label', 'A working sample of Trippy'); app.append(side, list, page)
  let into = null, show = 'Issues', at = null, look = null, timer, todo = [], folded = new Set(['Fixed']), touched = false, rest = 0, leg = 0
  const live = el('div', 'tr-live'); home.append(live)
  const said = { Tests: { red: 'Failing', running: 'Running', green: 'Passing' }, 'App Store': { red: 'Rejected', running: 'With Apple', green: 'Live' } }
  const icons = { Launch: '<path d="M2.500 6.500v3h2l5.500 3v-9l-5.500 3zM12 6.500a2.200 2.200 0 0 1 0 3M5 9.500l.800 3.500h1.700"/>', Money: '<circle cx="8" cy="8" r="6.3"/><path d="M9.8 6.2c-.4-.6-1-.9-1.8-.9-1 0-1.7.5-1.7 1.3 0 1.8 3.5.9 3.5 2.8 0 .8-.8 1.4-1.8 1.4-.9 0-1.6-.4-1.9-1M8 4.2v1.1M8 10.8v1"/>', Issues: '<circle cx="8" cy="8" r="6.3"/><circle cx="8" cy="8" r="1.2" fill="currentColor"/>', 'Pull requests': '<circle cx="4" cy="3.5" r="1.7"/><circle cx="4" cy="12.5" r="1.7"/><circle cx="12" cy="12.5" r="1.7"/><path d="M4 5.2v5.6M7 3.5h3a2 2 0 0 1 2 2v5.3"/>', Tests: '<circle cx="8" cy="8" r="6.3"/><path d="m5.3 8.2 1.9 1.9 3.6-4"/>', 'App Store': '<path d="M3 5.5h10l.7 8.5H2.3zM5.5 5.5V4a2.5 2.5 0 0 1 5 0v1.500"/>', Progress: '<path d="M2 2v12h12"/><path d="m4.500 10.500 3-3 2.200 1.800L13.500 5"/>' }
  const isTest = r => T.includes(r), rowsOf = k => k === 'Tests' ? T : k === 'App Store' ? A : null
  const views = { 'Issues': () => true, 'Pull requests': i => i.stage === 'pr', Settings: () => false, Progress: () => false, Money: () => false, Launch: () => false }
  const pick = i => views[show] ? views[show](i) : i.repo === show
  function draw() {
    const was = app.contains(document.activeElement) && document.activeElement.dataset.k, tops = [list.querySelector('.tr-rows')?.scrollTop, page.scrollTop]
    const open = k => L.filter(i => (views[k] ? views[k](i) : i.repo === k) && i.stage !== 'merged')
    const nav = k => {
      const rs = rowsOf(k), b = btn('', null, () => { show = k; look = null; at = rs ? rs[0] : null; draw() }, show === k), all = L.filter(i => i.repo === k); b.dataset.k = k
      const pie = el('i', 'tr-pie' + (all.some(i => i.stage === 'working') ? ' busy' : '')); if (icons[k]) pie.className = 'tr-icon', pie.innerHTML = `<svg viewBox="0 0 16 16">${icons[k]}</svg>`
      else pie.style.setProperty('--done', all.filter(i => i.stage === 'pr' || i.stage === 'merged').length / (all.length || 1) * 360 + 'deg'), all.some(i => i.stage === 'pr' || i.stage === 'merged') || (pie.style.background = 'none')
      b.append(pie, el('span', '', k), el('small', rs ? 'bad' : '', rs ? rs.filter(r => r.state === 'red').length || '' : k === 'Progress' || k === 'Money' || k === 'Launch' ? '' : open(k).length)); return b
    }
    const dots = el('div', 'tr-dots'); dots.append(el('i'), el('i'), el('i'))
    const hide = btn('tr-hide', '', () => { thin = !thin; draw() }, thin); hide.dataset.k = 'hide'; hide.setAttribute('aria-label', 'Hide the sidebar'); app.classList.toggle('thin', thin)
    const last = nav('Settings'); last.classList.add('tr-last'); last.lastChild.textContent = ''
    side.replaceChildren(dots, nav('Issues'), nav('Pull requests'), nav('Tests'), nav('App Store'), nav('Progress'), nav('Money'), nav('Launch'), el('p', '', 'Projects'), ...['harbour', 'ferry', 'lantern', 'cedar', 'anchor'].map(nav), last)
    const left = L.filter(i => i.stage === 'open').length, green = L.filter(i => i.stage === 'pr').length
    const top = el('div', 'tr-top'), head = el('div'), rows = el('div', 'tr-rows')
    const red = rowsOf(show)?.filter(r => r.state === 'red').length
    head.append(el('b', '', show), el('small', '', show === 'Money' || show === 'Launch' ? 'Made-up numbers' : red == null ? `${L.filter(i => i.stage !== 'merged').length} open, ${left} to try` : red ? `${red} ${said[show].red.toLowerCase()}` : show === 'Tests' ? 'Nothing is failing' : 'Nothing is rejected'))
    const go = timer ? btn('tr-quiet', 'Stop', stop) : green && !left ? btn('tr-go', `Merge ${green}`, () => { L.forEach(i => { if (i.stage === 'pr') merge(i) }); draw() })
      : left ? btn('tr-go', 'Start', start) : btn('tr-go', 'Start over', () => { L = first(); T = testRows(); A = appRows(); show = 'Issues'; at = null; look = null; app.classList.remove('open'); draw() })
    go.dataset.k = 'go'; if (thin || !side.offsetParent) thin && head.prepend(hide); else dots.append(hide)
    top.append(head); if (red == null) show === 'Progress' || show === 'Money' || show === 'Launch' || top.append(go); else if (red > 1 || show === 'Tests' && red) { const all = btn('tr-go', `Fix ${red}`, () => fixAll(rowsOf(show))); all.dataset.k = 'all'; top.append(all) }
    const bar0 = el('div', 'tr-bar'); if (timer && red == null) { const f = el('i'); f.style.width = todo.filter(i => i.stage !== 'open' && i.stage !== 'working').length / (todo.length || 1) * 100 + '%'; bar0.append(f) }
    const tabs = el('div', 'tr-tabs'); tabs.append(...['Issues', 'Pull requests', 'Tests', 'App Store', 'Progress', 'Money', 'Launch', 'Settings'].map(k => { const b = btn('', k, () => { show = k; draw() }, show === k); b.dataset.k = 'tab ' + k; return b }))
    if (red != null) for (const state of ['red', 'running', 'green']) {
      const pile = rowsOf(show).filter(r => r.state === state); if (!pile.length) continue
      const g = el('div', 'tr-pile', said[show][state] + ' '); g.append(el('small', '', pile.length)); rows.append(g)
      for (const r of pile) {
      const b = btn('tr-row', null, () => { at = r; app.classList.add('open'); draw() }, at === r), t = el('span', '', show === 'Tests' ? r.repo : r.name)
      b.dataset.k = r.id; t.append(el('small', '', show === 'Tests' ? r.name : r.ver)); if (show !== 'Tests') b.append(face(r)); b.append(t); rows.append(b)
      }
    }
    else if (show === 'Settings') rows.append(settings())
    else if (show === 'Launch') for (const [name, buy] of SELLS) { const r = el('div', 'tr-row'); r.append(el('span', '', name), el('small', '', buy)); rows.append(r) }
    else if (show === 'Money') for (const [name, made] of MADE) { const r = el('div', 'tr-row'); r.append(el('span', '', name), el('b', '', made)); rows.append(r) }
    else if (show === 'Progress') for (const [k, name, n] of piles()) { const b = btn('tr-row', null, () => { show = k; look = null; at = rowsOf(k)?.[0] || null; draw() }); b.dataset.k = 'pile ' + k; b.append(el('span', '', name), el('b', '', n)); rows.append(b) }
    else for (const [name, stage] of [['Working', 'working'], ['To do', 'open person'], ['Pull requests', 'pr'], ['Fixed', 'merged']]) {
      const group = L.filter(i => stage.split(' ').includes(i.stage) && pick(i)); if (!group.length) continue
      const shut = folded.has(name), h = btn('tr-group', `${name} `, () => { shut ? folded.delete(name) : folded.add(name); draw() }); h.dataset.k = 'group ' + name; h.setAttribute('aria-expanded', !shut); h.append(el('small', '', group.length)); rows.append(h)
      if (!shut) for (const i of group) {
        const b = btn('tr-row', null, () => { at = i; app.classList.add('open'); draw() }, at === i), t = el('span', '', i.title)
        b.dataset.k = i.repo + i.n; t.append(el('small', '', `${i.repo} #${i.n}`)); b.append(t); if (stage === 'working') b.append(el('small', 'wait', clock(i))); rows.append(b)
      }
    }
    if (!rows.children.length) rows.append(el('small', '', 'Nothing here yet. Press Start.'))
    list.replaceChildren(top, bar0, tabs, rows)
    app.classList.toggle('home', !at)
    if (!at) { if (home.parentNode !== page) page.replaceChildren(home); live.replaceChildren(); menu(); into = live; show === 'Progress' ? progress() : show === 'Money' ? money() : show === 'Launch' ? launch() : look ? isTest(look) ? testPage(look) : appPage(look) : cards(); into = page; list.querySelector('.tr-rows').scrollTop = tops[0] || 0; if (was) app.querySelector(`[data-k="${was}"]`)?.focus({ preventScroll: true }); return }
    const back = btn('tr-back', show, () => { app.classList.remove('open'); at = null; draw() }), bar = el('div', 'tr-steps')
    if (!L.includes(at)) { back.textContent = show; page.replaceChildren(back); isTest(at) ? testPage(at) : appPage(at); keep(was, tops); return }
    page.replaceChildren(back, el('small', '', `${at.repo} #${at.n}`), el('h3', '', at.title), el('span', 'tr-pill', words[at.stage]))
    if (at.file && at.stage !== 'open') { steps.forEach((s, n) => bar.append(el('span', at.stage !== 'working' || n < at.step ? 'on' : n === at.step ? 'now' : '', s))); page.append(bar) }
    if (at.lines) page.append(diff(at))
    page.append(el('p', '', at.stage === 'open' ? 'Trippy has not tried this one yet.' : at.stage === 'working' ? 'The code shows up here as it is written.' : at.why))
    if (at.stage === 'open' && !timer) page.append(btn('tr-go', 'Fix', () => start(at)))
    if (at.stage === 'person') { const row = el('div', 'tr-tabs on tr-asks'), i = at; row.append(...['Keep Harbour', 'Tideline', 'You decide'].map(k => { const b = btn('', k, () => answer(i, k)); b.dataset.k = 'answer ' + k; return b })); page.append(row) }
    if (at.stage === 'pr') page.append(btn('tr-go', 'Merge', () => { merge(at); draw() }))
    keep(was, tops)
  }
  // An answer is all it was waiting for: the issue goes to work like any other.
  function answer(i, k) {
    const name = k === 'Tideline' || k === 'You decide' ? 'Tideline' : 'Harbour'
    Object.assign(i, { file: 'Sources/App.swift', diff: [' struct Main: App {', '-  let name = "Untitled"', `+  let name = "${name}"`], why: `The app is called ${name} everywhere.`, stage: 'open' })
    if (timer) { todo.unshift(i); draw() } else start(i)
  }
  const face = r => { const f = el('i', 'tr-face ' + r.repo, r.name[0]); f.setAttribute('aria-hidden', 'true'); return f }
  const limits = () => [['5-hour limit', 42, 'resets 5:19 PM'], ['Weekly limit', 30, 'resets Monday']].map(([name, n, when]) => { const l = el('div', 'tr-limit'), b = el('i'), f = el('i'); f.style.width = n + '%'; b.append(f); l.append(el('span', '', name), el('small', '', `${n}%, ${when}`), b); return l })
  const MADE = [['Harbour', '$312.40'], ['Ferry', '$128.10'], ['Lantern', '$0.00']]
  function money() {
    const tiles = el('div', 'tr-tiles'), days = [6, 13, 9, 16, 11, 8, 15, 12, 9, 17, 12, 8, 16, 11, 19, 14, 17, 12, 18, 15, 11, 19, 15, 11, 18, 14, 22, 16, 14, 21]
    for (const [name, sum] of [['App Store, ever', '$440.50'], ['Last 30 days', '$54.35'], ['On the web', '$96.00'], ['Every month', '$17.94']]) { const t = el('div'); t.append(el('small', '', name), el('b', '', sum)); tiles.append(t) }
    const c = el('div', 'tr-chart'); c.innerHTML = `<svg viewBox="0 0 600 120" preserveAspectRatio="none" aria-hidden="true">${days.map((n, i) => `<rect class="one" x="${i * 20 + 3}" y="${120 - n * 5}" width="14" height="${n * 5}" rx="3"/>`).join('')}</svg>`
    into.append(el('h2', '', 'Money'), el('p', '', 'What your apps have made'), tiles, el('b', '', 'Downloads, last 30 days'), c)
  }
  // The Launch page: what there is to buy in each app, and the few things worth doing next.
  const SELLS = [['Harbour', 'Subscription'], ['Ferry', 'Not sent'], ['Lantern', 'Free on purpose']]
  function launch() {
    const tiles = el('div', 'tr-tiles'), next = el('div', 'tr-next')
    for (const [name, sum] of [['Downloads, 30 days', '346'], ['Each 100 downloads made', '$13.90'], ['Something to buy', '1 of 2 apps'], ['Product Hunt', '249 votes']]) { const t = el('div'); t.append(el('small', '', name), el('b', '', sum)); tiles.append(t) }
    for (const [what, why] of [["Send Ferry's subscription to Apple", '96 people got it in 30 days with nothing to buy.'], ["Rewrite Ferry's launch words", 'They still promise one payment. The app has a subscription now.'], ['Rename Lamplight on Product Hunt', 'The app is called Lantern now.']]) { const r = el('div'); r.append(el('b', '', what), el('small', '', why)); next.append(r) }
    into.append(el('h2', '', 'Launch'), el('p', '', 'What to do next'), tiles, el('b', '', 'Do next'), next)
  }
  // The Progress page: made-up hours behind it, and the sample's own counts at the end of each line.
  const piles = () => { const n = f => L.filter(f).length; return [['Issues', 'Issues', n(i => i.stage !== 'merged')], ['Pull requests', 'Pull requests', n(i => i.stage === 'pr')], ['Tests', 'Failing projects', T.filter(r => r.state === 'red').length], ['App Store', 'Apps not live', A.filter(r => r.state !== 'green').length]] }
  function progress() {
    const [open, pulls] = piles().map(p => p[2]), W = 600, H = 120, top = 34
    const chart = (name, keys, body) => { const h = el('div', 'tr-key'); h.append(el('b', '', name), ...keys.map(([k, n]) => el('span', '', `${k} ${n}`))); const c = el('div', 'tr-chart'); c.innerHTML = `<svg viewBox="0 0 ${W} ${H}" preserveAspectRatio="none" aria-hidden="true">${[0, .5, 1].map(y => `<path class="grid" d="M0 ${y * H}H${W}"/>`).join('')}${body}</svg>`; into.append(h, c) }
    const line = (cls, ys) => `<path class="${cls}" d="M${ys.map((y, i) => `${i * W / (ys.length - 1)} ${H - y / top * H}`).join('L')}"/>`
    const done = [[2, 1], [1, 1], [2, 2], [1, 1], [3, 2], [2, 1], [2, 2], [3, 1], [2, 2], [3, 2], [2, 2], [3, 3]]
    into.append(el('h2', '', open ? `About ${open} hour${open === 1 ? '' : 's'} left` : 'Everything is done'), el('p', '', 'At today\u2019s pace, new work included'))
    chart('Open', [['Issues', open], ['Pull requests', pulls]], line('one', [31, 29, 30, 27, 27, 24, 23, 21, 19, 17, 13, open]) + line('two', [9, 7, 10, 6, 8, 5, 7, 5, 6, 3, 4, pulls]))
    chart('Finished', [['Issues closed', 26], ['Pull requests merged', 20]], done.map((d, i) => d.map((n, j) => `<rect class="${j ? 'two' : 'one'}" x="${i * 50 + 8 + j * 18}" y="${H - n * 36}" width="16" height="${n * 36}" rx="3"/>`).join('')).join(''))
  }
  function settings() {
    const box = el('div', 'tr-set'), who = el('div', 'tr-tabs on')
    who.append(...['Claude', 'Codex', 'Samantha'].map(k => { const b = btn('', k, () => { set.by = k; draw() }, set.by === k); b.dataset.k = 'by ' + k; return b }))
    const flip = (k, name, why) => { const b = btn('tr-flip', null, () => { set[k] = !set[k]; draw() }, set[k]), t = el('span', '', name); t.append(el('small', '', why)); b.dataset.k = 'set ' + k; b.append(t, el('i')); return b }
    const looks = el('div', 'tr-tabs on')
    looks.append(...window.look.order.map(k => { const b = btn('', window.look.names[k], () => window.look.set(k), window.look.get() === k); b.dataset.k = 'look ' + k; return b }))
    box.append(el('h4', '', 'Appearance'), looks, el('h4', '', 'Who writes the fixes'), who, el('small', '', { Claude: 'Haiku, Sonnet or Opus, picked for each issue.', Codex: 'Uses the Codex plan you have.', Samantha: 'A free model that runs on your Mac.' }[set.by]),
      flip('back', 'Keep running in the background', 'It sits in the menu bar and takes new issues by itself.'), flip('merge', 'Merge when tests pass', 'Off, you press Merge yourself.'), el('h4', '', 'Your Claude plan'), ...limits(), el('small', '', 'Trippy rests before a limit, and carries on after it resets.'))
    return box
  }
  addEventListener('look', () => { if (show === 'Settings') draw() })
  // The menu bar panel further down the page is the same sweep, seen with the window closed.
  document.addEventListener('DOMContentLoaded', () => menu())   // it comes after this script on the page
  function menu() {
    const panel = document.querySelector('#menu'); if (!panel) return
    const busy = L.filter(i => i.stage === 'working'), done = L.filter(i => i.stage === 'pr' || i.stage === 'merged').length, all = L.filter(i => i.file).length, bar = el('div', 'tr-bar'), f = el('i'); f.style.width = done / all * 100 + '%'; bar.append(f)
    panel.replaceChildren(el('b', '', busy.length ? 'Fixing issues' : 'All caught up'), el('small', '', `${done} fixed, ${busy.length} in progress, ${L.filter(i => i.stage === 'open').length} waiting`), bar,
      ...busy.map(i => { const row = el('div', 'tr-row'), t = el('span', '', i.title); t.append(el('small', '', `${i.repo} #${i.n}, ${doing(i)}`)); row.append(t, el('small', 'wait', clock(i))); return row }), ...limits())
  }
  const doing = i => ['getting the code', 'edited ' + i.file, 'Opus 5.6 is checking it', 'opening a pull request'][i.step]
  function fixAll(rs) { for (const r of rs) if (r.state === 'red' && !r.issue) { r.issue = issue(r.fix); L.unshift(r.issue) } show = 'Issues'; at = look = null; timer ? todo.unshift(...L.filter(i => i.stage === 'open' && !todo.includes(i))) : start(); draw() }
  // The app's "Working on now": a card for each fix in hand, then what came out of it.
  function cards() {
    const busy = L.filter(i => i.stage === 'working'), done = L.filter(i => i.stage === 'pr' || i.stage === 'merged')
    into.append(el('h2', '', busy.length ? 'Working on now' : 'Finished'), el('p', '', `${done.length} fixed, ${busy.length} in progress, ${L.filter(i => i.stage === 'open').length} waiting`))
    for (const i of busy) {
      const c = btn('tr-card', null, () => { at = i; app.classList.add('open'); draw() }), h = el('b', '', i.title), bar = el('div', 'tr-steps'); c.dataset.k = 'card ' + i.repo + i.n
      h.append(el('small', 'wait', clock(i))); steps.forEach((x, n) => bar.append(el('span', n < i.step ? 'on' : n === i.step ? 'now' : '')))
      c.append(h, el('small', '', `${i.repo} #${i.n}, ${doing(i)}`), bar); if (i.lines) c.append(diff(i)); into.append(c)
    }
    if (!busy.length) for (const i of done.slice(0, 5)) { const c = btn('tr-card', null, () => { at = i; app.classList.add('open'); draw() }); c.dataset.k = 'card ' + i.repo + i.n; c.append(el('b', '', i.title), el('small', '', `${i.repo} #${i.n}. ${i.why}`)); into.append(c) }
  }
  const clock = i => `${Math.floor(i.t * 4 / 60)}:${String(i.t * 4 % 60).padStart(2, '0')}`
  const diff = i => { const d = el('div', 'tr-diff'); d.append(el('b', '', i.file), ...i.diff.slice(0, i.lines).map(t => el('code', t[0] === '+' ? 'a' : t[0] === '-' ? 'r' : '', t))); return d }
  function keep(was, tops) {
    menu()
    list.querySelector('.tr-rows').scrollTop = tops[0] || 0; page.scrollTop = tops[1]
    if (was) app.querySelector(`[data-k="${was}"]`)?.focus({ preventScroll: true })
  }
  // A red test or a rejection turns into an issue, and from there it goes like any other.
  function file(r) { if (!r.issue) { r.issue = issue(r.fix); L.unshift(r.issue) } at = touched ? r.issue : null; look = null; show = 'Issues'; if (touched) app.classList.add('open'); if (r.issue.stage !== 'open') draw(); else if (timer) { todo.unshift(r.issue); draw() } else start(r.issue) }
  function merge(i) { i.stage = 'merged'; for (const r of [...T, ...A]) if (r.issue === i) { r.fixed = true; if (isTest(r)) { r.state = 'green'; r.log = ['Every test passed'] } } }
  const fixer = r => btn('tr-go', r.issue ? 'Open its issue' : 'Fix', () => file(r))
  function testPage(r) {
    const d = el('div', 'tr-diff'); d.append(el('b', '', 'main'), ...r.log.map(t => el('code', t[0] === '✗' ? 'r' : t[0] === '✓' ? 'a' : '', t)))
    into.append(el('small', '', r.repo), el('h3', '', r.name), el('span', 'tr-pill', said.Tests[r.state]), d)
    if (r.state === 'red') into.append(el('p', '', 'Trippy reads the log, corrects the code and opens a pull request.'), fixer(r))
  }
  function appPage(r) {
    const top = el('div', 'tr-app'), t = el('span', '', r.name), tabs = el('div', 'tr-tabs on'); t.append(el('small', '', r.ver)); top.append(face(r), t)
    tabs.append(...['Overview', 'Search Words', ...Object.keys(pages)].map(k => { const b = btn('', k, () => { tab = k; draw() }, tab === k); b.dataset.k = 'page ' + k; return b }))
    into.append(top, tabs)
    if (pages[tab]) {
      for (const [a, b] of pages[tab]) { const c = el('div', 'tr-line', a); c.append(el('small', '', b)); into.append(c) }
      if (tab === 'Reviews') into.append(r.wrote ? el('blockquote', '', 'Thank you. A widget is on the list for the next version.') : btn('tr-quiet', 'Draft a reply', () => { r.wrote = true; draw() }))
      return
    }
    if (tab === 'Search Words') return searchWords(r)
    into.append(el('span', 'tr-pill', said['App Store'][r.state]))
    if (r.state === 'red') {
      into.append(el('h4', '', 'What Apple wants'), el('p', '', r.rule + '. ' + r.asks))
      if (!r.fixed) into.append(fixer(r))
      else if (!r.draft) into.append(el('p', '', 'The fix is merged.'), btn('tr-go', 'Answer Apple', () => { r.draft = true; draw() }))
      else into.append(el('blockquote', '', r.reply), btn('tr-go', 'Send', () => { r.state = 'running'; draw() }))
    } else into.append(el('p', '', r.state === 'running' ? 'The next word is Apple’s.' : 'Nothing to do here.'))
    const chart = el('div', 'tr-sales'); [38, 52, 47, 66, 81, 100].forEach((h, n) => { const b = el('span', '', ['Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][n]), i = el('i'); i.style.height = h * .7 + 'px'; b.prepend(i); chart.append(b) })
    into.append(el('h4', '', 'Downloads'), chart)
  }
  function searchWords(r) {
    if (!r.words) return into.append(el('p', '', 'Nothing repeats, and the room is used.'))
    const box = el('div', 'tr-words'); box.append(el('code', '', r.words[r.better ? 1 : 0])); if (!r.better) r.bad.forEach(t => box.append(el('small', '', t)))
    into.append(el('h4', '', `${r.words[r.better ? 1 : 0].length} of 100 letters`), box, r.better ? el('p', '', 'Nothing repeats, and the room is used.') : btn('tr-quiet', 'Improve', () => { r.better = true; draw() }))
  }
  function stop() { clearInterval(timer); timer = 0; L.forEach(i => { if (i.stage === 'working') Object.assign(i, { stage: 'open', step: 0, lines: 0 }) }); draw() }
  function start(one) {
    todo = one && one.file ? [one] : L.filter(i => i.stage === 'open' || i.stage === 'working')
    clearInterval(timer); timer = setInterval(() => {
      const busy = todo.filter(i => i.stage === 'working')
      for (const i of busy) { i.t++; if (i.step === 1 && i.lines < i.diff.length) i.lines++; else if (++i.step > 3) { i.stage = 'pr'; if (set.merge) merge(i) } }
      const next = todo.find(i => i.stage === 'open'); if (next && busy.length < 3) next.stage = 'working'
      if (todo.every(i => i.stage !== 'open' && i.stage !== 'working')) { clearInterval(timer); timer = 0; rest = 4 }
      draw()
    }, 600)
    if (!todo.some(i => i.stage === 'working')) todo[0].stage = 'working'
    draw()
  }
  // The round it makes until somebody clicks. Each leg waits for the sweep to end, then stays up long enough to read.
  const legs = [
    () => { show = 'Pull requests'; return 3 },
    () => { L.forEach(i => { if (i.stage === 'pr') merge(i) }); show = 'Tests'; look = T[0]; return 4 },
    () => { fixAll(T); return 1 },
    () => { T.forEach(r => r.issue && merge(r.issue)); show = 'Tests'; look = T[0]; return 3 },
    () => { show = 'Progress'; look = null; return 5 },
    () => { show = 'Money'; look = null; return 4 },
    () => { show = 'Launch'; look = null; return 4 },
    () => { show = 'App Store'; tab = 'Overview'; look = A[0]; return 6 },
    () => { file(A[0]); return 1 },
    () => { merge(A[0].issue); A[0].draft = true; show = 'App Store'; look = A[0]; return 5 },
    () => { A[0].state = 'running'; tab = 'Search Words'; return 3 },
    () => { A[0].better = true; return 3 },
    () => { tab = 'Reviews'; return 3 },
    () => { show = 'Settings'; look = null; return 4 },
    () => { L = first(); T = testRows(); A = appRows(); show = 'Issues'; tab = 'Overview'; look = null; start(); return 1 }
  ]
  app.addEventListener('click', () => { touched = true }, true)
  app.addEventListener('focusin', () => { touched = true })
  into = page; draw(); box.replaceWith(app)
  if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
    start()
    setInterval(() => { if (touched || timer || document.hidden || --rest > 0) return; rest = legs[leg](); leg = (leg + 1) % legs.length; draw() }, 1000)
  }
})()
