// Everything on screen is built here, node by node. Nothing in this app ever parses text as HTML, so an issue title or a
// diff can only ever be shown as text.
const SVG = 'http://www.w3.org/2000/svg'

// Letters nobody can see, and letters that flip the order of a line: used to make code or a name look like something else.
const HIDDEN = /[\u0000-\u0008\u000b-\u001f\u007f-\u009f\u061c\u200b-\u200f\u202a-\u202e\u2060-\u2069\ufeff]/g
export const clean = text => String(text ?? '').replace(HIDDEN, c => c === '\u200c' || c === '\u200d' ? c : '')   // those two join letters in Persian and in emoji
export const HIDDEN_ONE = new RegExp(HIDDEN.source)
export const spell = c => 'U+' + c.codePointAt(0).toString(16).toUpperCase().padStart(4, '0')

// A link goes to a page of ours, to the web or to mail. Anything else is no link at all.
export function safeUrl(url) {
  const s = String(url ?? '')
  if (!s || /[\u0000-\u0020\u007f\\]/.test(s)) return null
  if (s[0] === '#' || (s[0] === '/' && s[1] !== '/')) return s
  try { return ['https:', 'http:', 'mailto:'].includes(new URL(s).protocol) ? s : null } catch { return null }
}

const never = /^(on.+|style|srcdoc|innerhtml|outerhtml|formaction)$/i
function run(e) { return this._on?.[e.type]?.call(this, e) }

function fill(el, kids) {
  for (const k of kids.flat(Infinity)) if (k != null && k !== false && k !== true && k !== '') el.append(k.nodeType ? k : document.createTextNode(String(k)))
  return el
}

/** h('p', 'class', ...children) or h('a', { class, href, key, on: { click } }, ...children) */
export function h(tag, props, ...kids) {
  const el = document.createElement(tag)
  if (typeof props === 'string') { if (props) el.className = props } else for (const [k, v] of Object.entries(props ?? {})) {
    if (v == null || v === false) continue
    if (k === 'key') el._key = String(v)
    else if (k === 'on') { el._on = v; for (const type in v) el.addEventListener(type, run) }
    else if (k === 'value') { el.value = v; el._value = String(v); if (tag === 'option') el.setAttribute('value', v) }
    else if (k === 'checked') el.checked = Boolean(v)
    else if (never.test(k)) throw new Error('not allowed: ' + k)
    else if (k === 'href' || k === 'src') { const url = safeUrl(v); if (url) el.setAttribute(k, url) }
    else el.setAttribute(k, v === true ? '' : v)
  }
  if (tag === 'a' && /^https?:/.test(el.getAttribute('href') ?? '')) { el.rel = 'noopener noreferrer'; el.target = '_blank' }
  return fill(el, kids)
}

/** A part that is slow to build and only built again when its key changes. */
export function memo(key, cls, build) { const el = h('div', cls); el._memo = key; el._build = build; return el }

function ready(node) {
  if (node._build) { const build = node._build; node._build = null; fill(node, [build()]) }
  else for (const c of node.childNodes) ready(c)
  return node
}

function patch(old, next) {
  if (old.nodeType === 3) { if (old.data !== next.data) old.data = next.data; return }
  if (old._memo !== undefined && old._memo === next._memo) return
  for (const { name } of [...old.attributes]) if (!next.hasAttribute(name) && name !== 'open') old.removeAttribute(name)
  for (const { name, value } of [...next.attributes]) if (name !== 'open' && old.getAttribute(name) !== value) old.setAttribute(name, value)
  for (const type in next._on ?? {}) if (!old._on || !(type in old._on)) old.addEventListener(type, run)
  old._on = next._on
  if (next._build) { old._memo = next._memo; old.replaceChildren(); old._build = next._build; ready(old); return }
  if (old.nodeName !== 'TEXTAREA') morph(old, [...next.childNodes])
  // What somebody is typing is never overwritten by news from the server.
  if (next._value !== undefined && next._value !== old._value) {
    if (old !== document.activeElement && old.value === (old._value ?? '')) old.value = next._value
    old._value = next._value
  }
  if (old.nodeName === 'SELECT' && old.value !== next.value) old.value = next.value
  if (old.nodeName === 'INPUT' && (old.type === 'checkbox' || old.type === 'radio')) old.checked = next.checked
}

