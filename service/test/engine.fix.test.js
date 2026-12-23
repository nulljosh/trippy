// A whole fix in a real box, written by a pretend model. Needs docker, costs nothing.
import test from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fix } from '../src/engine/index.js'
import { dockerReady } from '../src/engine/box.js'
import { pretend } from './engine-model.js'

const opt = { skip: await dockerReady() ? false : 'docker is not running, so no box can be made here', timeout: 10 * 60e3 }
const CODE = 'exports.add = (a, b) => a - b\nexports.sum = l => l.reduce((a, b) => a - b, 0)\n', TEST = "const test = require('node:test'), assert = require('node:assert'), { add } = require('./sum')\ntest('zero', () => assert.equal(add(1, 0), 1))\n"
function project(more = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'trippy-fix-')), git = (...a) => execFileSync('git', ['-C', dir, '-c', 'user.name=t', '-c', 'user.email=t@t', ...a], { encoding: 'utf8' }).trim()
  git('init', '-q')
  for (const [f, s] of Object.entries({ 'package.json': '{"name":"x","scripts":{"test":"node --test"}}', 'sum.js': CODE, 'sum.test.js': TEST, ...more })) fs.writeFileSync(path.join(dir, f), s)
  git('add', '-A'); git('commit', '-qm', 'start')
  return { dir, base: git('rev-parse', 'HEAD'), git }
}
const newTest = ['edit', { path: 'sum.test.js', old: "test('zero'", new: "test('adds', () => assert.equal(add(1, 2), 3))\ntest('zero'" }]
const repair = ['edit', { path: 'sum.js', old: 'a - b\nexports.sum', new: 'a + b\nexports.sum' }], rest = ['edit', { path: 'sum.js', old: 'a - b, 0', new: 'a + b, 0' }]
async function go(t, script, more, opts) {
  const p = project(more), m = await pretend(script), steps = []
  t.after(() => { m.close(); fs.rmSync(p.dir, { recursive: true }) })
  const r = await fix({ repo: 'a/b', dir: p.dir, base: p.base, issue: { number: 7, title: 'add subtracts', body: 'add(1, 2) is -1', comments: [] } }, { apiKey: 'test', baseURL: m.url, maxUsd: 2, onStep: (s, x) => steps.push(`${s}: ${x}`), ...opts })
  assert.equal(execFileSync('docker', ['ps', '-aq', '--filter', `label=trippy.box=${process.pid}`], { encoding: 'utf8' }), '', 'a box was left behind')
  assert.equal(p.git('status', '--porcelain'), '', 'the checkout was touched')
  return { r, p, seen: m.seen, steps, asked: m.seen.map(q => { const c = q.messages.at(-1).content; return typeof c === 'string' ? c : c.map(x => x.content).join('\n') }) }
}

test('a fix, a held review, a correction, and a yes', opt, async t => {
  const { r, p, seen, asked, steps } = await go(t, [
    { tools: [newTest, ['run', { command: 'node --test sum.test.js' }]] },
    { tools: [repair] },
    { text: 'add subtracted. It adds now.\nRESULT: fixed' },
    { tools: [['read', { path: 'sum.js' }], ['edit', { path: 'sum.js', old: 'a', new: 'b' }]] },   // the reader has no edit tool
    { text: 'VERDICT: hold, fixable - sum in sum.js has the same mistake' },
    { tools: [rest] },
    { text: 'add and sum subtracted. They add now.\nRESULT: fixed' },
    { text: 'VERDICT: merge' },
  ])
  assert.equal(r.outcome, 'ready', r.why); assert.equal(r.summary, 'add and sum subtracted. They add now.')
  assert.deepEqual(r.files, ['sum.js', 'sum.test.js']); assert.deepEqual(r.review, { verdict: 'merge', why: '' })
  assert.equal(r.tests.command, 'npm test'); assert.equal(r.tests.before.ok, true)
  assert.deepEqual(r.tests.after.map(x => [x.ok, x.passed]), [[true, 2], [true, 2]]); assert.equal(r.tests.proof, true)
  assert.equal(r.cost.calls.length, 8); assert.ok(Math.abs(r.cost.usd - 8 * 0.0026) < 1e-6); assert.deepEqual(r.cost.calls.map(c => c.step), ['write', 'write', 'write', 'review', 'review', 'write', 'write', 'review'])
  assert.match(asked[1], /not ok 1 - adds/)                       // the test was seen to fail first
  assert.match(asked[4], /There is no tool called edit/); assert.deepEqual(seen[3].tools.map(x => x.name), ['read', 'search', 'list'])
  assert.doesNotMatch(JSON.stringify(seen[3]), /It adds now/)     // the reader never hears what the writer says about it
  assert.match(asked[5], /sum in sum\.js has the same mistake/)
  assert.ok(steps.some(s => s.startsWith('review:')))
  // The diff is what git needs and nothing else.
  fs.writeFileSync(path.join(p.dir, '../d.patch'), r.diff); p.git('apply', '--check', path.join(p.dir, '../d.patch'))
})

