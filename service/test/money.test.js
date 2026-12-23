import test from 'node:test'
import assert from 'node:assert/strict'
import { execFile } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { promisify } from 'node:util'
import { quick, world } from './help.js'
import { blocked, tick, used } from '../src/money.js'

const own = quick({ files: { 'NOTE-%n.md': 'hello %n\n' } })   // a file of its own for each issue, so they all fit together
const start = async (t, o) => { const d = await world({ engine: own, ...o }); t.after(() => d.close()); return d }
const merge = async (d, sam, n) => { const j = await d.fixed(sam, n); assert.equal(j.state, 'open', j.why); await sam.post(`/api/jobs/${j.id}/merge`); await d.settle(); return j }
const team = d => d.ctx.db.get('select * from teams')
const card = async (d, sam, kind) => { await sam.raw('POST', (await sam.post('/api/money/card')).url, { form: { card: kind } }); await d.settle() }

test('a revert or a take back within 14 days drops the charge, and later it stays', async t => {
  const d = await start(t), sam = await d.sam(), r = d.repos.tides
  const a = await merge(d, sam, 1), b = await merge(d, sam, 2), c = await merge(d, sam, 4), e = await merge(d, sam, 5)
  const pull = j => r.pulls.get(d.row(j.id).pr)
  d.days(13); await sam.signIn()
  d.github.revert(r, pull(a), 'maya'); await d.settle()
  assert.equal(d.row(a.id).state, 'reverted'); assert.equal(d.charge(a.id).state, 'dropped')
  assert.equal((await sam.post(`/api/jobs/${b.id}/takeback`)).charge.state, 'dropped')
  d.days(2); await sam.signIn()   // 15 days, and the tick has not been round yet
  d.github.revert(r, pull(c), 'maya'); await d.settle()
  assert.equal(d.row(c.id).state, 'reverted'); assert.equal(d.charge(c.id).state, 'waiting', 'too late to drop')
  assert.match((await sam.post(`/api/jobs/${e.id}/takeback`)).error, /14 days/)
  await tick(d.ctx)
  assert.deepEqual([a, b, c, e].map(j => d.charge(j.id).state), ['dropped', 'dropped', 'due', 'due'])
})

test('a revert is seen by commit, by number after a squash, and even when its webhook got lost', async t => {
  const d = await start(t), sam = await d.sam(), r = d.repos.tides
  const a = await merge(d, sam, 1), b = await merge(d, sam, 2), c = await merge(d, sam, 4)
  d.github.commit(r, 'main', { 'NOTE-1.md': null }, `Take it out\n\nThis reverts commit ${d.row(a.id).merge_sha.slice(0, 10)}.`, 'maya'); await d.settle()
  assert.equal(d.charge(a.id).state, 'dropped')
  // Squashed with only the title kept, so no commit names the other one. The pull request does.
  d.github.commit(r, 'undo', { 'NOTE-2.md': null }, 'undo', 'maya', { from: 'main' })
  const p = d.github.open(r, { title: 'Revert "Fix: 2"', head: 'undo', base: 'main', body: `Reverts harbour/tide-table#${d.row(b.id).pr}` }, 'maya'); p.squash = ''
  d.github.merge(r, p, 'maya'); await d.settle()
  assert.equal(d.charge(b.id).state, 'dropped')
  const hook = d.github.hook; d.github.hook = () => {}
  d.github.commit(r, 'main', { 'NOTE-4.md': null }, `x\n\nThis reverts commit ${d.row(c.id).merge_sha}.`, 'maya')
  d.github.hook = hook; d.days(15); await tick(d.ctx)
  assert.equal(d.row(c.id).state, 'reverted'); assert.equal(d.charge(c.id).state, 'dropped')
  // Words that only look like it change nothing.
  const e = await merge(d, await (async () => { await sam.signIn(); return sam })(), 5)
  d.github.commit(r, 'main', { 'x.md': 'x' }, `This reverts commit ${'0'.repeat(40)}.\nReverts #1`, 'maya'); await d.settle()
  assert.equal(d.charge(e.id).state, 'waiting')
})

