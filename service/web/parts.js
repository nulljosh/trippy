// The pieces that show a fix: its state, its steps, its tests, its code. The front page draws its sample with the same ones.
import { h, icon, memo, clean, safeUrl, HIDDEN_ONE, spell } from './dom.js'
import { parseDiff, shade } from './diff.js'
import { STEPS, stepAt, stateOf, began, ago, clock, since, plural, num, price, testWords, shortRepo, issueUrl } from './words.js'

/** Text from outside, on its own so it cannot turn the words around it. */
export const say = (text, cls = '') => h('bdi', cls, clean(text))
export const where = x => [say(shortRepo(x.repo)), ` #${Number(x.number) || ''}`]
export const hidden = text => h('span', 'sr', text)
export const link = (href, cls, ...kids) => h('a', { href, class: cls }, ...kids)
export const button = (words, cls, click, more) => h('button', { type: 'button', class: `btn ${cls}`.trim(), on: { click }, ...more }, words)

export function when(iso) {
  const [short, spoken] = ago(iso)
  return short && h('time', { class: 'when', datetime: iso, title: new Date(iso).toLocaleString('en-US') }, h('span', { 'aria-hidden': 'true' }, short), hidden(spoken))
}
/** A clock that app.js keeps running. */
export const ticking = job => { const s = since(job); return s != null && h('span', { class: 'clock', 'data-since': began(job), 'aria-hidden': 'true' }, clock(s)) }
export const pill = job => { const [words, name, tone] = stateOf(job); return h('span', `pill ${tone}`, icon(name), words) }

export function steps(job) {
  const at = job.state === 'queued' ? -1 : stepAt(job.step)
  return h('ol', { class: 'steps', 'aria-label': 'Steps' }, STEPS.map(([, words], i) => {
    const how = i < at ? 'past' : i === at ? 'now' : 'next'
    return h('li', { class: how, 'aria-current': how === 'now' ? 'step' : null }, words, hidden(how === 'past' ? ', done' : how === 'now' ? ', now' : ', not yet'))
  }))
}
export const doing = job => {
  if (job.state === 'queued') return job.why ? clean(job.why) : 'Waiting for its turn'
  const last = job.events?.at(-1)?.text
  return last ? clean(last) : STEPS[stepAt(job.step)]?.[2] ?? 'Opening the pull request'
}

/** What has happened, oldest first, the last one still going. */
export function log(events, live) {
  if (!events?.length) return null
  return h('ol', 'log', events.map((e, i) => {
    const on = live && i === events.length - 1
    return h('li', on ? 'on' : '', on ? h('i', { class: 'spin', 'aria-hidden': 'true' }) : icon('check'), say(e.text), live ? null : when(e.created))
  }))
}

export function tests(job) {
  const t = testWords(job.tests)
  if (!t) return h('p', 'note', icon('warn'), 'This project has no tests that Trippy could run. Read the change with care.')
  const cell = (name, [ok, words], more) => h('div', `cell ${ok === true ? 'good' : ok === false ? 'poor' : ''}`, h('dt', '', name), h('dd', '', ok != null && icon(ok ? 'check' : 'cross'), h('span', '', words), more && h('small', '', more)))
  return [
    h('dl', 'pair', cell('Before', t.before), cell('After', t.after, t.runs > 1 && t.after[0] ? `${t.runs} runs, same result` : '')),
    h('p', 'under', t.command && [h('code', '', clean(t.command)), ' '], t.proof ? 'A new test fails on the old code and passes on the new.' : t.after[0] ? 'No new test proves this fix.' : '')
  ]
}

export function verdict(job) {
  const v = job.review; if (!v?.verdict) return null
  const good = v.verdict === 'merge'
  return h('div', `verdict ${good ? 'good' : 'doubt'}`, icon(good ? 'check' : 'warn'), h('div', '', h('b', '', good ? 'Good to merge' : 'Look closely before you merge'), v.why && h('p', '', say(v.why))))
}

/* The diff */
const KIND = { new: 'New', deleted: 'Deleted', renamed: 'Renamed' }, AT_ONCE = 300, WIDE = 2000

