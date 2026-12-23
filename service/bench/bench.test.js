// Run by hand, it needs docker: node --test bench/bench.test.js
// A made-up project with its own git history, made-up engines, and the whole way from an open issue to an opened seal.
import { test, before, after } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'bench-test-'))
process.env.BENCH_DATA = path.join(root, 'data')
process.env.BENCH_WORK = path.join(root, 'work')
delete process.env.BENCH_CLONES
const lib = await import('./lib.js')
const { check } = await import('./check.js')
const { main } = await import('./run.js')
const { score, interval } = await import('./score.js')
const { seal, sealedFile } = await import('./seal.js')
const { open } = await import('./open.js')

const src = path.join(root, 'project')
const g = (...a) => execFileSync('git', ['-c', 'user.name=t', '-c', 'user.email=t@localhost', '-C', src, ...a], { env: { ...process.env, GIT_CONFIG_GLOBAL: '/dev/null' } }).toString().trim()
const put = (f, text) => { fs.mkdirSync(path.dirname(path.join(src, f)), { recursive: true }); fs.writeFileSync(path.join(src, f), text) }
const commit = text => { g('add', '-A'); g('commit', '-q', '-m', text); return g('rev-parse', 'HEAD') }
const commands = { image: 'node:22-bookworm', setup: 'true', test: "node --test --test-reporter=junit --test-reporter-destination=/out/r.xml 'test/*.test.js'" }
const T = (name, body) => `import { test } from 'node:test'\nimport assert from 'node:assert'\nimport { add, sub } from '../index.js'\n${name.map((n, i) => `test('${n}', () => { ${body[i]} })\n`).join('')}`
const ledger = path.join(root, 'sealed.json')
let start, fixed

const engine = (name, code) => { const f = path.join(root, name); fs.writeFileSync(f, `import fs from 'node:fs'\nimport { execFileSync } from 'node:child_process'\nexport async function fix(task) {\n${code}\nconst diff = execFileSync('git', ['-C', task.dir, 'diff', '--binary', task.base]).toString()\nreturn { outcome: 'ready', summary: 'x', diff, files: ['index.js'], review: { verdict: 'merge' }, cost: { usd: 0.5, calls: [{ model: 'made-up' }] }, seconds: 2 }\n}`); return f }

before(() => {
  fs.mkdirSync(src)
  g('init', '-q', '-b', 'main')
  put('package.json', '{ "name": "sums", "type": "module" }\n')
  put('index.js', 'export const add = (a, b) => a - b\nexport const sub = (a, b) => a - b\n')
  put('test/sub.test.js', T(['sub'], ['assert.equal(sub(3, 1), 2)']))
  start = commit('Start')
})
after(() => {
  for (const id of ['sums-1']) try { execFileSync('docker', ['image', 'rm', '-f', lib.image({ id })], { stdio: 'ignore' }) } catch {}
  fs.rmSync(root, { recursive: true, force: true })
})

let good, bad
test('a fix is sealed, and only its hash and time are published', async () => {
  const issue = { number: 7, title: 'add subtracts', body: 'add(1, 2) gives -1', comments: [] }
  const right = engine('right.mjs', `if (fs.readdirSync(task.dir + '/test').length !== 1 || task.issue.number !== 7) throw new Error('sees too much')\nfs.writeFileSync(task.dir + '/index.js', 'export const add = (a, b) => a + b\\nexport const sub = (a, b) => a - b\\n')`)
  const wrong = engine('wrong.mjs', `fs.writeFileSync(task.dir + '/index.js', 'export const add = (a, b) => a * b\\nexport const sub = (a, b) => a - b\\n')`)
  good = await seal({ repo: 'made/up', url: src, commit: start, issue, engine: right, ledger })
  bad = await seal({ repo: 'made/up', url: src, commit: start, issue, engine: wrong, ledger })
  assert.ok(good.sealed && bad.sealed)
  assert.deepEqual(lib.readJson(ledger).sealed.map(s => Object.keys(s)), [['sha256', 'time'], ['sha256', 'time']])
  assert.equal(lib.hash(fs.readFileSync(sealedFile(good.sha256))), good.sha256)
})

