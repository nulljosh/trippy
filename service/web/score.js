// The public scoreboard. Misses are as easy to see as wins: same row, same size, and the numbers are counted from the rows.
import { h, icon, morph, clean } from './dom.js'
import { num, usd, day, took, plural } from './words.js'

const board = document.getElementById('board')
const KIND = { passed: ['Passed', 'check'], missed: ['Missed', 'cross'], cannot: ['Cannot judge', 'dash'] }
const say = text => h('bdi', '', clean(text))
let data, show = 'all'

/** Totals come from the rows, so a number on top can never say more than the list below it. */
export function count(runs) { const n = { passed: 0, missed: 0, cannot: 0 }; for (const r of runs) n[KIND[r.result] ? r.result : 'cannot']++; return { ...n, judged: n.passed + n.missed } }

function line(r) {
  const kind = KIND[r.result] ? r.result : 'cannot', [words, pic] = KIND[kind]
  return h('li', { key: r.id, class: `run ${kind}` }, h('span', 'result', icon(pic), words),
    h('div', 'what', h('h3', '', say(r.title)), h('p', 'dim', say(r.repo), r.fixedOn && `, fixed by its maintainers on ${day(r.fixedOn)}`), r.why && h('p', 'why', say(r.why))),
    h('p', 'spent', h('span', '', r.usd != null ? usd(r.usd) : ''), h('span', '', r.seconds != null ? took(r.seconds) : ''), h('span', '', say(r.model))))
}
function draw() {
  const runs = data.runs ?? [], n = count(runs), cost = data.cost ?? {}
  if (!runs.length) return morph(board, h('div', 'nothing', h('h2', '', 'Nothing has been measured yet'), h('p', 'dim', 'When it has, every case is listed here, misses included.')))
  const pick = (key, words, many) => h('button', { type: 'button', 'aria-pressed': String(show === key), on: { click: () => { show = key; draw() } } }, words, ' ', h('span', '', num(many)))
  const list = runs.filter(r => show === 'all' || (KIND[r.result] ? r.result : 'cannot') === show)
  morph(board, [
    h('section', { class: 'sum', 'aria-label': 'In total' },
      h('p', 'main-sum', h('b', '', `${num(n.passed)} of ${num(n.judged)}`), h('span', '', ' passed')),
      h('div', { class: 'cells', 'aria-hidden': 'true' }, ['passed', 'missed', 'cannot'].flatMap(k => runs.length > 200 ? [] : Array.from({ length: n[k] }, () => h('i', k)))),
      h('dl', '', [['passed', 'Passed', num(n.passed)], ['missed', 'Missed', num(n.missed)], ['cannot', 'Cannot judge', num(n.cannot)], ['', 'Cost of a try', cost.perTry != null ? usd(cost.perTry) : 'Not known'], ['', 'Cost of a fix that passed', cost.perPass != null ? usd(cost.perPass) : 'Not known']].map(([k, name, v]) => h('div', k, h('dt', '', name), h('dd', '', v))))),
    data.method?.length > 0 && h('section', 'method', h('h2', '', 'How it was measured'), h('p', '', data.method.map(clean).join(' '))),
    h('section', '', h('div', 'over', h('h2', '', plural(runs.length, 'case')), data.updated && h('p', 'dim', `Last run ${day(data.updated)}`)),
      h('div', { class: 'picks', role: 'group', 'aria-label': 'Show' }, pick('all', 'All', runs.length), pick('passed', 'Passed', n.passed), pick('missed', 'Missed', n.missed), pick('cannot', 'Cannot judge', n.cannot)),
      list.length ? h('ul', 'runs', list.map(line)) : h('p', 'nothing dim', 'None.'))
  ])
}
async function load() {
  try {
    const res = await fetch('/api/score', { headers: { accept: 'application/json' } }); if (!res.ok) throw new Error()
    data = await res.json(); draw()
  } catch { morph(board, h('div', 'nothing', h('h2', '', 'The scoreboard could not be loaded'), h('p', 'dim', navigator.onLine ? 'It is a fault on our side.' : 'You have no connection.'), h('button', { type: 'button', class: 'btn quiet', on: { click: load } }, 'Try again'))) }
}
load()