test('breaking a test comes back with the output, and the old failure does not count', opt, async t => {
  const { r, asked } = await go(t, [
    { tools: [newTest, ['edit', { path: 'sum.js', old: 'a - b\nexports.sum', new: '3\nexports.sum' }]] }, { text: 'RESULT: fixed' },
    { tools: [['edit', { path: 'sum.js', old: '=> 3', new: '=> a + b' }]] }, { text: 'Fixed.\nRESULT: fixed' }, { text: 'VERDICT: merge' },
  ], { 'old.test.js': "require('node:test')('old trouble', () => { throw new Error('always') })\n" })
  assert.equal(r.outcome, 'ready', r.why); assert.equal(r.tests.before.failed, 1); assert.deepEqual(r.tests.after.map(x => x.failed), [1, 1]); assert.equal(r.tests.proof, true)
  assert.match(asked[0], /old trouble/); assert.match(asked[2], /<failing>\nzero\n<\/failing>/)
})

test('a skipped test means hold, whatever the last reader says; so does a fix with no proof stay unproven', opt, async t => {
  const { r, asked } = await go(t, [
    { tools: [repair, ['edit', { path: 'sum.test.js', old: "test('zero'", new: "test.skip('zero'" }]] }, { text: 'RESULT: fixed' }, { text: 'No.\nRESULT: fixed' }, { text: 'No.\nRESULT: fixed' }, { text: 'VERDICT: merge' },
  ])
  assert.equal(r.outcome, 'ready'); assert.equal(r.review.verdict, 'hold'); assert.match(r.review.why, /skips tests/); assert.equal(r.tests.proof, false)
  assert.match(asked[2], /do not show the problem|has no test/); assert.match(asked[3], /may not be removed, skipped or loosened/)
})

test('a refused path never gets out, not even through the shell', opt, async t => {
  const { r, asked } = await go(t, [
    { tools: [['write', { path: '.github/workflows/x.yml', content: 'a' }], ['run', { command: 'mkdir -p .github/workflows && echo a > .github/workflows/x.yml' }]] }, { text: 'RESULT: fixed' }, { text: 'I need it.\nRESULT: fixed' },
  ])
  assert.equal(r.outcome, 'stuck'); assert.match(r.why, /CI workflow/); assert.equal(r.diff, '')
  assert.match(asked[1], /Leave it alone/); assert.match(asked[2], /Undo that part/)
})

test('done, stuck, a limit and a stop', opt, async t => {
  let x = await go(t, [{ text: 'RESULT: done - sum.js line 1' }, { text: 'VERDICT: merge' }]); assert.deepEqual([x.r.outcome, x.r.why, x.r.files], ['done', 'sum.js line 1', []])
  x = await go(t, [{ text: 'RESULT: stuck - needs an account' }]); assert.deepEqual([x.r.outcome, x.r.why], ['stuck', 'needs an account'])
  x = await go(t, () => ({ tools: [['list', {}]], usage: { output_tokens: 3000 } }), {}, { maxUsd: 0.4 }); assert.equal(x.r.outcome, 'failed'); assert.match(x.r.why, /limit of \$0\.4/); assert.ok(x.r.cost.usd > 0 && x.r.cost.usd <= 0.4)
  x = await go(t, [{ tools: [['run', { command: 'sleep 300' }]] }], {}, { maxMinutes: 0.25 }); assert.equal(x.r.outcome, 'failed'); assert.match(x.r.why, /minutes/); assert.ok(x.r.seconds < 60)
  const stop = new AbortController()
  x = await go(t, [{ tools: [['run', { command: 'sleep 300' }]] }], {}, { signal: stop.signal, onStep: (s, w) => { if (/sleep/.test(w)) setTimeout(() => stop.abort(), 200) } }); assert.deepEqual([x.r.outcome, x.r.why], ['failed', 'It was stopped.'])
})
