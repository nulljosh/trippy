// Team: who is in it, who may join, and the way out.
import { h, clean } from './dom.js'
import { store, call, refresh } from './api.js'
import { ui, act, ask, send, head, loading, failed, toast } from './ui.js'
import { say, hidden } from './parts.js'
import { plural, isOwner } from './words.js'
import { go } from './app.js'

/** The picture GitHub has, over the first letter of the name in case it does not come. */
export function face(user) {
  const el = h('span', { class: 'face', 'aria-hidden': 'true' }, clean(user?.name || user?.login || '?').trim().slice(0, 1).toUpperCase())
  let ok = false; try { const u = new URL(user?.avatar, location.href); ok = u.origin === location.origin || u.hostname === 'avatars.githubusercontent.com' } catch { /* no picture */ }
  if (ok && user.avatar) el.append(h('img', { src: user.avatar, alt: '', width: 32, height: 32, loading: 'lazy', on: { error: e => e.currentTarget.remove() } }))
  return el
}

const invite = role => act('invite', async () => {
  const got = await call('/api/team/invite', { role }), to = got.url ?? got.link ?? (got.token && `/join/${encodeURIComponent(got.token)}`)
  if (!to) throw new Error('No link came back. Try again.')
  ui.invite = new URL(to, location.href).href; await refresh('team')
})
const copy = async () => { try { await navigator.clipboard.writeText(ui.invite); toast('Copied.') } catch { const i = document.getElementById('link'); i.focus(); i.select(); toast('Press copy on your keyboard. The link is selected.', true) } }
const remove = m => ask({ title: `Remove ${clean(m.login)}?`, text: 'They lose access to this team at once.', yes: 'Remove', bad: true, go: () => act('remove ' + m.login, async () => { await call('/api/team/remove', { login: m.login }); await refresh('team') }, 'Removed.') })
const leave = m => ask({ title: 'Leave this team?', text: 'You lose access to its projects. An owner can invite you again.', yes: 'Leave', bad: true, go: () => act('leave', async () => { await call('/api/team/remove', { login: m.login }); location.assign('/app') }) })
export const signOut = () => act('out', async () => { await call('/api/signout', {}); location.assign('/') })
export const switchTeam = id => act('team', async () => { await call('/api/team/switch', { id }); location.assign('/app') })

export const teamPick = id => store.me?.teams?.length > 1 && h('label', 'pick', hidden('Team'), h('select', { id, on: { change: e => switchTeam(e.target.value) } }, store.me.teams.map(t => h('option', { value: t.id, selected: t.id === store.me.team.id }, clean(t.name)))))

export function team() {
  const t = store.team, me = store.me
  if (!t || !me) return h('div', 'page', head('Team'), store.wrong.team ? failed('your team', store.wrong.team, () => refresh('team')) : loading(3))
  const own = isOwner(me), list = t.members ?? [], role = ui.draft.role ?? 'member'
  const kind = (value, name, why) => h('label', 'choice', h('input', { type: 'radio', name: 'role', checked: role === value, on: { change: () => { ui.draft.role = value; delete ui.invite; ui.redraw() } } }), h('span', '', h('b', '', name), h('small', '', why)))
  return h('div', 'page', head(say(me.team.name), plural(list.length, 'person', 'people'), h('div', 'phone-only', teamPick('team-page'))),
    h('ul', 'members', list.map(m => h('li', { key: m.login }, face(m), h('div', 'row-main', h('span', 'row-title', say(m.name || m.login)), h('span', 'row-sub', say(m.login), m.login === me.user.login && ', you')), h('span', 'tone quiet', m.role === 'owner' ? 'Owner' : 'Member'),
      own && m.login !== me.user.login && send('remove ' + m.login, 'Remove', 'quiet small', () => remove(m), { 'aria-label': `Remove ${clean(m.login)}` }),
      m.login === me.user.login && list.length > 1 && (m.role !== 'owner' || list.filter(x => x.role === 'owner').length > 1) && send('leave', 'Leave', 'quiet small', () => leave(m))))),
    h('section', { 'aria-labelledby': 't-add' }, h('h2', { id: 't-add' }, 'Add somebody'), own ? [
      h('fieldset', 'choices', h('legend', 'sr', 'What they may do'), kind('member', 'Member', 'Starts, merges and closes fixes.'), kind('owner', 'Owner', 'Also changes the limit, the card and the team.')),
      ui.invite ? h('div', 'invite', h('label', { for: 'link' }, 'Send them this link. It works once.'), h('div', 'field-row', h('input', { id: 'link', class: 'mono', readonly: true, value: ui.invite, on: { focus: e => e.currentTarget.select() } }), send('copy', 'Copy', 'go', copy))) : send('invite', 'Make a link', 'go', () => invite(role)),
      t.invites?.length > 0 && !ui.invite && h('p', 'dim small-note', `${plural(t.invites.length, 'link')} not used yet. Each one ends after a week.`)
    ] : h('p', 'dim', 'Only an owner of the team can add or remove people.')),
    h('section', 'line out', h('p', 'dim', 'Signed in as ', say(me.user.login)), send('out', 'Sign out', 'quiet', signOut)))
}
