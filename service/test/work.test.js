// The queue, workers that die, and merging without a person.
import test from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, mkdirSync, readdirSync } from 'node:fs'
import { join } from 'node:path'
import { spawn } from 'node:child_process'
import { generateKeyPairSync } from 'node:crypto'
import { quick, world } from './help.js'
import { createWorker, take } from '../src/worker.js'

const own = quick({ files: { 'NOTE-%n.md': 'hello %n\n' } })
const start = async (t, o) => { const d = await world({ engine: own, ...o }); t.after(() => d.close()); return d }
/** A team that has merged five by hand already, with auto-merge on. */
async function auto(t, { ci = async () => 'success', ...o } = {}) {
  const d = await start(t, o), sam = await d.sam({ limit: 100_000 })
  d.repos.tides.ci = ci; d.config.quietMs = 0; d.config.freeOpen = 9
  const p = (await sam.get('/api/projects'))[0]
  assert.match((await sam.post(`/api/projects/${p.id}`, { autoMerge: true })).error, /Merge 5 fixes yourself first/)
  const was = d.ctx.db.get('select * from jobs limit 1') ?? {}, team = (await sam.get('/api/me')).team.id
  for (let i = 0; i < 5; i++) { d.ctx.db.insert('issues', { id: 'old' + i, project: p.id, number: 900 + i, title: 'old', body: '', author: 'maya', trusted: 1, state: 'closed', updated: '' }); d.ctx.db.insert('jobs', { ...was, id: 'old' + i, team, project: p.id, issue: 'old' + i, state: 'merged', by_hand: 1, pr: 900 + i, merge_sha: 'e'.repeat(39) + i, merged: '2020-01-01', account: 1, cents: 500, created: '2020-01-01' }) }
  assert.equal((await sam.get('/api/me')).canAutoMerge, true)
  assert.equal((await sam.post(`/api/projects/${p.id}`, { autoMerge: true })).autoMerge, true)
  return { d, sam, p, r: d.repos.tides, async go(n) { const j = await d.fixed(sam, n); await d.ctx.hooks.minute(); await d.settle(); await d.settle(); return j }, said: j => d.ctx.db.all(`select text from events where job = ? and kind = 'auto'`, j.id).map(e => e.text).join(' ') }
}

test('one job at a time in a project, and a worker that dies loses nothing and doubles nothing', async t => {
  let calls = 0
  const d = await start(t, { engine: (...a) => { calls++; return own(...a) } }), sam = await d.sam(), db = d.ctx.db
  await sam.post('/api/fix-all')
  const j = take(d.ctx, 'dead'); assert.equal(take(d.ctx, 'other'), undefined, 'one per project')
  const left = join(d.config.dataDir, 'work', `${j.id}-left`); mkdirSync(left, { recursive: true })
  d.w.sweep(); assert.equal(existsSync(left), true, 'its lease still runs')
  d.days(1); d.w.sweep(); assert.equal(existsSync(left), false)
  await d.w.once(); assert.equal(d.row(j.id).state, 'open'); assert.equal(d.row(j.id).tries, 2)

  // Died after writing the fix and opening the pull request, before saying so: the next one finds it and pays for no second fix.
  const n = calls, b = take(d.ctx, 'x'); db.run(`update jobs set state = 'queued', worker = null where id = ?`, b.id)
  const open = d.ctx.github.openPull; d.ctx.github.openPull = async (...a) => { await open(...a); db.run(`update jobs set worker = 'dead', lease = '2020' where id = ?`, b.id); throw new Error('gone') }
  await d.w.once(); d.ctx.github.openPull = open
  assert.equal(d.row(b.id).state, 'working'); const pulls = d.repos.tides.pulls.size
  await d.w.once(); assert.equal(d.row(b.id).state, 'open'); assert.equal(d.repos.tides.pulls.size, pulls); assert.equal(calls, n + 1)

  // Three deaths and it is given up.
  const c = db.get(`select id from jobs where state = 'queued'`); db.run(`update jobs set state = 'working', worker = 'dead', lease = '2020', tries = 3 where id = ?`, c.id)
  await d.w.once(); assert.equal(d.row(c.id).state, 'failed'); assert.match(d.row(c.id).why, /interrupted three times/)
})

test('a worker that lost its job to another writes nothing more, and one that is told to stop hands it back', async t => {
  let held, begun
  const slow = () => { const p = new Promise(r => { begun = r }); return [p, (task, o) => { begun(); return new Promise((ok, no) => { held = () => ok(own(task, o)); o.signal.addEventListener('abort', () => no(new Error('stopped'))) }) }] }
  const [p, engine] = slow(), d = await start(t, { engine: (...a) => engine(...a) }), sam = await d.sam()
  const i = (await sam.get('/api/issues')).find(i => i.number === 1), j = await sam.post(`/api/issues/${i.id}/fix`), work = d.w.once()
  await p; d.ctx.db.run(`update jobs set worker = 'other' where id = ?`, j.id); held(); await work
  assert.equal(d.row(j.id).state, 'working'); assert.equal(d.row(j.id).worker, 'other'); assert.equal(d.repos.tides.pulls.size, 0)
  d.ctx.db.run(`update jobs set state = 'queued', worker = null, tries = 0 where id = ?`, j.id)
  const [q, e2] = slow(), w = createWorker(d.ctx, { engine: e2, poll: 5 }).start()
  await q; await w.stop()
  assert.equal(d.row(j.id).state, 'queued'); assert.equal(d.row(j.id).tries, 0); assert.deepEqual(readdirSync(join(d.config.dataDir, 'work')), [])
})

