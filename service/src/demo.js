// npm run demo: all of Trippy on this machine, with a pretend GitHub, a pretend Stripe and a sample project. No account, no key, no money.
import { generateKeyPairSync } from 'node:crypto'
import { execFile } from 'node:child_process'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { promisify } from 'node:util'
import { FakeGitHub } from '../fake/github.js'
import { FakeStripe } from '../fake/stripe.js'
import { random, readConfig } from './config.js'
import { createContext, createService, listen } from './server.js'
import { createWorker } from './worker.js'

const run = promisify(execFile)
/** The sample project's tests, for real. Its code is written further down in this file, so it may run here without a box. */
async function tests(dir) {
  const t = Date.now()
  const { stdout } = await run(process.execPath, ['--test', '--test-reporter=tap'], { cwd: dir, env: { PATH: process.env.PATH }, timeout: 60_000 }).catch(e => ({ stdout: e.stdout ?? '' }))
  const n = k => Number(stdout.match(new RegExp(`^# ${k} (\\d+)`, 'm'))?.[1] ?? 0)
  return { ok: n('fail') === 0 && n('pass') > 0, passed: n('pass'), failed: n('fail'), seconds: (Date.now() - t) / 1000 }
}

// ---- the sample project: a small library for tide tables, with eight real mistakes in it ----
const FILES = {
  'package.json': JSON.stringify({ name: 'tide-table', version: '1.4.0', type: 'module', license: 'MIT', exports: './src/index.js', scripts: { test: 'node --test' } }, null, 2) + '\n',
  'README.md': '# tide-table\n\nReads tide data from harbour offices and answers the question everyone has: when is high water?\n\n```js\nimport { parseTable, nextHigh } from \'tide-table\'\n```\n\nHeights are in metres above chart datum, times are minutes after midnight.\n',
  'src/index.js': ['time', 'units', 'table', 'stations', 'tides'].map(f => `export * from './${f}.js'\n`).join(''),
  'src/time.js': `/** Minutes after midnight as a clock time. */
export function clock(minutes) {
  const hours = Math.floor(minutes / 60)
  return hours + ':' + (minutes % 60)
}

/** A clock time as minutes after midnight. */
export function minutes(time) {
  const [h, m] = time.split(':').map(Number)
  return h * 60 + m
}
`,
  'src/units.js': `const FEET = 3.28084

/** A height in feet, for showing. */
export function toFeet(metres) {
  return metres * FEET + ' ft'
}

/** Reads a height such as "4.2" or "4.2 m". */
export function parseHeight(text) {
  const found = text.match(/\\d+(\\.\\d+)?/)
  return found ? Number(found[0]) : null
}
`,
  'src/table.js': `import { minutes } from './time.js'
import { parseHeight } from './units.js'

/** Reads lines of "time,height,station" as the harbour offices send them. */
export function parseTable(text) {
  return text.trim().split('\\n').map(line => {
    const [time, height, station] = line.split(',')
    return { at: minutes(time), height: parseHeight(height), station }
  })
}
`,
  'src/stations.js': `/** Every station whose name contains the words. */
export function findStations(stations, words) {
  return stations.filter(s => s.name.includes(words))
}
`,
  'src/tides.js': `/** The next high water after a time, from a list of { at, height }. */
export function nextHigh(highs, now) {
  return highs.find(h => h.at > now)
}

/** The heights of a day, lowest first. */
export function sorted(heights) {
  return [...heights].sort()
}

/** The mean height of a day. */
export function mean(heights) {
  return heights.reduce((a, b) => a + b, 0) / heights.length
}
`,
  'test/basics.test.js': `import test from 'node:test'
import assert from 'node:assert/strict'
import { clock, minutes, parseTable, findStations, nextHigh, sorted, mean, toFeet, parseHeight } from '../src/index.js'

test('clock times go both ways', () => { assert.equal(clock(754), '12:34'); assert.equal(minutes('12:34'), 754) })
test('a table is read line by line', () => assert.deepEqual(parseTable('06:10,4.2,Dover\\n12:25,0.8,Dover'), [{ at: 370, height: 4.2, station: 'Dover' }, { at: 745, height: 0.8, station: 'Dover' }]))
test('stations are found by part of the name', () => assert.equal(findStations([{ name: 'Port Isaac' }, { name: 'Dover' }], 'Isaac').length, 1))
test('the next high water is the first one after now', () => assert.equal(nextHigh([{ at: 100 }, { at: 800 }], 200).at, 800))
test('heights sort and average', () => { assert.deepEqual(sorted([3, 1, 2]), [1, 2, 3]); assert.equal(mean([1, 3]), 2) })
test('heights have units', () => { assert.match(toFeet(1), /ft$/); assert.equal(parseHeight('4.2 m'), 4.2) })
`,
}
const spec = (name, uses, body) => `import test from 'node:test'\nimport assert from 'node:assert/strict'\nimport { ${uses} } from '../src/index.js'\n\ntest('${name}', () => {\n${body.map(l => '  ' + l).join('\n')}\n})\n`
// Each issue with the change that fixes it. The changes are in different places, so they fit together in any order.
const ISSUES = [
  { by: 'maya', assoc: 'OWNER', title: 'Times before ten past the hour lose a zero', body: '`clock(425)` gives `7:5`. The board at the harbour reads that as five to eight. It should be `07:05`.',
    file: 'src/time.js', from: `  return hours + ':' + (minutes % 60)`, to: `  return String(hours).padStart(2, '0') + ':' + String(minutes % 60).padStart(2, '0')`,
    test: spec('clock times have two digits on each side', 'clock', [`assert.equal(clock(425), '07:05')`, `assert.equal(clock(0), '00:00')`]), summary: 'Hours and minutes were put together without a leading zero, so 07:05 came out as 7:5. Both sides now always have two digits.' },
  { by: 'tomasz', assoc: 'MEMBER', title: 'Heights in feet show ten decimals', body: 'We print `toFeet(1.2)` on the paper tables and it says `3.937008 ft`. Two decimals are enough for anyone at sea.',
    file: 'src/units.js', from: `  return metres * FEET + ' ft'`, to: `  return (metres * FEET).toFixed(2) + ' ft'`,
    test: spec('feet are shown with two decimals', 'toFeet', [`assert.equal(toFeet(1.2), '3.94 ft')`, `assert.equal(toFeet(0), '0.00 ft')`]), summary: 'The height in feet was shown with every decimal of the calculation. It is now rounded to two.' },
  { by: 'gullwatch', assoc: 'NONE', title: 'Station names from Windows files do not match', body: 'I load the CSV that our harbour office sends and then `station === "Dover"` is false. If I print it with JSON.stringify I see `"Dover\\r"`. Other lines from the same file made on my Mac are fine.',
    file: 'src/table.js', from: `text.trim().split('\\n')`, to: `text.trim().split(/\\r?\\n/)`,
    test: spec('lines may end the Windows way', 'parseTable', [`const rows = parseTable('06:10,4.2,Dover\\r\\n12:25,0.8,Dover\\r\\n')`, `assert.deepEqual(rows.map(r => r.station), ['Dover', 'Dover'])`]), summary: 'Lines were split on a line feed only, so files made on Windows left a carriage return on the last column, which is the station. Both line endings are read now.', comments: [{ by: 'tomasz', assoc: 'MEMBER', body: 'I can repeat this with the file from Dover.' }] },
  { by: 'ines', assoc: 'COLLABORATOR', title: 'No next high water late in the evening', body: 'After the last high water of the day `nextHigh` gives `undefined` and the app shows an empty card until midnight. It should give the first one of the next day, with `at` counted on from today (so more than 1440).',
    file: 'src/tides.js', from: `  return highs.find(h => h.at > now)\n`, to: `  const later = highs.find(h => h.at > now)\n  // The tide keeps nearly the same times from one day to the next, so the first of today stands in for tomorrow.\n  return later ?? (highs[0] && { ...highs[0], at: highs[0].at + 1440 })\n`,
    test: spec('after the last high water comes the first of tomorrow', 'nextHigh', [`assert.equal(nextHigh([{ at: 100 }, { at: 800 }], 900).at, 1540)`, `assert.equal(nextHigh([], 900), undefined)`]), summary: 'When every high water of today was past, nothing was returned. It now gives the first one again, counted on by a day. This uses today\'s time for tomorrow, which is up to an hour early.' },
  { by: 'maya', assoc: 'OWNER', title: 'Heights are sorted like words', body: '`sorted([10.1, 2.3])` gives `[10.1, 2.3]`. Only shows in Bristol, where the water goes over ten metres.',
    file: 'src/tides.js', from: `  return [...heights].sort()`, to: `  return [...heights].sort((a, b) => a - b)`,
    test: spec('ten metres is more than two', 'sorted', [`assert.deepEqual(sorted([10.1, 2.3, 9]), [2.3, 9, 10.1])`]), summary: 'JavaScript sorts numbers as text unless told otherwise, so 10.1 came before 2.3. Heights are now compared as numbers.' },
  { by: 'fog_horn', assoc: 'NONE', title: 'Search should not care about capitals', body: 'Typing "port isaac" on my phone finds nothing, "Port Isaac" works. Phones do not capitalise the second word.',
    file: 'src/stations.js', from: `  return stations.filter(s => s.name.includes(words))`, to: `  const wanted = words.toLowerCase()\n  return stations.filter(s => s.name.toLowerCase().includes(wanted))`,
    test: spec('capitals do not matter when searching', 'findStations', [`assert.equal(findStations([{ name: 'Port Isaac' }, { name: 'Dover' }], 'port isaac').length, 1)`]), summary: 'The search compared letters exactly, so small letters did not find a name with capitals. Both sides are now compared in small letters.' },
  { by: 'tomasz', assoc: 'MEMBER', title: 'Mean height of a day without readings is NaN', body: 'When the gauge is down for a day the report says "NaN m". `mean([])` should be `null`, the report already knows what to do with that.',
    file: 'src/tides.js', from: `  return heights.reduce((a, b) => a + b, 0) / heights.length`, to: `  return heights.length ? heights.reduce((a, b) => a + b, 0) / heights.length : null`,
    test: spec('a day without readings has no mean', 'mean', [`assert.equal(mean([]), null)`]), summary: 'The mean of an empty list was zero divided by zero. A day without readings now gives null.' },
  { by: 'saltmarsh', assoc: 'NONE', title: 'Water below datum is read as above it', body: 'At spring tides our gauge sends `-0.3` and `parseHeight` gives `0.3`. That is the wrong side of the keel for a boat with a deep one!',
    file: 'src/units.js', from: `  const found = text.match(/\\d+(\\.\\d+)?/)`, to: `  const found = text.match(/-?\\d+(\\.\\d+)?/)`,
    test: spec('heights below datum keep their minus sign', 'parseHeight', [`assert.equal(parseHeight('-0.3 m'), -0.3)`, `assert.equal(parseHeight('0.3'), 0.3)`]), summary: 'The minus sign was left out when a height was read, so water below chart datum looked like water above it. The sign is kept now.' },
]

