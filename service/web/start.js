// The way to the first fix: three steps, one open at a time.
import { h, icon } from './dom.js'
import { store, call, refresh } from './api.js'
import { ui, act, send, head, loading, blank } from './ui.js'
import { issueRows, STRANGERS } from './work.js'
import { TERMS, say, button } from './parts.js'
import { piles, isOwner, money, plural, cents, blocked } from './words.js'
import { projectSwitch } from './projects.js'

/** A new team sees this instead of Work, until its first fix has started. */
export const starting = () => store.me && store.jobs?.length === 0

/** The monthly limit: three amounts to pick from, or any other. */
export function limitForm(words, after) {
  const { limit, price } = store.me, text = ui.draft.limit ?? String((limit || 5000) / 100), amount = cents(text)
  const set = v => { ui.draft.limit = v; ui.redraw() }, n = amount == null ? null : Math.floor(amount / price)
  const save = async e => {
    e.preventDefault()
    if (amount == null) return document.getElementById('limit').focus()
    if (await act('limit', async () => { await call('/api/money/limit', { cents: amount }); await refresh('me', 'money') }, `Your limit is ${money(amount)} a month.`)) { delete ui.draft.limit; ui.redraw(); after?.() }
  }
  return h('form', { class: 'limit', novalidate: true, on: { submit: save } },
    h('div', 'amounts', [5, 10, 20].map(k => h('button', { type: 'button', class: 'amount', 'aria-pressed': String(amount === k * price), on: { click: () => set(String(k * price / 100)) } }, h('b', '', money(k * price)), h('span', '', plural(k, 'fix'))))),
    h('div', 'field-row', h('label', { for: 'limit' }, 'Limit for each month'), h('span', 'dollars', h('span', { 'aria-hidden': 'true' }, '$'), h('input', { id: 'limit', inputmode: 'decimal', autocomplete: 'off', value: text, 'aria-invalid': amount == null ? 'true' : null, 'aria-describedby': 'limit-says', on: { input: e => set(e.target.value) } })),
      send('limit', words, amount === limit ? 'quiet' : 'go', () => {}, { type: 'submit' })),
    h('p', { id: 'limit-says', class: amount == null ? 'wrong' : 'dim' }, amount == null ? 'Write an amount, like 50.' : n ? `At most ${plural(n, 'fix')} a month. You pay only for the ones you merge.` : amount ? `One fix is ${money(price)}, so nothing would start.` : 'Nothing would start.'))
}

export function start() {
  const { me, projects, issues } = store, own = isOwner(me)
  if (!me || !store.jobs) return loading(3)
  if (me.installed && projects && !projects.some(p => p.on)) ui.picking = true   // stay until they say so, or the second switch could not be reached
  const picked = me.installed && projects?.some(p => p.on) && !ui.picking, some = projects?.some(p => p.on), limited = me.limit >= me.price
  const step = !picked ? 1 : !limited ? 2 : 3, p = piles(issues ?? [], []), ours = p.waiting.length > 0, easy = (ours ? p.waiting : p.strangers).slice(0, 6), stop = blocked(me)
  const part = (n, title, done, ...kids) => h('li', { key: 'step' + n, class: n < step ? 'past' : n === step ? 'now' : 'next', 'aria-current': n === step ? 'step' : null },
    h('span', { class: 'dot', 'aria-hidden': 'true' }, n < step ? icon('check') : n), h('div', '', h('h2', '', title, n < step && h('span', 'sr', ', done')), n < step ? done && h('p', 'dim', done) : n === step && kids))
  return h('div', 'page start', head('Your first fix', 'Three short steps.'), h('ol', 'three',
    part(1, 'Pick your projects', projects && [`${plural(projects.filter(x => x.on).length, 'project')} on. `, h('a', { href: '/app/projects' }, 'Change')],
      !me.installed ? [h('p', '', 'GitHub asks which projects Trippy may see. It sees only those.'), h('p', 'dim', TERMS.code), h('a', { class: 'btn go', href: '/install' }, 'Pick projects on GitHub')]
        : !projects ? loading(2) : projects.length ? [h('p', '', 'Turn on the ones Trippy may fix.'), h('div', 'switches', projects.map(projectSwitch)), button('Next', some ? 'go' : 'quiet', () => { ui.picking = false; ui.redraw() }, { disabled: !some })] : [h('p', '', 'No projects yet.'), h('a', { class: 'btn go', href: '/install' }, 'Pick projects on GitHub')]),
    part(2, 'Set a monthly limit', me.limit > 0 && [`${money(me.limit)}. `, h('a', { href: '/app/money' }, 'Change')], own ? [h('p', '', `A fix is ${money(me.price)} once you merge it, and nothing if you do not. ${TERMS.price}`), limitForm('Set limit')] : h('p', '', 'An owner of the team sets the limit. Ask one, then come back.')),
    part(3, 'Pick an issue', '', !issues ? loading(3) : stop ? h('p', '', say(stop.why)) : easy.length ? [h('p', '', ours ? 'A small, clear one is best for the first time.' : STRANGERS), issueRows(easy, true)] : blank('issue', 'No open issues', 'Write one on GitHub. It shows up here.'))))
}