test('what the Merge button does when things moved', async t => {
  const d = await start(t), sam = await d.sam(), r = d.repos.tides, j = await d.fixed(sam, 1), p = r.pulls.get(d.row(j.id).pr)
  // The customer adds to the pull request. Merged with their edits still counts, but never unseen.
  d.github.hook = (h => (...a) => a[0] === 'pull_request' ? null : h.apply(d.github, a))(d.github.hook)
  d.github.commit(r, p.branch, { 'more.md': 'x' }, 'more', 'maya')
  delete d.github.hook
  assert.match((await sam.post(`/api/jobs/${j.id}/merge`)).error, /changed the pull request/)
  assert.equal((await sam.post(`/api/jobs/${j.id}/merge`)).state, 'merged'); await d.settle(); assert.equal(d.charge(j.id).state, 'waiting')
  // A conflict is said, not hidden.
  const k = await d.fixed(sam, 2); d.github.commit(r, 'main', { 'NOTE-2.md': 'other\n' }, 'x', 'maya'); await d.settle()
  assert.match((await sam.post(`/api/jobs/${k.id}/merge`)).error, /conflicts/); assert.equal(d.row(k.id).state, 'open')
  // Closed on GitHub and opened again, then merged there: one charge.
  const m = await d.fixed(sam, 4), q = r.pulls.get(d.row(m.id).pr)
  d.github.close(r, q, 'maya'); await d.settle(); assert.equal(d.row(m.id).state, 'closed')
  d.github.reopen(r, q, 'maya'); await d.settle(); assert.equal(d.row(m.id).state, 'open')
  d.github.merge(r, q, 'maya'); await d.settle(); assert.equal(d.charge(m.id).state, 'waiting')
  // A merge whose webhook never came is found by the hourly round.
  const n = await d.fixed(sam, 5), s = r.pulls.get(d.row(n.id).pr), hook = d.github.hook; d.github.hook = () => {}; d.github.merge(r, s, 'maya'); d.github.hook = hook
  await d.ctx.hooks.hour(); assert.equal(d.row(n.id).state, 'merged'); assert.equal(d.row(n.id).by_hand, 1)
})

test('auto-merge: green, up to date and tested twice goes in by itself, for one charge', async t => {
  const { d, r, go, sam } = await auto(t), j = await go(1)
  assert.equal(d.row(j.id).state, 'merged'); assert.equal(d.row(j.id).by_hand, 0); assert.equal(d.charge(j.id).state, 'waiting')
  assert.equal(r.pulls.get(d.row(j.id).pr).merged !== undefined, true); assert.equal((await sam.get('/api/me')).mergedByHand, 5)
})

test('auto-merge waits when the tests, the reader, the branch or the checks say no', async t => {
  let more = {}
  const { d, r, go, said } = await auto(t, { engine: (...a) => own(...a).then(x => ({ ...x, ...more })) })
  const once = { command: 'npm test', before: { ok: true, passed: 1, failed: 0 }, after: [{ ok: true, passed: 2, failed: 0 }], proof: true }
  for (const [n, change, why] of [[1, { tests: once }, /did not pass twice/], [2, { tests: { ...once, after: [once.after[0], { ok: false, passed: 1, failed: 1 }] } }, /did not pass twice/], [4, { tests: null }, /did not pass twice/], [5, { review: { verdict: 'hold', why: 'Hm.' } }, /second reading/]]) {
    more = change; const j = await go(n); assert.equal(d.row(j.id).state, 'open'); assert.match(said(j), why)
  }
  more = {}
  r.ci = async (sha, branch) => branch === 'main' ? 'success' : 'failure'
  const j = await go(7); assert.equal(d.row(j.id).state, 'open'); assert.match(said(j), /check failed \(test\)/)
  // Someone pushed to the branch: from then on it is a person's.
  r.ci = async () => 'success'
  d.github.commit(r, r.pulls.get(d.row(j.id).pr).branch, { 'evil.js': 'x' }, "Merge branch 'main'", 'eve'); await d.settle(); await d.ctx.hooks.minute()
  assert.equal(d.row(j.id).state, 'open'); assert.match(said(j), /Someone else added/)
})

