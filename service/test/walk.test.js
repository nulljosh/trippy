// The whole way through, over HTTP, against the pretend GitHub and Stripe: sign in, install, fix one issue, merge it, owe $3 for a small one.
import test from 'node:test'
import assert from 'node:assert/strict'
import { fixed, ready, until } from './help.js'

test('sign in, install, fix an issue, merge it and owe for it', { timeout: 120_000 }, async t => {
  const { sam, trusted } = await ready(t)
  const open = await fixed(sam, trusted[0])
  assert.ok(open.prUrl && open.diff, 'there is a pull request and a diff to read')

  await sam.api(`/api/jobs/${open.id}/merge`, {})
  const money = await until('the charge', async () => { const m = await sam.api('/api/money'); return m.charges.length ? m : null })
  assert.equal(money.charges[0].cents, 300)
  assert.equal(money.charges[0].state, 'waiting')
  assert.equal(money.month.charged, 0, 'nothing is charged until it has stayed in for 14 days')
})