test('the maintainers\' tests decide, and a seal opens once', async () => {
  await assert.rejects(open({ sha256: good.sha256, fix: start, commands, url: src, ledger, times: 1 }), /not later/)
  await new Promise(r => setTimeout(r, 1500))
  put('index.js', 'export const add = (a, b) => {\n  return b + a\n}\nexport const sub = (a, b) => a - b\n')
  put('test/add.test.js', T(['add', 'add nothing'], ['assert.equal(add(1, 2), 3)', 'assert.equal(add(5, 0), 5)']))
  fixed = commit('Fix add')
  const a = await open({ sha256: good.sha256, fix: fixed, commands, url: src, ledger, times: 1 })
  assert.equal(a.result, 'passed')
  assert.match(a.on, /before the fix/)
  const b = await open({ sha256: bad.sha256, fix: fixed, commands, url: src, ledger, times: 1 })
  assert.equal(b.result, 'missed')
  await assert.rejects(open({ sha256: good.sha256, fix: fixed, commands, url: src, ledger }), /already opened/)
})

test('a changed answer does not open', async () => {
  const list = lib.readJson(ledger); delete list.sealed[0].result; lib.writeJson(ledger, list)
  fs.chmodSync(sealedFile(good.sha256), 0o600)
  fs.appendFileSync(sealedFile(good.sha256), ' ')
  await assert.rejects(open({ sha256: good.sha256, fix: fixed, commands, url: src, ledger }), /does not match/)
})

test('a run scores, stops at its money limit, goes on where it stopped, and is not published by mistake', async () => {
  const t = { id: 'sums-1', repo: 'made/up', parent: start, fix: fixed, date: '2026-12-01T00:00:00Z', language: 'JavaScript/TypeScript', title: 'add subtracts', issue: 'add(1, 2) gives -1', split: 'tune', commands }
  const no = { ...t, id: 'sums-2', cannot: 'needs a private name' }
  const tasks = path.join(root, 'tasks.json')
  lib.writeJson(tasks, { tasks: [t, no] })
  const c = await check(t, { times: 1, url: src })
  assert.ok(c.ok, c.why)
  assert.deepEqual([c.must.length, c.keep.length], [1, 2])
  const file = path.join(root, 'engine', 'crash.mjs'); fs.mkdirSync(path.dirname(file)); fs.writeFileSync(file, `import fs from 'node:fs'\nexport async function fix() { if (fs.existsSync('${root}/up')) return { outcome: 'stuck', why: 'no idea', diff: '', cost: { usd: 0.25, calls: [{ model: 'made-up' }] }, seconds: 3 }; throw Object.assign(new Error('down'), { cost: { usd: 0.25 } }) }`)
  const go = more => main({ _: [], run: 'r', split: 'tune', tasks, engine: file, 'usd-each': 1, 'max-usd': 1, jobs: 2, ...more })
  const lines = () => fs.readFileSync(path.join(lib.DATA, 'runs/r.jsonl'), 'utf8').trim().split('\n').map(l => JSON.parse(l)).filter(l => l.id)
  await go()
  assert.deepEqual(lines().map(l => l.result).sort(), ['cannot', 'error'])
  fs.writeFileSync(path.join(root, 'up'), '')
  assert.equal((await go()).skipped, 1)
  await go({ 'max-usd': 5 })
  assert.equal(lines().at(-1).result, 'missed')
  const before = lines().length
  await go({ 'max-usd': 5 })
  assert.equal(lines().length, before)
  await assert.rejects(go({ 'usd-each': 2 }), /other settings/)
  await assert.rejects(go({ split: 'test', run: 'other' }), /for-score/)
  const s = score(lines(), [t, no])
  assert.deepEqual(s.totals, { tried: 1, passed: 0, missed: 1, cannot: 1 })
  assert.equal(s.cost.perTry, 0.5)
  assert.equal(fs.readdirSync(lib.WORK).length, 0)
})

test('the interval is the known one', () => assert.deepEqual(interval(10, 20), [0.299, 0.701]))
