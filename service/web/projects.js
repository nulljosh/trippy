// Projects: which ones Trippy may fix, and how.
import { h, icon, clean } from './dom.js'
import { store, call, refresh } from './api.js'
import { ui, act, send, head, loading, failed, blank, toggle } from './ui.js'
import { say, hidden } from './parts.js'
import { plural, num, shortRepo, BY_HAND } from './words.js'

const change = (p, body, words) => act('project ' + p.id, async () => {
  const old = { ...p }; Object.assign(p, body); ui.redraw()
  try { await call(`/api/projects/${encodeURIComponent(p.id)}`, body) } catch (e) { Object.assign(p, old); throw e }
  await refresh('projects', 'issues')
}, words)

const owner = repo => clean(repo).split('/').slice(0, -1).join('/')
export const projectSwitch = p => toggle([h('span', 'name', say(shortRepo(p.repo)), p.private && h('span', 'kind', 'Private'))], p.on, e => change(p, { on: e.target.checked }),
  { id: 'on-' + p.id, hint: [say(owner(p.repo)), owner(p.repo) && ', ', plural(p.openIssues ?? 0, 'open issue')] })

function auto(p) {
  const { canAutoMerge, mergedByHand = 0 } = store.me ?? {}, id = 'auto-' + p.id
  if (canAutoMerge) return toggle('Merge for me', p.autoMerge, e => change(p, { autoMerge: e.target.checked }, e.target.checked ? 'Trippy merges fixes here when they pass.' : 'You merge every fix here.'),
    { id, hint: 'Only when your tests passed twice and the last reader agrees. Each one still counts as a merged fix.' })
  return [toggle('Merge for me', false, () => {}, { id, disabled: true, hint: `Locked until your team has merged ${BY_HAND} fixes by hand. ${num(mergedByHand)} so far.` }), h('div', { class: 'five', 'aria-hidden': 'true' }, Array.from({ length: BY_HAND }, (_, i) => h('i', i < mergedByHand ? 'done' : '')))]
}

function card(p) {
  const d = ui.draft['p' + p.id] ?? {}, now = k => d[k] ?? p[k] ?? '', dirty = ['rules', 'setup', 'test'].some(k => now(k) !== (p[k] ?? '')), id = k => `${k}-${p.id}`
  const type = k => ({ id: id(k), value: now(k), 'aria-describedby': id(k) + '-why', on: { input: e => { (ui.draft['p' + p.id] ??= {})[k] = e.target.value; ui.redraw() } } })
  const field = (k, name, why, el) => h('div', 'field', h('label', { for: id(k) }, name), h('p', { id: id(k) + '-why', class: 'dim' }, why), el)
  const save = async e => { e.preventDefault(); if (dirty && await change(p, { rules: now('rules'), setup: now('setup'), test: now('test') }, 'Saved.')) { delete ui.draft['p' + p.id]; ui.redraw() } }
  return h('li', { key: p.id, class: 'project' }, projectSwitch(p), p.on && h('details', '', h('summary', '', 'Rules and tests', hidden(` for ${shortRepo(p.repo)}`), p.autoMerge && h('span', 'kind', 'Merges for you')),
    h('form', { on: { submit: save } },
      field('rules', 'Rules', 'Trippy follows these in every fix here. For example: do not add packages.', h('textarea', { rows: 3, maxlength: 4000, ...type('rules') })),
      field('setup', 'Setup command', 'Runs first, to install packages. Leave empty and Trippy works it out.', h('input', { class: 'mono', autocapitalize: 'off', spellcheck: 'false', autocomplete: 'off', ...type('setup') })),
      field('test', 'Test command', 'Runs before and after each fix. Leave empty and Trippy works it out.', h('input', { class: 'mono', autocapitalize: 'off', spellcheck: 'false', autocomplete: 'off', ...type('test') })),
      h('div', 'ends', send('project ' + p.id, 'Save', dirty ? 'go' : 'quiet', () => {}, { type: 'submit', disabled: !dirty }))),
    h('div', 'auto', auto(p))))
}

export function projects() {
  const all = store.projects, add = h('a', { class: 'btn quiet', href: '/install' }, 'Add projects')
  if (!all) return h('div', 'page', head('Projects'), store.wrong.projects ? failed('your projects', store.wrong.projects, () => refresh('projects')) : loading(4))
  const words = (ui.draft.projects ?? '').trim().toLowerCase(), list = all.filter(p => p.repo.toLowerCase().includes(words)), on = all.filter(p => p.on).length
  ui.order ??= new Map([...all].sort((a, b) => b.on - a.on || a.repo.localeCompare(b.repo)).map((p, i) => [p.id, i]))   // a row stays put when its switch is turned
  list.sort((a, b) => (ui.order.get(a.id) ?? 1e9) - (ui.order.get(b.id) ?? 1e9))
  return h('div', 'page', head('Projects', all.length > 0 && `${num(on)} of ${num(all.length)} on. Trippy works only in these.`, add),
    all.length > 10 && h('div', 'filter', h('label', 'find', icon('search'), hidden('Search projects'), h('input', { type: 'search', placeholder: 'Search', value: ui.draft.projects ?? '', on: { input: e => { ui.draft.projects = e.target.value; ui.redraw() } } }))),
    all.length ? list.length ? h('ul', 'projects', list.map(card)) : blank('search', 'Nothing found') : blank('folder', 'No projects yet', 'Pick them on GitHub. Trippy sees only the ones you pick.'))
}
