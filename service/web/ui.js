// What the pages share: buttons that send something, the short message after it, and the question before it.
import { h, icon, morph } from './dom.js'
import { say, button } from './parts.js'
import { tell } from './api.js'

export const ui = { busy: new Set(), draft: {}, find: '', all: {}, path: '/app', project: null }

let going
export function toast(words, bad = false) {
  const box = document.getElementById(bad ? 'alert' : 'toast'), other = document.getElementById(bad ? 'toast' : 'alert')
  clearTimeout(going); other.replaceChildren()
  const close = () => box.replaceChildren()
  box.replaceChildren(h('div', `toast ${bad ? 'bad' : ''}`, icon(bad ? 'warn' : 'check'), say(words), h('button', { type: 'button', class: 'shut', 'aria-label': 'Close this message', on: { click: close } }, icon('cross'))))
  if (!bad) going = setTimeout(close, 6000)
}

/** Sends one thing at a time per key. `words` is said when it worked: text, or a function of the answer. */
export async function act(key, send, words) {
  if (ui.busy.has(key)) return
  ui.busy.add(key); tell()
  try { const got = await send(), said = typeof words === 'function' ? words(got) : words; if (said) toast(said); return got ?? true }
  catch (e) { if (e.status !== 401) toast(e.message, true) }
  finally { ui.busy.delete(key); tell() }
}
/** A button that says it is working while its key is busy. */
export const send = (key, words, cls, click, more = {}) => {
  const on = ui.busy.has(key)
  return button([on && h('i', { class: 'spin', 'aria-hidden': 'true' }), words], cls, on ? () => {} : click, { 'aria-busy': on ? 'true' : null, ...more })
}

/** One question before something that is hard to undo. */
export function ask({ title, text, yes, bad, go }) {
  const box = document.getElementById('ask'), shut = () => box.close()
  morph(box, [h('h2', { id: 'ask-title' }, title), h('p', '', text), h('div', 'ends', button('Cancel', 'quiet', shut), button(yes, bad ? 'danger' : 'go', () => { shut(); go() }))])
  box.showModal()
}

// Beside a fix the list is not the subject of the page, so its title steps back.
export const head = (title, sub, ...kids) => h('header', 'head', h('div', '', h(/^\/app\/fix\//.test(ui.path) ? 'h2' : 'h1', { id: 'top', class: 'title', tabindex: '-1' }, title), sub && h('p', 'dim', sub)), kids.length > 0 && h('div', 'head-end', kids))
export const loading = (rows = 5) => h('div', { class: 'loading', role: 'status' }, h('span', 'sr', 'Loading'), Array.from({ length: rows }, () => h('div', { class: 'bone', 'aria-hidden': 'true' }, h('i'), h('i'))))
export const failed = (what, wrong, again) => h('div', { class: 'blank', role: 'alert' }, icon('warn'), h('h2', '', `Could not load ${what}`), h('p', 'dim', say(wrong.message)), button('Try again', 'quiet', again))
export const blank = (name, title, words, ...kids) => h('div', 'blank', icon(name), h('h2', '', title), words && h('p', 'dim', words), kids)
export const notice = (tone, name, words, ...kids) => h('div', `notice ${tone}`, icon(name), h('p', '', words), kids)

export function toggle(words, on, change, more = {}) {
  const { hint, id, ...rest } = more
  return h('label', `flip ${rest.disabled ? 'off' : ''}`, h('span', '', words, hint && h('small', { id: id && id + '-why' }, hint)),
    h('input', { type: 'checkbox', role: 'switch', id, checked: on, 'aria-describedby': hint && id ? id + '-why' : null, ...rest, on: { change } }), h('i', { 'aria-hidden': 'true' }))
}