/** Stands in for the model: it knows the answers, but the change, the tests and what they say are real. */
export const scripted = (pace = 1500) => async (task, { onStep = () => {}, signal } = {}) => {
  const t = Date.now(), rest = () => new Promise((done, fail) => { const no = () => fail(new Error('stopped')); signal?.throwIfAborted(); signal?.addEventListener('abort', no, { once: true }); setTimeout(() => { signal?.removeEventListener('abort', no); done() }, pace * (.7 + Math.random() * .6)) })
  const git = async (...a) => (await run('git', ['-c', 'core.hooksPath=/dev/null', ...a], { cwd: task.dir, maxBuffer: 16 << 20 })).stdout
  const known = ISSUES.find(i => i.title === task.issue.title), calls = []
  const call = (step, input, output) => calls.push({ step, model: 'scripted', input, cacheRead: input * 4, cacheWrite: 0, output, usd: Math.round((input * 5 + output * 25) / 100) / 1e4, ms: pace })
  const out = more => ({ outcome: 'ready', summary: '', why: null, files: [], diff: '', tests: null, review: null, cost: { usd: calls.reduce((n, c) => n + c.usd, 0), calls }, seconds: (Date.now() - t) / 1000, ...more })

  onStep('setup', 'Running the tests as they are'); await rest()
  const before = await tests(task.dir)
  if (!known) return out({ outcome: 'stuck', why: 'This demo only knows the answers to the issues it came with. Start it with DEMO_ENGINE=real to have others fixed.' })
  onStep('write', `Reading ${known.file}`); await rest(); call('write', 9000, 700)
  const file = join(task.dir, known.file), code = readFileSync(file, 'utf8')
  if (!code.includes(known.from)) return out({ outcome: 'done', why: 'The code already does this.' })
  const path = `test/issue-${task.issue.number}.test.js`
  onStep('write', `Writing a test that shows the problem`); await rest()
  writeFileSync(join(task.dir, path), known.test)
  const shown = await tests(task.dir)
  onStep('write', `Changing ${known.file}`); await rest(); call('write', 6000, 900)
  writeFileSync(file, code.replace(known.from, () => known.to))
  onStep('test', 'Running all the tests'); await rest()
  const after = [await tests(task.dir)]
  onStep('test', 'And once more'); await rest(); after.push(await tests(task.dir))
  onStep('review', 'Reading the change again with fresh eyes'); await rest(); call('review', 4000, 300)
  await git('add', '-A')
  return out({
    summary: known.summary, files: (await git('diff', '--cached', '--name-only', task.base)).trim().split('\n'), diff: await git('diff', '--cached', '--binary', '--no-color', task.base),
    tests: { command: 'npm test', before, after, proof: shown.failed > before.failed && after.every(a => a.ok) }, review: { verdict: 'merge', why: 'The change is small, does what the issue asks, and the new test covers it.' },
  })
}