test('nobody pays more than the limit: what would pass it does not start, or is free', async t => {
  const d = await start(t), sam = await d.sam({ limit: 1000 })
  const a = await d.fixed(sam, 1), b = await d.fixed(sam, 2), third = (await sam.get('/api/issues')).find(i => i.number === 4)
  assert.match((await sam.post(`/api/issues/${third.id}/fix`)).error, /limit of \$10 is taken/)
  await sam.post(`/api/jobs/${a.id}/merge`)
  await sam.post('/api/money/limit', { cents: 500 })
  await sam.post(`/api/jobs/${b.id}/merge`); await d.settle()
  assert.deepEqual([d.charge(b.id).state, d.charge(b.id).waived], ['dropped', 1])
  assert.equal((await sam.get('/api/money')).month.waived, 500)
  assert.match((await sam.post(`/api/jobs/${b.id}/takeback`)).error, /nothing/)
  // A limit lowered after the button was pressed: the job waits, and says why.
  await sam.post('/api/money/limit', { cents: 1000 })
  const j = await sam.post(`/api/issues/${third.id}/fix`)
  await sam.post('/api/money/limit', { cents: 500 })
  assert.equal(await d.work(), 0)
  const now = await sam.get(`/api/jobs/${j.id}`); assert.equal(now.state, 'queued'); assert.match(now.why, /limit of \$5/)
  await sam.post('/api/money/limit', { cents: 1000 }); assert.equal(await d.work(), 1)
})

test('two workers in two processes cannot both take the last place, or the same job', async t => {
  const d = await start(t), sam = await d.sam({ limit: 2500 }), db = d.ctx.db
  assert.equal((await sam.post('/api/fix-all')).queued, 5)
  await sam.post('/api/money/limit', { cents: 1000 })   // room for two of the five
  const code = `import { openDb } from ${JSON.stringify(fileURLToPath(new URL('../src/db.js', import.meta.url)))}; import { take } from ${JSON.stringify(fileURLToPath(new URL('../src/worker.js', import.meta.url)))}
    const [dir, me, at] = process.argv.slice(1), ctx = { db: openDb(dir), now: () => new Date(), config: { jobsPerProject: 99, leaseMs: 60000, stripe: {}, freeOpen: 9, maxOpen: 9, noCardFixes: 9, freeCostUsd: 9 } }, got = []
    while (Date.now() < at) {} for (let i = 0; i < 40; i++) { const j = take(ctx, me); if (j) got.push(j.id) } console.log(JSON.stringify(got))`
  const at = String(Date.now() + 1500), run = me => promisify(execFile)(process.execPath, ['--disable-warning=ExperimentalWarning', '--input-type=module', '-e', code, d.config.dataDir, me, at]).then(r => JSON.parse(r.stdout))
  const got = (await Promise.all(['a', 'b', 'c', 'd'].map(run))).flat()
  assert.equal(got.length, 2); assert.equal(new Set(got).size, 2)
  assert.equal(db.get(`select count(*) n from jobs where state = 'working'`).n, 2)
})

test('one invoice a month for a team, with a line for each fix, however often it is started again', async t => {
  const d = await start(t), sam = await d.sam({ card: false }), first = await merge(d, sam, 1)
  await merge(d, sam, 2); await merge(d, sam, 4)
  await sam.post(`/api/jobs/${first.id}/takeback`)
  await card(d, sam, 'good')
  d.days(50)
  // Stripe goes away after the first line. The next round picks up where it was.
  const answer = d.stripe.answer; let n = 0
  d.stripe.answer = function (m, p, b) { if (p === '/invoiceitems' && ++n > 1) throw new Error('away'); return answer.call(this, m, p, b) }
  const err = console.error; console.error = () => {}; await tick(d.ctx); console.error = err
  assert.equal(d.stripe.all('in')[0].status, 'draft')
  d.stripe.answer = answer; await tick(d.ctx); await tick(d.ctx); await d.settle()
  const [inv, ...more] = d.stripe.all('in')
  assert.equal(more.length, 0); assert.equal(inv.total, 1000); assert.equal(inv.lines.length, 2); assert.equal(inv.status, 'paid')
  assert.equal(d.stripe.log.filter(x => /pay$/.test(x)).length, 1)
  assert.deepEqual(d.ctx.db.all('select state, cents from bills').map(b => ({ ...b })), [{ state: 'paid', cents: 1000 }])
})

test('a declined card stops new work, and a new card pays the bill and starts it again', async t => {
  const d = await start(t), sam = await d.sam({ card: false }); await merge(d, sam, 1); await card(d, sam, 'bad')
  d.days(50); await tick(d.ctx); await d.settle(); await sam.signIn()
  assert.match((await sam.get('/api/me')).blocked, /could not be paid/)
  const i = (await sam.get('/api/issues')).find(i => i.number === 2), j = await sam.post(`/api/issues/${i.id}/fix`)
  assert.equal(await d.work(), 0); assert.equal(d.row(j.id).state, 'queued')
  await tick(d.ctx); assert.equal(d.stripe.log.filter(x => /pay$/.test(x)).length, 1, 'the same card is not tried again and again')
  await card(d, sam, 'bad'); assert.match((await sam.get('/api/me')).blocked, /could not be paid/)
  await card(d, sam, 'good'); await d.settle()
  assert.equal((await sam.get('/api/me')).blocked, null); assert.equal((await sam.get('/api/money')).bills[0].state, 'paid')
  assert.equal(await d.work(), 1); assert.equal(d.stripe.all('in').length, 1)
})