test('auto-merge brings a branch up to date first, and tests that very commit twice', async t => {
  const { d, r, sam } = await auto(t), db = d.ctx.db
  db.run('update projects set auto_merge = 0'); const j = await d.fixed(sam, 1); d.github.commit(r, 'main', { 'other.md': 'x' }, 'meanwhile', 'maya'); await d.settle(); db.run('update projects set auto_merge = 1')
  for (let i = 0; i < 4; i++) { await d.ctx.hooks.minute(); await d.settle() }
  const row = d.row(j.id); assert.equal(row.state, 'merged', JSON.stringify(db.all('select text from events where job = ?', j.id))); assert.notEqual(row.ours, row.pushed); assert.equal(row.updates, 1)
  assert.deepEqual(r.runs.find(x => x.sha === row.ours).attempts, ['success', 'success'])
  // Without checks on GitHub nobody can test the new commit, so it waits.
  r.ci = null; r.checks.clear(); db.run('update projects set auto_merge = 0'); const k = await d.fixed(sam, 2); d.github.commit(r, 'main', { 'again.md': 'x' }, 'x', 'maya'); await d.settle(); db.run('update projects set auto_merge = 1')
  for (let i = 0; i < 3; i++) { await d.ctx.hooks.minute(); await d.settle() }
  assert.equal(d.row(k.id).state, 'open')
})

test('a red main after an auto-merge gets one pull request that takes it out, and merging that drops the charge', async t => {
  let red = false
  const { d, r, go } = await auto(t, { ci: async (sha, branch) => branch === 'main' && red ? 'failure' : 'success' })
  red = true; const j = await go(1); await d.ctx.hooks.minute(); await d.settle(); await d.ctx.hooks.minute(); await d.settle()
  assert.equal(d.row(j.id).state, 'merged')
  const undo = [...r.pulls.values()].filter(p => p.branch.startsWith('trippy/revert-')); assert.equal(undo.length, 1); assert.equal(d.row(j.id).revert_pr, undo[0].number)
  assert.match(undo[0].title, /^Revert/); assert.equal(undo[0].state, 'open', 'a person decides')
  // Nothing else merges by itself onto a red branch.
  const k = await go(2); assert.equal(d.row(k.id).state, 'open')
  d.github.merge(r, undo[0], 'maya'); await d.settle()
  assert.equal(d.row(j.id).state, 'reverted'); assert.equal(d.charge(j.id).state, 'dropped'); assert.equal(d.github.git(r, ['ls-tree', '--name-only', 'main']).includes('NOTE-1.md'), false)
})

test('taken off GitHub: waiting jobs stop, and nothing more is done there', async t => {
  const d = await start(t), sam = await d.sam(); await sam.post('/api/fix-all')
  d.github.uninstall(d.github.installs[0]); await d.settle()
  assert.equal(d.ctx.db.get(`select count(*) n from jobs where state = 'queued'`).n, 0); assert.equal(await d.work(), 0); assert.deepEqual(await sam.get('/api/issues'), [])
})

test('all eight sample fixes are true ones and fit together', async t => {
  const d = await world(); t.after(() => d.close()); d.config.freeOpen = 9
  const sam = await d.sam()
  for (let n = 1; n <= 8; n++) { const j = await d.fixed(sam, n, [3, 6, 8].includes(n)); assert.equal(j.state, 'open', j.why); assert.equal(j.tests.proof, true, `issue ${n}`); assert.equal(j.tests.after.every(a => a.ok), true, `issue ${n}`) }
  for (const j of await sam.get('/api/jobs')) assert.equal((await sam.post(`/api/jobs/${j.id}/merge`)).state, 'merged')
  await d.settle(); assert.equal(await d.repos.tides.ci(d.github.sha(d.repos.tides, 'refs/heads/main')), 'success')
  assert.equal((await sam.get('/api/me')).used.waiting, 4000); assert.equal((await sam.get('/api/issues')).length, 0)
})

test('the server and a worker start as programs of their own, and stop when told', async t => {
  const d = await start(t), root = new URL('..', import.meta.url), key = generateKeyPairSync('rsa', { modulusLength: 2048, privateKeyEncoding: { type: 'pkcs1', format: 'pem' }, publicKeyEncoding: { type: 'spki', format: 'pem' } }).privateKey
  const env = { PATH: process.env.PATH, PORT: '0', DATA_DIR: join(d.dir, 'alone'), SESSION_SECRET: 'x'.repeat(40), GITHUB_APP_ID: '1', GITHUB_APP_SLUG: 'a', GITHUB_CLIENT_ID: 'a', GITHUB_CLIENT_SECRET: 'a', GITHUB_WEBHOOK_SECRET: 'a', GITHUB_PRIVATE_KEY: key.replaceAll('\n', '\\n') }
  for (const [file, says] of [['src/server.js', /Trippy is at/], ['src/worker.js', /is waiting for jobs/]]) {
    const p = spawn(process.execPath, [file], { cwd: root, env }); let out = ''
    await new Promise((ok, no) => { for (const s of [p.stdout, p.stderr]) s.on('data', x => { out += x; if (says.test(out)) ok() }); p.on('exit', () => no(new Error(out))) })
    p.removeAllListeners('exit'); const end = new Promise(r => p.on('exit', r)); p.kill('SIGTERM'); assert.equal(await end, 0, file)
  }
})
