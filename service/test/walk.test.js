// The whole way through, over HTTP, against the pretend GitHub and Stripe: sign in, install, fix one issue, merge it, owe $5.
import test from 'node:test'
import assert from 'node:assert/strict'
import { startDemo } from '../src/demo.js'

function browser(site) {
  const jar = new Map()
  let csrf = ''
  async function go(url, { method = 'GET', form, json, follow = true } = {}) {
    const r = await fetch(new URL(url, site), {
      method, redirect: 'manual',
      headers: { cookie: [...jar].map(([k, v]) => `${k}=${v}`).join('; '), ...(json && { 'content-type': 'application/json', 'x-csrf': csrf, origin: site }) },
      body: form ?? (json && JSON.stringify(json)),
    })
    for (const c of r.headers.getSetCookie()) { const [pair] = c.split(';'), at = pair.indexOf('='); jar.set(pair.slice(0, at), pair.slice(at + 1)) }
    const to = r.headers.get('location')
    if (to && follow) return go(to)
    const text = await r.text()
    return { status: r.status, to, text, data: r.headers.get('content-type')?.includes('json') ? JSON.parse(text) : null }
  }
  const api = async (path, json) => {
    const r = await go(path, json ? { method: 'POST', json } : {})
    assert.ok(r.status < 300, `${path} gave ${r.status}: ${r.text.slice(0, 200)}`)
    if (r.data?.csrf) csrf = r.data.csrf
    return r.data
  }
  return { go, api }
}

const until = async (what, fn) => {
  for (const end = Date.now() + 60_000; Date.now() < end; await new Promise(r => setTimeout(r, 200))) { const v = await fn(); if (v) return v }
  assert.fail(`timed out waiting for ${what}`)
}

test('sign in, install, fix an issue, merge it and owe for it', { timeout: 120_000 }, async t => {
  const d = await startDemo({ pace: 20, ciMs: 20 })
  t.after(() => d.close())
  const { go, api } = browser(d.site)

  const start = await go('/auth/github', { follow: false })
  const inn = await go(start.to + '&as=sam')
  assert.ok(inn.status < 300, `sign-in gave ${inn.status}: ${inn.text.slice(0, 200)}`)
  assert.equal((await api('/api/me')).user.login, 'sam')

  const pick = await go('/install', { follow: false }), state = new URL(pick.to).searchParams.get('state')
  await go(pick.to.split('?')[0], { method: 'POST', form: new URLSearchParams([['state', state], ['repo', String(d.repos.tides.id)], ['repo', String(d.repos.notes.id)]]) })
  const tides = (await api('/api/projects')).find(p => p.repo === 'harbour/tide-table')
  assert.ok(tides, 'the installed project is listed')
  await api(`/api/projects/${tides.id}`, { on: true })
  await api('/api/money/limit', { cents: 2000 })

  const issue = await until('the issues', async () => (await api(`/api/issues?project=${tides.id}`)).find(i => i.trusted))
  const job = await api(`/api/issues/${issue.id}/fix`, {})
  const open = await until('a pull request', async () => { const j = await api(`/api/jobs/${job.id}`); return ['queued', 'working'].includes(j.state) ? null : j })
  assert.equal(open.state, 'open', open.why ?? '')
  assert.ok(open.prUrl && open.diff, 'there is a pull request and a diff to read')

  await api(`/api/jobs/${job.id}/merge`, {})
  const money = await until('the charge', async () => { const m = await api('/api/money'); return m.charges.length ? m : null })
  assert.equal(money.charges[0].cents, 500)
  assert.equal(money.charges[0].state, 'waiting')
  assert.equal(money.month.charged, 0, 'nothing is charged until it has stayed in for 14 days')
})
