// The hero is Trippy's own window, and the headline and Download sit in its main pane. Without scripts the plain headline and picture stay.
// Pick issues, press Sweep, merge. Made-up projects, nothing leaves the page.
(() => {
  const box = document.querySelector('#demo'), home = document.querySelector('.hero-copy'); if (!box || !home) return
  const L = [
    ['harbour', 12, 'Tide times are an hour out after the clocks change', 'Sources/Tides.swift', [' func next(after date: Date) -> Tide? {', '-  let offset = TimeZone.current.secondsFromGMT()', '+  // the offset on that day, not today’s', '+  let offset = zone.secondsFromGMT(for: date)', '   return table.first { $0.time + offset > date }'], 'Days after a clock change used today’s offset. Now each day uses its own.'],
    ['ferry', 31, 'Search misses names with accents', 'src/search.ts', [' export function matches(name, query) {', '-  return name.includes(query)', '+  const plain = s => s.normalize("NFD")', '+    .replace(/\\p{M}/gu, "").toLowerCase()', '+  return plain(name).includes(plain(query))', ' }'], '“Jose” finds “José” now, in either case.'],
    ['lantern', 4, 'Export button does nothing in Safari', 'web/export.js', [' const link = document.createElement("a")', '-link.click()', '+document.body.append(link)', '+link.click()', '+link.remove()'], 'Safari ignores clicks on a link that is not on the page.'],
    ['harbour', 15, 'Add Command R to refresh', 'Sources/Menu.swift', [' Button("Refresh") { board.refresh() }', '+  .keyboardShortcut("r")'], 'The menu item has its shortcut.'],
    ['harbour', 3, 'Pick a better name', 0, 0, 'Choosing a name is yours, so Trippy leaves it alone.']
  ].map(([repo, n, title, file, diff, why]) => ({ repo, n, title, file, diff, why, stage: file ? 'open' : 'person', step: 0, lines: 0 }))
  const words = { open: 'To do', working: 'Working', pr: 'Pull request open', merged: 'Merged', person: 'Needs you' }
  const steps = ['Get the code', 'Write the fix', 'Check it', 'Pull request']
  const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e }
  const btn = (cls, text, go, on) => { const b = el('button', cls, text); b.type = 'button'; b.onclick = go; if (on != null) b.setAttribute('aria-pressed', on); return b }
  const app = el('div', 'tr'), side = el('div', 'tr-side'), list = el('div', 'tr-list'), page = el('div', 'tr-page')
  app.setAttribute('role', 'group'); app.setAttribute('aria-label', 'A working sample of Trippy'); app.append(side, list, page)
  let show = 'All issues', at = null, timer
  const views = { 'All issues': () => true, 'Pull requests': i => i.stage === 'pr', 'Needs you': i => i.stage === 'person' }
  const pick = i => views[show] ? views[show](i) : i.repo === show
  function draw() {
    const was = app.contains(document.activeElement) && document.activeElement.dataset.k, tops = [list.querySelector('.tr-rows')?.scrollTop, page.scrollTop]
    const nav = k => { const b = btn('', k, () => { show = k; draw() }, !!at && show === k); b.dataset.k = k; b.append(el('small', '', L.filter(i => (views[k] ? views[k](i) : i.repo === k) && i.stage !== 'merged').length)); return b }
    const dots = el('div', 'tr-dots'); dots.append(el('i'), el('i'), el('i'))
    const hi = btn('', 'Trippy', () => { at = null; app.classList.remove('open'); draw() }, !at); hi.dataset.k = 'home'
    side.replaceChildren(dots, hi, ...Object.keys(views).map(nav), el('p', '', 'Projects'), ...['harbour', 'ferry', 'lantern'].map(nav))
    const left = L.filter(i => i.stage === 'open').length, green = L.filter(i => i.stage === 'pr').length
    const top = el('div', 'tr-top'), head = el('div'), rows = el('div', 'tr-rows')
    head.append(el('b', '', show), el('small', '', `${L.filter(i => i.stage !== 'merged').length} open, ${left} to try`))
    const go = timer ? btn('tr-go', 'Stop', stop) : green && !left ? btn('tr-go', `Merge ${green}`, () => { L.forEach(i => { if (i.stage === 'pr') i.stage = 'merged' }); draw() })
      : left ? btn('tr-go', 'Sweep', start) : btn('tr-go', 'Start over', () => { L.forEach(i => { if (i.file) Object.assign(i, { stage: 'open', step: 0, lines: 0 }) }); at = null; draw() })
    go.dataset.k = 'go'; top.append(head, go)
    for (const i of L.filter(pick)) {
      const b = btn('tr-row', null, () => { at = i; app.classList.add('open'); draw() }, at === i), t = el('span', '', i.title)
      b.dataset.k = i.n; t.append(el('small', '', `${i.repo} #${i.n}, ${i.stage === 'working' ? steps[i.step].toLowerCase() : words[i.stage].toLowerCase()}`)); b.append(el('i', 'tr-dot ' + i.stage), t); rows.append(b)
    }
    if (!rows.children.length) rows.append(el('small', '', 'Nothing here yet. Press Sweep.'))
    list.replaceChildren(top, rows)
    app.classList.toggle('home', !at)
    if (!at) { if (home.parentNode !== page) page.replaceChildren(home); list.querySelector('.tr-rows').scrollTop = tops[0] || 0; if (was) app.querySelector(`[data-k="${was}"]`)?.focus({ preventScroll: true }); return }
    const back = btn('tr-back', 'All issues', () => { app.classList.remove('open'); at = null; draw() }), bar = el('div', 'tr-steps')
    page.replaceChildren(back, el('small', '', `${at.repo} #${at.n}`), el('h3', '', at.title), el('span', 'tr-pill', words[at.stage]))
    if (at.file && at.stage !== 'open') { steps.forEach((s, n) => bar.append(el('span', at.stage !== 'working' || n < at.step ? 'on' : n === at.step ? 'now' : '', s))); page.append(bar) }
    if (at.lines) { const d = el('div', 'tr-diff'); d.append(el('b', '', at.file), ...at.diff.slice(0, at.lines).map(t => el('code', t[0] === '+' ? 'a' : t[0] === '-' ? 'r' : '', t))); page.append(d) }
    page.append(el('p', '', at.stage === 'open' ? 'Trippy has not tried this one yet.' : at.stage === 'working' ? 'The code shows up here as it is written.' : at.why))
    if (at.stage === 'open' && !timer) page.append(btn('tr-go', 'Fix', () => start(at)))
    if (at.stage === 'pr') page.append(btn('tr-go', 'Merge', () => { at.stage = 'merged'; draw() }))
    list.querySelector('.tr-rows').scrollTop = tops[0] || 0; page.scrollTop = tops[1]
    if (was) app.querySelector(`[data-k="${was}"]`)?.focus({ preventScroll: true })
  }
  function stop() { clearInterval(timer); timer = 0; L.forEach(i => { if (i.stage === 'working') Object.assign(i, { stage: 'open', step: 0, lines: 0 }) }); draw() }
  function start(one) {
    const todo = one && one.file ? [one] : L.filter(i => i.stage === 'open')
    timer = setInterval(() => {
      const busy = todo.filter(i => i.stage === 'working')
      for (const i of busy) { if (i.step === 1 && i.lines < i.diff.length) i.lines++; else if (++i.step > 3) i.stage = 'pr' }
      const next = todo.find(i => i.stage === 'open'); if (next && busy.length < 2) next.stage = 'working'
      if (todo.every(i => i.stage !== 'open' && i.stage !== 'working')) { clearInterval(timer); timer = 0 }
      draw()
    }, 600)
    const first = todo[0]; first.stage = 'working'; draw()
  }
  draw(); box.replaceWith(app)
  if (!matchMedia('(prefers-reduced-motion: reduce)').matches) setTimeout(() => { if (!timer && L[0].stage === 'open') start() }, 1500)
})()