/** Makes the children of `into` look like `next`, keeping focus, scroll and open sections where they were. */
export function morph(into, next) {
  next = [next].flat(Infinity).filter(n => n != null && n !== false)
  const keys = new Set(next.map(n => n._key).filter(k => k != null)), old = new Map()
  for (const c of [...into.childNodes]) if (c._key != null) { if (keys.has(c._key)) old.set(c._key, c); else c.remove() }
  let at = into.firstChild
  for (const n of next) {
    let hit = null
    if (n._key != null) { const k = old.get(n._key); if (k && k.nodeName === n.nodeName) { hit = k; old.delete(n._key) } }
    else if (at && at._key == null && at.nodeName === n.nodeName) hit = at
    if (!hit) { into.insertBefore(ready(n), at); continue }
    if (hit === at) at = at.nextSibling
    else {
      const had = hit.contains(document.activeElement) ? document.activeElement : null
      into.insertBefore(hit, at); had?.focus({ preventScroll: true })
    }
    patch(hit, n)
  }
  while (at) { const x = at.nextSibling; at.remove(); at = x }
}

const RING = 'M8 1.8a6.2 6.2 0 1 0 0 12.4A6.2 6.2 0 0 0 8 1.8Z'
const ICONS = {
  issue: [RING, '!M8 6.4a1.6 1.6 0 1 0 0 3.2 1.6 1.6 0 0 0 0-3.2Z'],
  hammer: ['!M6.1 2.2c2-1 4.6-.7 6.2.8l1.9 1.8-1.6 1.7-1.3-.5-1 1-2.2-2.1.6-.8c-.7-.8-1.6-1.3-2.6-1.9ZM7.3 5.8l1.8 1.8-5.6 6a1.25 1.25 0 0 1-1.8-1.8Z'],
  pull: ['M8 14V3.2M5.8 5 8 2.6 10.2 5M8 8.2c0 2.2 1.4 3.6 4 4'],
  merged: ['M8 7.6V2.6M5.8 4.6 8 2.2l2.2 2.4M8 7.6c0 2.6-1.4 4.4-3.8 5.8M8 7.6c0 2.6 1.4 4.4 3.8 5.8'],
  clock: [RING, 'M8 4.8V8l2.2 1.6'],
  check: ['M3 8.6 6.4 12 13 4.6'],
  cross: ['M4 4l8 8M12 4l-8 8'],
  dash: ['M3.5 8h9'],
  person: ['M8 2.2a2.9 2.9 0 1 0 0 5.8 2.9 2.9 0 0 0 0-5.8ZM2.6 14c.4-2.8 2.5-4.4 5.4-4.4s5 1.6 5.4 4.4'],
  team: ['M6 2.8a2.6 2.6 0 1 0 0 5.2 2.6 2.6 0 0 0 0-5.2ZM1.4 13.6C1.8 11 3.5 9.6 6 9.6s4.2 1.4 4.6 4', 'M10.6 3a2.5 2.5 0 0 1 0 4.8M12.2 9.9c1.4.6 2.2 1.9 2.4 3.7'],
  folder: ['M1.8 4.2c0-.7.5-1.2 1.2-1.2h3l1.4 1.7H13c.7 0 1.2.5 1.2 1.2v6c0 .7-.5 1.2-1.2 1.2H3c-.7 0-1.2-.5-1.2-1.2Z'],
  money: [RING, 'M9.9 6.1C9.6 5.3 8.9 5 8 5c-1.1 0-1.9.5-1.9 1.4 0 2 3.9 1 3.9 3.1C10 10.5 9.1 11 8 11c-1 0-1.8-.4-2.1-1.3M8 4v8'],
  search: ['M7 2.2a4.8 4.8 0 1 0 0 9.6 4.8 4.8 0 0 0 0-9.6ZM10.6 10.6 14 14'],
  back: ['M10 3 5 8l5 5'],
  undo: ['M5.6 3 2.6 6l3 3M2.8 6h6.4a3.6 3.6 0 0 1 0 7.2H6'],
  warn: ['M8 2.2 14.4 13.4H1.6ZM8 6.4v3.2M8 11.6v.1'],
  lock: ['M3.8 7.2h8.4v6.2H3.8ZM5.4 7.2V5a2.6 2.6 0 0 1 5.2 0v2.2']
}
/** An icon says nothing to a screen reader: the words beside it do. */
export function icon(name, cls = '') {
  const svg = document.createElementNS(SVG, 'svg')
  svg.setAttribute('viewBox', '0 0 16 16'); svg.setAttribute('aria-hidden', 'true'); svg.setAttribute('class', `icon ${cls}`.trim())
  for (const d of ICONS[name] ?? []) {
    const p = document.createElementNS(SVG, 'path'), solid = d[0] === '!'
    p.setAttribute('d', solid ? d.slice(1) : d); if (solid) p.setAttribute('class', 'solid')
    svg.append(p)
  }
  return svg
}