test('without a card the bill waits, and so does new work', async t => {
  const d = await start(t), sam = await d.sam({ card: false }); await merge(d, sam, 1)
  d.days(50); await tick(d.ctx); await sam.signIn()
  assert.match((await sam.get('/api/me')).blocked, /no card/); assert.equal(d.stripe.all('in').length, 0)
  await card(d, sam, 'good'); await d.settle(); assert.equal((await sam.get('/api/me')).blocked, null); assert.equal(d.stripe.all('in')[0].status, 'paid')
})

test('rule 11: three open at once for a new team, and one more for each merged fix', async t => {
  const d = await start(t), sam = await d.sam()
  await sam.post('/api/fix-all'); assert.equal(await d.work(), 3)
  assert.match((await sam.get('/api/me')).blocked, /3 pull requests are open/)
  const waiting = await sam.get('/api/jobs?state=queued'); assert.equal(waiting.length, 2); assert.match(waiting[0].why, /Merge or close one/)
  const [a, b] = await sam.get('/api/jobs?state=open')
  await sam.post(`/api/jobs/${a.id}/close`); assert.equal(await d.work(), 1, 'closing one makes room for one')
  await sam.post(`/api/jobs/${b.id}/merge`); assert.equal(await d.work(), 1)
  const at = m => { d.config.maxOpen = m; return blocked(d.ctx.db, d.config, team(d), new Date()) }
  assert.equal(at(20), null, '3 open and 4 allowed'); assert.match(at(3), /3 pull requests/)
  await sam.post(`/api/jobs/${b.id}/takeback`); assert.match(at(20), /3 pull requests/, 'a fix that was taken back earns nothing')
})

test('rule 11: three fixes in all without a card, whatever happened to them', async t => {
  const d = await start(t), sam = await d.sam({ card: false })
  for (const n of [1, 2, 4]) { const j = await d.fixed(sam, n); await sam.post(`/api/jobs/${j.id}/close`) }
  const j = await sam.post(`/api/issues/${(await sam.get('/api/issues')).find(i => i.number === 5).id}/fix`)
  assert.equal(await d.work(), 0); assert.match((await sam.get(`/api/jobs/${j.id}`)).why, /first 3 fixes need no card/)
  await card(d, sam, 'good'); assert.equal(await d.work(), 1)
})

test('rule 11: unpaid model cost is capped by $10 and what was charged', async t => {
  let usd = 4; const d = await start(t, { engine: (task, o) => own(task, o).then(r => ({ ...r, outcome: 'stuck', why: 'no', cost: { usd, calls: [] } })) }), sam = await d.sam()
  for (const n of [1, 2]) await d.fixed(sam, n)
  assert.equal((await sam.get('/api/me')).blocked, null, '$8 so far')
  await d.fixed(sam, 4); assert.match((await sam.get('/api/me')).blocked, /without a merged fix/)
  const now = new Date(), db = d.ctx.db, next = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 2))
  assert.equal(blocked(db, d.config, team(d), next), null, 'a new month starts again')
  const j = db.get('select id, team from jobs limit 1'); db.insert('charges', { id: 'c', team: j.team, job: j.id, cents: 500, state: 'waiting', created: now.toISOString(), due: now.toISOString() })
  assert.equal(blocked(db, d.config, team(d), now), null, 'one paid fix of $4 leaves $8 unpaid, under $15')
})

test('rule 11: a new team or a new installation is no new allowance', async t => {
  const d = await start(t), sam = await d.sam({ card: false }), db = d.ctx.db
  for (const n of [1, 2, 4]) { const j = await d.fixed(sam, n); await sam.post(`/api/jobs/${j.id}/close`) }
  // Taken off GitHub and connected again: another installation id, the same account.
  d.github.uninstall(d.github.installs[0]); await d.settle()
  assert.deepEqual(await sam.get('/api/projects'), []); assert.equal((await sam.get('/api/me')).installed, false)
  await sam.install(d.repos.tides); assert.match((await sam.get('/api/me')).blocked, /first 3 fixes/)
  // Another person who administers the same account, with a team of their own.
  d.github.uninstall(d.github.installs[0]); await d.settle()
  const maya = d.person('maya'); await maya.signIn(); const i = d.github.install(d.users.harbour, [d.repos.tides.id], { login: 'maya' })
  await maya.open(`/app?installation_id=${i.id}`); await maya.post('/api/money/limit', { cents: 5000 })
  assert.match((await maya.get('/api/me')).blocked, /first 3 fixes/)
  // The same person with a second team and another account.
  const u = db.get(`select * from users where login = 'sam'`); db.insert('teams', { id: 't2', name: 'x', creator: u.id, limit_cents: 5000, price_cents: 500, created: '2026' })
  assert.match(blocked(db, d.config, db.get(`select * from teams where id = 't2'`), new Date()), /first 3 fixes/)
  // Someone else entirely starts fresh.
  d.github.user('eve'); const eve = d.person('eve'); await eve.signIn(); await eve.post('/api/money/limit', { cents: 5000 }); assert.equal((await eve.get('/api/me')).blocked, null)
})

