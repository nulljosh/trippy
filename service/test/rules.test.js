// The promises that are about money and safety (DESIGN.md, "Rules that hold everywhere"), tried from outside.
import test from 'node:test'
import assert from 'node:assert/strict'
import { tick } from '../src/money.js'
import { fixed, ready, signIn, until } from './help.js'

const fix = (who, issue, body = {}) => who.go(`/api/issues/${issue.id}/fix`, { method: 'POST', json: body })
const merge = async (sam, job) => { await sam.api(`/api/jobs/${job.id}/merge`, {}); return until('the charge', async () => (await sam.api('/api/money')).charges[0]) }

test('a stranger\'s issue waits for a yes', { timeout: 120_000 }, async t => {
  const { sam, strangers } = await ready(t)
  const no = await fix(sam, strangers[0])
  assert.ok(no.status >= 400 && no.status < 500, `a stranger's issue started without a yes: ${no.status}`)
  assert.equal((await sam.api('/api/jobs')).length, 0)
  const yes = await fix(sam, strangers[0], { yes: true })
  assert.ok(yes.status < 300, yes.text)
})

test('nothing starts past the monthly limit', { timeout: 120_000 }, async t => {
  const { sam, trusted } = await ready(t, { limit: 2000 })
  assert.ok((await fix(sam, trusted[0])).status < 300)
  const second = await fix(sam, trusted[1])
  assert.ok(second.status >= 400 && second.status < 500, `a second fix of up to $20 fitted a $20 limit: ${second.status}`)
  assert.match(second.data.error, /limit/i)
  const all = await sam.api('/api/fix-all', {})
  assert.equal((await sam.api('/api/jobs')).length, 1, JSON.stringify(all).slice(0, 200))
})

test('taken back within 14 days, it costs nothing', { timeout: 120_000 }, async t => {
  const { sam, trusted } = await ready(t)
  const job = await fixed(sam, trusted[0])
  assert.equal((await merge(sam, job)).state, 'waiting')
  await sam.api(`/api/jobs/${job.id}/takeback`, {})
  const money = await sam.api('/api/money')
  assert.equal(money.charges[0].state, 'dropped')
  assert.equal(money.month.waiting, 0)
})

test('it is owed after 14 days and billed once when the month is over', { timeout: 120_000 }, async t => {
  let ahead = 0
  const { d, sam, trusted } = await ready(t, { now: () => new Date(Date.now() + ahead) })
  await merge(sam, await fixed(sam, trusted[0]))
  const charge = () => d.ctx.db.get('select state from charges').state, bills = () => d.ctx.db.all('select cents from bills')

  ahead = 13 * 864e5
  await tick(d.ctx)
  assert.equal(charge(), 'waiting')
  ahead = 15 * 864e5
  await tick(d.ctx)
  assert.equal(charge(), 'due')
  ahead = 60 * 864e5
  await tick(d.ctx); await tick(d.ctx)
  assert.deepEqual(bills().map(b => b.cents), [300])
})

test('another account sees nothing, and a write needs the page\'s own key', { timeout: 120_000 }, async t => {
  const { d, sam, trusted } = await ready(t)
  const job = await fixed(sam, trusted[0])
  d.github.user('eve')
  const eve = await signIn(d, 'eve')
  assert.equal((await eve.go(`/api/jobs/${job.id}`)).status, 404)
  assert.equal((await eve.go(`/api/jobs/${job.id}/merge`, { method: 'POST', json: {} })).status, 404)
  assert.equal((await eve.api('/api/jobs')).length, 0)

  const forged = await sam.go('/api/money/limit', { method: 'POST', form: JSON.stringify({ cents: 999_900 }) })
  assert.equal(forged.status, 403)
  for (const hook of ['/hooks/github', '/hooks/stripe']) {
    const r = await fetch(d.site + hook, { method: 'POST', headers: { 'content-type': 'application/json', 'x-github-event': 'ping', 'x-github-delivery': 'x', 'x-hub-signature-256': 'sha256=00', 'stripe-signature': 't=1,v1=00' }, body: '{}' })
    assert.ok(r.status >= 400 && r.status < 500, `${hook} took an unsigned message: ${r.status}`)
  }
})