// A hidden letter in code is shown by its number, so a line always reads the way the computer reads it.
function plain(text) {
  if (!HIDDEN_ONE.test(text)) return [text]
  return [...text].map(c => c !== '\t' && HIDDEN_ONE.test(c) ? h('span', 'ghost', spell(c)) : c)
}
function line(r) {
  const long = r.s.length > WIDE, list = long ? [[r.s.slice(0, WIDE), '']] : r.parts
  const code = h('code', '', list.map(([t, k], i) => { const mark = r.marks?.[i] && t.trim(); return k || mark ? h('span', [k, mark && 'mark'].filter(Boolean).join(' '), plain(t)) : plain(t) }), long && h('span', 'ghost', `${num(r.s.length - WIDE)} more letters`))
  return h('div', `dl ${r.t === '+' ? 'add' : r.t === '-' ? 'del' : ''}`, h('span', { class: 'n', 'data-n': r.n }), h('span', 'sign', r.t === ' ' ? ' ' : r.t === '+' ? '+' : '\u2212'), code)
}
function file(f, open) {
  const rows = f.hunks.flatMap((k, i) => [k.head || i ? { head: k.head } : null, ...shade(k, f.name)]).filter(Boolean)
  const draw = list => list.map(r => 'head' in r ? h('div', 'hunk', r.head ? h('code', '', plain(r.head.slice(0, 200))) : '\u22ef') : line(r))
  const body = h('div', { class: 'code', translate: 'no' }, draw(rows.slice(0, AT_ONCE)))
  if (rows.length > AT_ONCE) body.append(button(`Show ${num(rows.length - AT_ONCE)} more lines`, 'quiet more', e => e.currentTarget.replaceWith(...draw(rows.slice(AT_ONCE)))))
  if (!rows.length) body.append(h('p', 'none', f.binary ? 'Not text, so it cannot be shown here.' : f.kind === 'renamed' ? 'Same text, new name.' : 'No lines changed.'))
  return h('details', { class: 'file', open },
    h('summary', '', h('span', 'path', f.old ? [say(f.old), ' to ', say(f.name)] : say(f.name)), KIND[f.kind] && h('span', 'kind', KIND[f.kind]),
      h('span', 'count', f.add ? h('span', 'plus', `+${num(f.add)}`) : '', f.del ? h('span', 'minus', `\u2212${num(f.del)}`) : '', hidden(`, ${plural(f.add, 'line')} added, ${num(f.del)} removed`))),
    body)
}
let last = {}   // the diff on screen is asked for on every redraw, and read once
const read = text => last.text === text ? last.files : (last = { text, files: parseDiff(text) }).files
export const diff = text => memo('diff ' + text, 'diff', () => {
  const files = read(text)
  let left = 1500   // lines open at first; the rest is one press away
  return [files.map(f => { const n = f.add + f.del; left -= n; return file(f, left > 0 || files.length === 1) }), files.cut && h('p', 'note', 'This change is too long to show in full. Read the rest on GitHub.')]
})
export const diffSize = text => { const f = read(text); return f.length ? plural(f.length, 'file') : '' }

/** One line in a list. It opens `more.href`, or calls `more.open` in the sample. */
export function row(job, more) {
  const [words, name, tone] = stateOf(job), live = job.state === 'working', t = testWords(job.tests), small = text => ', ' + text.slice(0, 1).toLowerCase() + text.slice(1)
  const tail = job.state === 'queued' && job.why ? '. ' + clean(job.why) : job.state === 'open' ? small(job.review?.verdict === 'hold' ? 'look closely' : t?.after[0] ? 'tests pass' : t ? 'tests do not pass' : 'no tests')
    : live || job.state === 'queued' ? small(doing(job)) : job.state === 'merged' ? '. ' + price(job, more.price) : job.why ? '. ' + clean(job.why) : small(words)
  const now = stepAt(job.step), here = more.here ? 'true' : null
  return h(more.open ? 'button' : 'a', { class: `row ${tone}`, 'aria-current': here, ...(more.open ? { type: 'button', on: { click: more.open } } : { href: more.href }) },
    icon(name), h('span', 'row-main', h('span', 'row-title', hidden(words + ': '), say(job.title)), h('span', { class: 'row-sub', translate: live ? 'no' : null }, where(job), say(tail)),
      live && h('span', { class: 'bars', 'aria-hidden': 'true' }, STEPS.map((_, i) => h('i', i < now ? 'past' : i === now ? 'now' : '')))),
    live ? ticking(job) || h('span') : when(job.merged ?? job.created) || h('span'))
}

/** One fix, top to bottom. `more` holds what only the app knows. */
export function fix(job, more = {}) {
  const live = job.state === 'queued' || job.state === 'working', issue = safeUrl(job.issueUrl) ?? issueUrl(job.repo, job.number), body = clean(job.body).trim()
  const s = live ? since(job) : job.seconds
  return [
    h('header', 'fix-head',
      issue ? link(issue, 'at', where(job)) : h('span', 'at', where(job)),
      h(more.heading ?? 'h1', { id: more.id, class: 'title', tabindex: '-1' }, say(job.title)),
      h('p', 'meta', pill(job), live ? ticking(job) : job.state === 'open' && s ? h('span', 'dim', `Took ${s < 60 ? 'under a minute' : plural(Math.round(s / 60), 'minute')}`) : when(job.merged ?? job.created), job.prUrl && link(job.prUrl, 'on', 'Pull request')),
      job.part && h('p', 'dim part', 'This fixes a part of the issue, not all of it.')),
    live && [steps(job), job.state === 'working' && job.events?.length ? h('div', 'card', log(job.events, true)) : h('p', 'dim', say(doing(job)))],
    job.why && !live && h('div', `verdict ${job.state === 'failed' ? 'poor' : 'doubt'}`, icon(job.state === 'done' ? 'check' : 'warn'), h('p', '', say(job.why))),
    body && !live && h('section', '', h('h2', '', 'What was wrong'), h('p', 'said', say(body.length > 700 ? body.slice(0, 700) + ' \u2026' : body)), body.length > 700 && issue && h('p', '', link(issue, 'on', 'Read the rest on GitHub'))),
    job.summary && h('section', '', h('h2', '', 'What changed'), h('p', 'said', say(job.summary))),
    !live && job.diff && [h('section', '', h('h2', '', 'Tests'), tests(job)), job.review?.verdict && h('section', '', h('h2', '', 'The last reader'), verdict(job))],
    job.diff && h('section', '', h('h2', '', live ? 'The change so far' : 'The code', h('small', '', diffSize(job.diff))), diff(job.diff)),
    !live && job.events?.length > 0 && h('details', 'past', h('summary', '', 'What Trippy did'), log(job.events, false))
  ]
}

export const TERMS = {
  code: 'The code of the projects you choose is sent to Anthropic\u2019s Claude to write the fix, and may be kept there for up to 30 days. Trippy deletes its own copy when the fix is done and keeps the change.',
  price: 'A fix you close but then use anyway counts as merged.'
}