test('rule 12: closed, and then the very same change lands anyway', async t => {
  const d = await start(t), sam = await d.sam(), r = d.repos.tides, close = async n => { const j = await d.fixed(sam, n); await sam.post(`/api/jobs/${j.id}/close`); await d.settle(); return j }
  const same = n => ({ [`NOTE-${n}.md`]: `hello ${n}\n` })
  const a = await close(1); d.github.commit(r, 'main', same(1), 'my own work', 'maya'); await d.settle()
  assert.equal(d.row(a.id).state, 'merged'); assert.equal(d.charge(a.id).state, 'waiting'); assert.equal(d.row(a.id).merge_sha, d.github.sha(r, 'refs/heads/main'))
  assert.match((await sam.get(`/api/jobs/${a.id}`)).events.at(-1).text, /the same change is in main/)
  assert.equal((await sam.post(`/api/jobs/${a.id}/takeback`)).charge.state, 'dropped')
  // Nearly the same is not the same.
  const b = await close(2); d.github.commit(r, 'main', { 'NOTE-2.md': 'hello two\n' }, 'x', 'maya'); await d.settle()
  assert.equal(d.row(b.id).state, 'closed'); assert.equal(d.charge(b.id), undefined)
  // Landed first and closed after, and only other white space.
  const c = await d.fixed(sam, 4); d.github.commit(r, 'main', { 'NOTE-4.md': 'hello   4\n' }, 'x', 'maya'); await d.settle()
  assert.equal(d.row(c.id).state, 'open'); d.github.close(r, r.pulls.get(d.row(c.id).pr), 'maya'); await d.settle(); assert.equal(d.row(c.id).state, 'merged')
  // The webhook got lost: the hourly round finds it.
  const e = await close(5), hook = d.github.hook; d.github.hook = () => {}; d.github.commit(r, 'main', same(5), 'x', 'maya'); d.github.hook = hook
  await d.ctx.hooks.hour(); assert.equal(d.row(e.id).state, 'merged')
  // After 14 days it is theirs.
  const f = await close(7); d.days(15); d.github.commit(r, 'main', same(7), 'x', 'maya'); await d.settle(); await d.ctx.hooks.hour()
  assert.equal(d.row(f.id).state, 'closed'); assert.equal(d.charge(f.id), undefined)
})

test('the limit is a promise about each bill', async t => {
  // Many merges and ticks at random moments over half a year: no bill ever passes the limit.
  const { openDb } = await import('../src/db.js'), { merged } = await import('../src/money.js'), db = openDb(':memory:')
  let now = Date.UTC(2026, 0, 5), n = 0, seed = 7; const rnd = () => (seed = seed * 16807 % 2147483647) / 2147483647
  const ctx = { db, now: () => new Date(now), config: { stripe: {} }, stripe: null }
  db.insert('users', { id: 'u', github_id: 1, login: 'u', created: '' }); db.insert('teams', { id: 't', name: 't', creator: 'u', price_cents: 500, limit_cents: 3000, created: '' })
  db.insert('installs', { id: 1, team: 't', account: 'a', account_id: 1, created: '' }); db.insert('projects', { id: 'p', team: 't', install: 1, github_id: 1, repo: 'a/b', private: 0, default_branch: 'main', created: '' })
  for (let i = 0; i < 600; i++) {
    now += rnd() * 6e7
    const T = db.get('select * from teams'), id = String(++n)
    if (used(db, T, new Date(now)).left >= 500) {
      db.insert('issues', { id, project: 'p', number: n, title: 'x', body: '', author: 'u', trusted: 1, state: 'open', updated: '' }); db.insert('jobs', { id, team: 't', project: 'p', issue: id, state: 'open', pr: n, account: 1, cents: 500, created: ctx.now().toISOString() })
      merged(ctx, id, { sha: 'x', byHand: true })
    }
    if (rnd() < .2) await tick(ctx)
  }
  const bills = db.all('select month, cents from bills'); assert.ok(bills.length >= 5); assert.ok(bills.some(b => b.cents === 3000), 'and the limit is reached'); for (const b of bills) assert.ok(b.cents <= 3000, `${b.month} ${b.cents}`)
  db.close()
})
