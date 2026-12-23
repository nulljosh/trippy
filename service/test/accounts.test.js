import test from 'node:test'
import assert from 'node:assert/strict'
import { startDemo } from '../src/demo.js'
import { browser } from './help.js'

test('register, confirm, sign in, forget, reset', { timeout: 120_000 }, async t => {
  const d = await startDemo({ worker: false }); t.after(() => d.close())
  const send = (b, path, fields, origin = d.site) => fetch(d.site + path, { method: 'POST', redirect: 'manual', headers: { origin, 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams(fields) })
  const who = { email: 'Ana@Example.com', password: 'correct horse battery' }, link = () => new URL(d.ctx.outbox.at(-1).link)

  assert.equal((await send(null, '/register', who, 'https://evil.example')).status, 403)
  assert.equal((await send(null, '/register', { email: 'nope' })).status, 400)
  assert.equal((await send(null, '/register', { email: who.email })).status, 200)
  assert.equal((await send(null, '/login', who)).status, 401, 'not before the address is confirmed')

  const b = browser(d.site), token = link().searchParams.get('t')
  assert.equal((await b.go(link().href)).status, 200)
  assert.equal((await send(null, '/verify', { t: token, password: 'short' })).status, 400)
  const done = await send(null, '/verify', { t: token, password: who.password })
  assert.equal(done.status, 303); assert.match(done.headers.get('set-cookie'), /HttpOnly/)
  assert.equal((await send(null, '/verify', { t: token, password: who.password })).status, 400, 'a link works once')

  const inn = await send(null, '/login', who), cookie = inn.headers.get('set-cookie').split(';')[0]
  assert.equal(inn.status, 303)
  const me = await fetch(d.site + '/api/me', { headers: { cookie } })
  assert.equal(me.status, 200); assert.equal((await me.json()).user.login, 'ana@example.com')
  const wrong = await send(null, '/login', { ...who, password: 'not the password' })
  assert.equal(wrong.status, 401); assert.match(wrong.headers.get('content-type'), /html/); assert.match(await wrong.text(), /do not match/)
  await send(null, '/register', { email: who.email })
  assert.equal(d.ctx.outbox.at(-1).type, 'recovery', 'an address that has an account is sent a way in, not a second one')

  const mails = d.ctx.outbox.length
  assert.equal((await send(null, '/forgot', { email: 'nobody@example.com' })).status, 200)
  assert.equal(d.ctx.outbox.length, mails, 'no mail for an address nobody has, and the page looks the same')
  await send(null, '/forgot', { email: who.email })
  const reset = link().searchParams.get('t')
  assert.equal((await send(null, '/reset', { t: reset, password: 'a different long one' })).status, 200)
  assert.equal((await fetch(d.site + '/api/me', { headers: { cookie } })).status, 401, 'the old sign-in is gone')
  assert.equal((await send(null, '/login', who)).status, 401)
  assert.equal((await send(null, '/login', { ...who, password: 'a different long one' })).status, 303)
})
