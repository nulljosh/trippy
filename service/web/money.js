// Money: the limit first, then this month, then every charge.
import { h, icon, safeUrl } from './dom.js'
import { store, refresh } from './api.js'
import { ui, send, head, loading, failed, blank } from './ui.js'
import { say, where, link, TERMS } from './parts.js'
import { money as cash, num, plural, chargeWords, day, isOwner, monthName } from './words.js'
import { limitForm } from './start.js'
import { addCard } from './work.js'

function meter(used, limit) {
  const { charged = 0, waiting = 0, open = 0, left = 0 } = used, total = Math.max(limit, charged + waiting + open, 1)
  const rows = [['charged', 'Final', charged], ['waiting', 'Merged, not final yet', waiting], ['open', 'Fixes not merged yet', open], ['left', 'Left', Math.max(0, left)]]
  // Whole steps of 1 in 40, so no width has to be written into the page.
  const cells = []; let sum = 0
  for (const [cls, , v] of rows.slice(0, 3)) { sum += v; const to = Math.min(40, v ? Math.max(cells.length + 1, Math.round(sum / total * 40)) : cells.length); while (cells.length < to) cells.push(cls) }
  while (cells.length < 40) cells.push('left')
  return h('div', 'meter', h('div', { class: 'meter-bar', 'aria-hidden': 'true' }, cells.map(c => h('i', c))), h('dl', '', rows.map(([cls, name, v]) => h('div', cls, h('dt', '', name), h('dd', '', cash(v))))))
}

function charge(c) {
  const [words, tone] = chargeWords(c), job = store.jobs?.find(j => j.prUrl && j.prUrl === c.prUrl) ?? store.jobs?.find(j => j.repo === c.repo && j.number === c.number && j.state === 'merged')
  const url = job ? `/app/fix/${encodeURIComponent(job.id)}` : c.prUrl
  return h('li', { key: c.id, class: 'charge' }, h('div', 'row-main', safeUrl(url) ? link(url, 'row-title', say(c.title)) : h('span', 'row-title', say(c.title)), h('span', 'row-sub', where(c), c.created && `, merged ${day(c.created)}`)),
    h('div', 'charge-end', h('b', c.state === 'dropped' || c.waived ? 'gone' : '', cash(c.cents)), h('span', `tone ${tone}`, words)))
}

export function money() {
  const m = store.money, me = store.me
  if (!m || !me) return h('div', 'page', head('Money'), store.wrong.money ? failed('your money page', store.wrong.money, () => refresh('money', 'me')) : loading(5))
  const own = isOwner(me), used = me.used ?? {}, month = m.month ?? {}, list = m.charges ?? [], bills = m.bills ?? []
  const notes = [month.dropped > 0 && `${cash(month.dropped)} dropped this month.`, month.waived > 0 && `${cash(month.waived)} free, because it went over your limit.`].filter(Boolean)
  return h('div', 'page', head('Money', `$3 to ${cash(m.price)} for each fix you merge, by its size. Nothing for the rest.`),
    h('section', { class: 'card', 'aria-labelledby': 'm-limit' }, h('h2', { id: 'm-limit' }, 'Monthly limit'), own ? limitForm('Save') : [h('p', 'big', me.limit ? cash(me.limit) : 'Not set'), h('p', 'dim', 'Only an owner of the team can change this.')]),
    h('section', { 'aria-labelledby': 'm-month' }, h('h2', { id: 'm-month' }, 'This month'), meter(used, me.limit), notes.length > 0 && h('p', 'dim', notes.join(' '))),
    h('section', { 'aria-labelledby': 'm-card' }, h('h2', { id: 'm-card' }, 'Card'), me.card ? h('div', 'line', h('p', '', icon('check', 'live'), ' Your card is on file.'), own && send('card', 'Change', 'quiet', addCard))
      : h('div', 'line', h('p', '', own ? 'No card yet. The first 3 fixes can start without one.' : 'No card yet. An owner of the team can add one.'), own && send('card', 'Add a card', 'quiet', addCard))),
    h('section', { 'aria-labelledby': 'm-charges' }, h('h2', { id: 'm-charges' }, 'Charges', ' ', list.length > 0 && h('span', '', num(list.length))),
      list.length ? h('ul', 'charges', (ui.all.charges ? list : list.slice(0, 30)).map(charge)) : blank('money', 'No charges yet', 'A charge shows up here when you merge a fix.'),
      list.length > 30 && !ui.all.charges && h('button', { type: 'button', class: 'btn plain', on: { click: () => { ui.all.charges = true; ui.redraw() } } }, `Show ${num(list.length - 30)} more`),
      h('p', 'dim', `A charge is final 14 days after the merge. Until then you can take the fix back and pay nothing. ${TERMS.price}`)),
    bills.length > 0 && h('section', { 'aria-labelledby': 'm-bills' }, h('h2', { id: 'm-bills' }, 'Bills'), h('ul', 'charges', bills.map(b => h('li', { key: b.id, class: 'charge' }, h('div', 'row-main', safeUrl(b.url) ? link(b.url, 'row-title', monthName(b.month) || day(b.created)) : h('span', 'row-title', monthName(b.month) || day(b.created))), h('div', 'charge-end', h('b', '', cash(b.cents)), h('span', 'tone quiet', { new: 'Not sent yet', sent: 'Sent', open: 'Not paid yet', paid: 'Paid', failed: 'Payment failed' }[b.state] ?? say(b.state ?? ''))))))))
}