/** The whole thing: server, worker, pretend GitHub and pretend Stripe, behind one port. Tests use it too, with other settings. */
export async function startDemo({ port = 0, dir = mkdtempSync(join(tmpdir(), 'trippy-demo-')), pace = 1500, engine, env = {}, now, worker = true, ciMs = 1500, people = {}, change = () => {} } = {}) {
  // The port has to be known before anything is made, because every address is built from it.
  let answer = (req, res) => { res.writeHead(503); res.end() }
  const server = await listen((req, res) => answer(req, res), port, '127.0.0.1'), site = `http://localhost:${server.address().port}`
  const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048, privateKeyEncoding: { type: 'pkcs1', format: 'pem' }, publicKeyEncoding: { type: 'spki', format: 'pem' } })
  const app = { id: 4711, slug: 'trippy-demo', clientId: 'Iv1.demo', clientSecret: random(), webhookSecret: random(), publicKey }, key = 'sk_test_' + 'demo'.repeat(6), hook = 'whsec_' + random(18)
  const config = readConfig({
    PORT: String(server.address().port), PUBLIC_URL: site, DATA_DIR: join(dir, 'data'), SESSION_SECRET: random(), GITHUB_APP_ID: String(app.id), GITHUB_APP_SLUG: app.slug, GITHUB_CLIENT_ID: app.clientId, GITHUB_CLIENT_SECRET: app.clientSecret,
    GITHUB_PRIVATE_KEY: privateKey, GITHUB_WEBHOOK_SECRET: app.webhookSecret, GITHUB_API: `${site}/github/api`, GITHUB_WEB: `${site}/github`, STRIPE_SECRET_KEY: key, STRIPE_WEBHOOK_SECRET: hook, STRIPE_API: site, ...env,
  })
  config.demo = true; config.quietMs = 3000
  change(config)
  const github = new FakeGitHub({ base: `${site}/github`, root: join(dir, 'github'), app, site }), stripe = new FakeStripe({ base: site, site, key, webhookSecret: hook })
  mkdirSync(github.root, { recursive: true })
  const ctx = createContext(config, { now }), service = createService(ctx)
  answer = (req, res) => req.url.startsWith('/github/') ? github.listener(req, res) : /^\/(v1|stripe)\//.test(req.url) ? stripe.listener(req, res) : service.listener(req, res)

  const sam = github.user('sam', 'Sam Okafor'), harbour = github.user('harbour', 'Harbour Office', 'Organization')
  for (const n of ['maya', 'tomasz', 'ines']) github.user(n).hidden = true
  const ci = r => async sha => { await new Promise(x => setTimeout(x, ciMs)); const d = github.export(r, sha); try { return (await tests(d)).ok ? 'success' : 'failure' } finally { rmSync(d, { recursive: true, force: true }) } }
  const tides = github.repo('harbour/tide-table', { files: FILES, people: { owner: 'maya', sam: 'admin', maya: 'admin', tomasz: 'push', ines: 'push', ...people } }), notes = github.repo('harbour/notes', { files: { 'README.md': '# Notes\n' }, people: { sam: 'admin' }, private: true })
  tides.ci = ci(tides)
  for (const i of ISSUES) github.issue(tides, i)
  const hand = worker ? createWorker(ctx, { engine: engine ?? scripted(pace), poll: 300 }).start() : null
  return { site, dir, config, ctx, service, server, github, stripe, worker: hand, repos: { tides, notes }, users: { sam, harbour }, async close() { await hand?.stop(); service.close(); server.closeAllConnections(); await new Promise(r => server.close(r)); ctx.db.close(); rmSync(dir, { recursive: true, force: true }) } }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const real = process.env.DEMO_ENGINE === 'real', engine = real ? async (task, opts) => (await import('./engine/index.js')).fix(task, opts) : undefined
  const keep = Object.fromEntries(['ENGINE_DRIVER', 'ENGINE_MODEL', 'ENGINE_EFFORT', 'JOB_MAX_USD', 'JOB_MAX_MINUTES'].filter(k => process.env[k]).map(k => [k, process.env[k]]))
  const d = await startDemo({ port: Number(process.env.PORT || 4747), pace: Number(process.env.DEMO_PACE || 2500), engine, env: keep }).catch(e => { console.error(e.code === 'EADDRINUSE' ? `Something else uses that port. Try: PORT=4848 npm run demo` : e); process.exit(1) })
  d.service.startClock()
  console.log(`\n  Trippy is running at ${d.site}\n\n  GitHub and Stripe are pretend ones on this computer. Nothing costs money and nothing leaves this machine${real ? ',\n  except that DEMO_ENGINE=real sends the sample project to Claude, with your key' : ''}.\n  Sign in as Sam, install Trippy on both projects, turn on harbour/tide-table, set a limit and press Fix.\n  The pretend GitHub: ${d.site}/github/harbour/tide-table\n  Ctrl-C stops it and removes everything it made.\n`)
  for (const s of ['SIGINT', 'SIGTERM']) process.once(s, async () => { await d.close(); process.exit(0) })
}
