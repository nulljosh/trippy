// The whole path a customer walks: sign up, install, limit, fix, merge, charge, bill.
import test from 'node:test'
import assert from 'node:assert/strict'
import { readdirSync } from 'node:fs'
import { join } from 'node:path'
import { quick, world } from './help.js'
import { tick } from '../src/money.js'

test('from sign-up to a merged fix to a paid bill', async t => {
  const d = await world(); t.after(() => d.close())
  const sam = d.person('sam')
  assert.equal((await sam.raw('GET', '/api/me')).status, 401)
  const { me, at } = await sam.signIn()
  assert.equal(at, '/app')
  assert.equal(me.user.login, 'sam'); assert.equal(me.demo, true); assert.equal(me.installed, false); assert.equal(me.limit, 0); assert.match(me.blocked, /limit/)
  assert.equal((await sam.install(d.repos.tides, d.repos.notes)).at, '/app/projects')
  const [notes, p] = await sam.get('/api/projects')
  assert.equal(notes.private, true); assert.equal(p.repo, 'harbour/tide-table'); assert.equal(p.on, false); assert.equal(p.openIssues, 8)
  assert.equal((await sam.post(`/api/projects/${p.id}`, { on: true })).on, true)
  const issues = await sam.get('/api/issues')
  assert.equal(issues.length, 8); assert.equal(issues.filter(i => !i.trusted).length, 3)

  const first = issues.find(i => i.number === 1)
  assert.match((await sam.post(`/api/issues/${first.id}/fix`)).error, /limit/)
  assert.equal((await sam.post('/api/money/limit', { cents: 2000 })).limit, 2000)
  const job = await sam.post(`/api/issues/${first.id}/fix`)
  assert.equal(job.state, 'queued')
  assert.equal(await d.work(), 1)
  const open = await sam.get(`/api/jobs/${job.id}`)
  assert.equal(open.state, 'open', open.why); assert.deepEqual(open.files, ['src/time.js', 'test/issue-1.test.js']); assert.equal(open.tests.proof, true); assert.match(open.diff, /padStart/); assert.ok(open.events.length > 5)
  assert.deepEqual(readdirSync(join(d.config.dataDir, 'work')), [], 'the code is gone, the diff is kept')
  const pr = d.github.repos[0].pulls.get(9)
  assert.match(pr.branch, /^trippy\/issue-1-/); assert.match(pr.body, /Fixes #1/); assert.match(pr.body, /7 passed after \(run 2 times/i)
  assert.equal((await sam.get('/api/me')).used.open, 500)
  assert.equal(d.row(job.id).cost_usd > 0, true)

  assert.equal((await sam.post(`/api/jobs/${job.id}/merge`)).state, 'merged')
  await d.settle()   // GitHub now says the same thing a second time
  const c = d.charge(job.id)
  assert.equal(c.state, 'waiting'); assert.equal(c.cents, 500)
  assert.deepEqual((await sam.get('/api/me')).used, { charged: 0, waiting: 500, open: 0, left: 1500 })
  assert.equal((await sam.get('/api/issues')).length, 7, 'merging closed the issue')

  const { url } = await sam.post('/api/money/card')
  await sam.raw('POST', url, { form: { card: 'good' } }); await d.settle()
  assert.equal((await sam.get('/api/me')).card, true)

  d.days(13); await tick(d.ctx); assert.equal(d.charge(job.id).state, 'waiting')
  d.days(2); await tick(d.ctx); assert.equal(['due', 'billed'].includes(d.charge(job.id).state), true)
  d.days(31); await tick(d.ctx); await tick(d.ctx); await d.settle()
  const invoices = d.stripe.all('in')
  assert.equal(invoices.length, 1); assert.equal(invoices[0].total, 500); assert.equal(invoices[0].status, 'paid')
  await sam.signIn()
  const money = await sam.get('/api/money')
  assert.equal(money.bills.length, 1); assert.equal(money.bills[0].state, 'paid'); assert.equal(money.charges[0].state, 'billed')
})

test('fix all, live updates, stop, close, retry and take back', async t => {
  const d = await world({ engine: quick({ files: { 'NOTE-%n.md': 'hello %n\n' } }) }); t.after(() => d.close())
  const sam = await d.sam({ limit: 2000 })
  const seen = [], ctl = new AbortController(), r = await fetch(d.site + '/api/stream', { headers: { cookie: Object.entries(sam.jar).map(x => x.join('=')).join('; ') }, signal: ctl.signal })
  ;(async () => { for await (const c of r.body) seen.push(Buffer.from(c).toString()) })().catch(() => {})
  const all = await sam.post('/api/fix-all')
  assert.equal(all.queued, 4); assert.equal(all.skipped, 4); assert.match(all.why, /limit of \$20 is taken.*3 by people outside/)
  const [a, b] = await sam.get('/api/jobs')
  assert.equal((await sam.post(`/api/jobs/${a.id}/stop`)).state, 'stopped')
  assert.equal((await sam.post(`/api/jobs/${a.id}/stop`)).status, 409)
  await d.work()
  assert.equal((await sam.get('/api/jobs?state=open')).length, 3)
  assert.equal((await sam.post(`/api/jobs/${b.id}/close`)).state, 'closed'); await d.settle()
  assert.equal(d.charge(b.id), undefined)
  const again = await sam.post(`/api/jobs/${a.id}/retry`)
  assert.notEqual(again.id, a.id); assert.equal(again.state, 'queued')
  const [m] = await sam.get('/api/jobs?state=open')
  await sam.post(`/api/jobs/${m.id}/merge`)
  const back = await sam.post(`/api/jobs/${m.id}/takeback`)
  assert.equal(back.charge.state, 'dropped'); assert.equal(back.state, 'merged')
  assert.equal((await sam.post(`/api/jobs/${m.id}/takeback`)).status, 409)
  await new Promise(r => setTimeout(r, 600)); ctl.abort()
  const text = seen.join('')
  assert.match(text, /event: job\ndata: \{/); assert.match(text, /event: me\ndata: \{/); assert.match(text, /"state":"merged"/)
})

test('a stopped job stops, wherever it is', async t => {
  let begun, go = new Promise(r => { begun = r })
  const d = await world({ engine: (task, { signal }) => { begun(); return new Promise((_, no) => signal.addEventListener('abort', () => no(Object.assign(new Error('stopped'), { cost: { usd: 1, calls: [] } })))) } }); t.after(() => d.close())
  const sam = await d.sam(), i = (await sam.get('/api/issues'))[0], j = await sam.post(`/api/issues/${i.id}/fix`, { yes: true }), work = d.work()
  await go
  assert.equal((await sam.post(`/api/jobs/${j.id}/stop`)).state, 'stopped')
  await work
  assert.equal(d.row(j.id).state, 'stopped'); assert.equal(d.row(j.id).cost_usd, 1, 'what it cost is still written down')
  assert.equal(d.github.repos[0].pulls.size, 0); assert.deepEqual(readdirSync(join(d.config.dataDir, 'work')), [])
})

test('every other way a fix can end is said in plain words', async t => {
  let next
  const d = await world({ engine: (...a) => next(...a) }); t.after(() => d.close())
  const sam = await d.sam()
  for (const [n, engine, state, why] of [
    [1, quick({ outcome: 'done', why: 'It is there already.' }), 'done', /already/], [2, quick({ outcome: 'stuck', why: 'Which one?' }), 'person', /Which one/], [4, quick({ outcome: 'failed', why: 'No room.' }), 'failed', /No room/],
    [5, async () => { throw new TypeError('x is not a function') }, 'failed', /on our side/], [7, quick({ files: { '.github/workflows/x.yml': 'on: push\n' } }), 'person', /CI workflow/],
    [1, quick({ files: { '.gitattributes': '* filter=x\n' } }), 'person', /git run things/], [2, quick({ diff: 'diff --git a/../x b/../x\nnew file mode 100644\n--- /dev/null\n+++ b/../x\n@@ -0,0 +1 @@\n+x\n' }), 'failed', /does not fit/],
    [4, quick({ diff: 'diff --git a/l b/l\nnew file mode 120000\n--- /dev/null\n+++ b/l\n@@ -0,0 +1 @@\n+/etc/passwd\n\\ No newline at end of file\n' }), 'person', /points out of the project/],
  ]) {
    next = engine
    const j = await d.fixed(sam, n)
    assert.equal(j.state, state, j.why); assert.match(j.why, why); assert.equal(j.why.includes('function'), false)
  }
  assert.equal(d.github.repos[0].pulls.size, 0)
})
