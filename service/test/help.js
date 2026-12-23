// What the tests that go over HTTP share: a browser with cookies, and the steps from nothing to a project that is on.
import assert from 'node:assert/strict'
import { startDemo } from '../src/demo.js'

export function browser(site) {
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

export const until = async (what, fn) => {
  for (const end = Date.now() + 60_000; Date.now() < end; await new Promise(r => setTimeout(r, 200))) { const v = await fn(); if (v) return v }
  assert.fail(`timed out waiting for ${what}`)
}


export async function signIn(d, who) {
  const b = browser(d.site), start = await b.go('/auth/github', { follow: false })
  const inn = await b.go(start.to + '&as=' + who)
  assert.ok(inn.status < 300, `sign-in gave ${inn.status}: ${inn.text.slice(0, 200)}`)
  await b.api('/api/me')
  return b
}

/** A demo where Sam has signed in, installed Trippy, turned the sample project on and set a monthly limit. */
export async function ready(t, { limit = 2000, ...more } = {}) {
  const d = await startDemo({ pace: 20, ciMs: 20, ...more })
  t.after(() => d.close())
  const sam = await signIn(d, 'sam')
  const pick = await sam.go('/install', { follow: false }), state = new URL(pick.to).searchParams.get('state')
  await sam.go(pick.to.split('?')[0], { method: 'POST', form: new URLSearchParams([['state', state], ['repo', String(d.repos.tides.id)], ['repo', String(d.repos.notes.id)]]) })
  const tides = (await sam.api('/api/projects')).find(p => p.repo === 'harbour/tide-table')
  assert.ok(tides, 'the installed project is listed')
  await sam.api(`/api/projects/${tides.id}`, { on: true })
  await sam.api('/api/money/limit', { cents: limit })
  const issues = await until('the issues', async () => { const l = await sam.api(`/api/issues?project=${tides.id}`); return l.length ? l : null })
  return { d, sam, tides, issues, trusted: issues.filter(i => i.trusted), strangers: issues.filter(i => !i.trusted) }
}

/** Presses Fix and waits for the pull request. */
export async function fixed(sam, issue) {
  const job = await sam.api(`/api/issues/${issue.id}/fix`, {})
  const open = await until('a pull request', async () => { const j = await sam.api(`/api/jobs/${job.id}`); return ['queued', 'working'].includes(j.state) ? null : j })
  assert.equal(open.state, 'open', open.why ?? '')
  return open
}
