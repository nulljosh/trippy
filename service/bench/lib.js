// Shared by the measuring scripts: checkouts with no future in them, boxes, and reading test results.
import { spawn } from 'node:child_process'
import { createHash } from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

export const HERE = path.dirname(fileURLToPath(import.meta.url))
// Held-back tests, maintainers' diffs, answers and run lines. Never inside the repository.
export const DATA = path.resolve(process.env.BENCH_DATA || path.join(os.homedir(), '.trippy-bench'))
// What the engine gets to see lives apart from the answers.
export const WORK = path.resolve(process.env.BENCH_WORK || path.join(path.dirname(DATA), path.basename(DATA) + '-work'))

export const readTasks = file => JSON.parse(fs.readFileSync(file || process.env.BENCH_TASKS || path.join(HERE, 'tasks.json'), 'utf8')).tasks
export const hash = text => createHash('sha256').update(text).digest('hex')
export const readJson = (file, or) => fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : or
export function writeJson(file, value) {
  fs.mkdirSync(path.dirname(file), { recursive: true })
  fs.writeFileSync(file + '.tmp', JSON.stringify(value, null, 1) + '\n')
  fs.renameSync(file + '.tmp', file)
}

export function args(argv = process.argv.slice(2)) {
  const out = { _: [] }
  for (let i = 0; i < argv.length; i++) {
    if (!argv[i].startsWith('--')) out._.push(argv[i])
    else if (argv[i].includes('=')) out[argv[i].slice(2, argv[i].indexOf('='))] = argv[i].slice(argv[i].indexOf('=') + 1)
    else out[argv[i].slice(2)] = argv[i + 1] === undefined || argv[i + 1].startsWith('--') ? true : argv[++i]
  }
  return out
}

export function sh(cmd, argv, { cwd, input, env, seconds = 900, ok = false } = {}) {
  return new Promise((resolve, reject) => {
    const p = spawn(cmd, argv, { cwd, env: env || process.env, stdio: ['pipe', 'pipe', 'pipe'] })
    const out = [], err = []
    let late = false
    const timer = setTimeout(() => { late = true; p.kill('SIGKILL') }, seconds * 1000)
    p.stdout.on('data', d => out.push(d))
    p.stderr.on('data', d => err.push(d))
    p.stdin.on('error', () => {})
    p.stdin.end(input)
    p.on('error', e => { clearTimeout(timer); reject(e) })
    p.on('close', code => {
      clearTimeout(timer)
      const r = { code: late ? 124 : code, late, out: Buffer.concat(out).toString(), err: Buffer.concat(err).toString() }
      if (r.code && !ok) reject(new Error(`${cmd} ${argv.filter(a => !/^core\.|^-[cC]$/.test(a)).slice(0, 4).join(' ')} ended with ${r.code}: ${(r.err || r.out).slice(-1500)}`))
      else resolve(r)
    })
  })
}

// Nothing from the project (hooks, filters, config) and nothing from this computer's git config runs.
const gitEnv = { ...process.env, GIT_CONFIG_GLOBAL: '/dev/null', GIT_LFS_SKIP_SMUDGE: '1', GIT_TERMINAL_PROMPT: '0' }
export const git = (dir, argv, opts = {}) =>
  sh('git', ['-c', 'core.hooksPath=/dev/null', '-c', 'core.autocrlf=false', '-C', dir, ...argv], { ...opts, env: { ...gitEnv, ...opts.env } })

// The same words decide what is held back, what is dropped from an answer, and what counts as the fix.
export const isTest = file =>
  /(^|\/)(tests?|__tests__|spec|testdata)(\/|$)|_test\.go$|\.(test|spec|test-d)\.[cm]?[jt]sx?$|(^|\/)test_[^/]*\.py$|(^|\/)conftest\.py$/.test(file)

// One file's part of a git diff at a time, so test files can be left out.
export function splitDiff(diff) {
  return (diff || '').split(/^(?=diff --git )/m).filter(p => p.startsWith('diff --git ')).map(text => {
    const name = line => line.replace(/\t$/, '').replace(/^"(.*)"$/, '$1').replace(/^[ab]\//, '')
    const names = [...text.matchAll(/^(?:---|\+\+\+|rename from|rename to) (.+)$/gm)].slice(0, 4).map(m => name(m[1])).filter(n => n !== '/dev/null')
    if (!names.length) { const m = text.match(/^diff --git "?a\/(.+?)"? "?b\/(.+?)"?$/m); if (m) names.push(m[2]) }
    return { text, files: [...new Set(names)] }
  })
}
export const withoutTests = diff => splitDiff(diff).filter(p => !p.files.some(isTest)).map(p => p.text).join('')

// The files of one commit, as a new repository with one commit and no remote.
export async function checkout(repoDir, commit, dir, tag) {
  fs.rmSync(dir, { recursive: true, force: true })
  fs.mkdirSync(dir, { recursive: true })
  const index = path.join(os.tmpdir(), `bench-index-${process.pid}-${Math.random().toString(36).slice(2)}`)
  try {
    await git(repoDir, ['read-tree', commit], { env: { GIT_INDEX_FILE: index } })
    await git(repoDir, ['checkout-index', '-a', '-f', `--prefix=${dir}/`], { env: { GIT_INDEX_FILE: index } })
  } finally { fs.rmSync(index, { force: true }) }
  const date = (await git(repoDir, ['log', '-1', '--format=%cI', commit])).out.trim()
  const who = { GIT_AUTHOR_NAME: 'project', GIT_AUTHOR_EMAIL: 'project@localhost', GIT_COMMITTER_NAME: 'project', GIT_COMMITTER_EMAIL: 'project@localhost', GIT_AUTHOR_DATE: date, GIT_COMMITTER_DATE: date }
  await git(dir, ['init', '-q', '-b', 'main'])
  await git(dir, ['add', '-A', '-f'])
  await git(dir, ['commit', '-q', '-m', 'Start'], { env: who })
  if (tag) await git(dir, ['tag', tag])
  return (await git(dir, ['rev-parse', 'HEAD'])).out.trim()
}

export const repoDir = t => path.join(DATA, 'repos', t.repo.replace('/', '__'))
export const heldDir = t => path.join(DATA, 'held', t.id)
export const checkFile = t => path.join(DATA, 'checks', `${t.id}.json`)
export const image = t => `trippy-bench/${t.id.toLowerCase()}`

// Boxes. Only setup has a network, and setup runs before any answer exists.
const RUNTIME = process.env.BOX_RUNTIME ? ['--runtime', process.env.BOX_RUNTIME] : []
const limits = ['--memory', '6g', '--cpus', '2', '--pids-limit', '4096', '--security-opt', 'no-new-privileges']
const boxName = () => 'trippy-bench-' + Math.random().toString(36).slice(2, 12)

function netFlags() {
  const out = ['--network', 'host']
  const pick = Object.keys(process.env).filter(k => /^(https?_proxy|no_proxy)$/i.test(k))
  for (const k of pick) out.push('-e', k)
  const ca = process.env.BENCH_CA || (fs.existsSync('/root/.ccr/ca-bundle.crt') && '/root/.ccr/ca-bundle.crt')
  if (ca) {
    out.push('-v', `${ca}:/ca.crt:ro`)
    for (const k of ['NODE_EXTRA_CA_CERTS', 'PIP_CERT', 'SSL_CERT_FILE', 'REQUESTS_CA_BUNDLE', 'GIT_SSL_CAINFO', 'NPM_CONFIG_CAFILE']) out.push('-e', `${k}=/ca.crt`)
  }
  return out
}

async function putDir(box, dir, to) {
  await sh('docker', ['cp', '-q', `${dir}/.`, `${box}:${to}`])
}

// An image per task: the parent commit with its packages installed, and no held-back test.
export async function buildImage(t, dir) {
  const box = boxName()
  try {
    await sh('docker', ['create', '--name', box, ...RUNTIME, ...netFlags(), '-w', '/work', t.commands.image, 'sh', '-c',
      `git config --global --add safe.directory /work; ${t.commands.setup}`])
    await putDir(box, dir, '/work')
    const r = await sh('docker', ['start', '-a', box], { seconds: 1200, ok: true })
    if (r.code) throw new Error(`setup of ${t.id} ended with ${r.code}: ${(r.out + r.err).slice(-3000)}`)
    await sh('docker', ['commit', '--change', 'CMD ["sh"]', box, image(t)])
  } finally { await sh('docker', ['rm', '-f', box], { ok: true }) }
}
export const hasImage = async t => (await sh('docker', ['image', 'inspect', image(t)], { ok: true })).code === 0

// Runs the whole suite in a fresh box with no network: the parent, then `diff`, then the held-back tests.
// Test files in the diff are left out: an answer cannot change what it is judged by, and a Go test with the same name would not compile.
export async function runTests(t, { diff = '', held = true, seconds = Number(process.env.BENCH_TEST_SECONDS || 900) } = {}) {
  const box = boxName()
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bench-out-'))
  const start = Date.now()
  try {
    const patch = withoutTests(diff)
    const steps = ['mkdir -p /out /in']
    if (patch) steps.push('git apply --whitespace=nowarn /in/patch || { echo NOAPPLY > /out/state; exit 0; }')
    if (held) steps.push('if [ -s /in/gone ]; then xargs -d "\\n" rm -f < /in/gone; fi; if [ -d /in/held ]; then cp -r /in/held/. /work/; fi')
    steps.push(`rm -rf /in; { ${t.commands.test}\n} > /out/log 2>&1; echo RAN > /out/state`)
    await sh('docker', ['create', '--name', box, ...RUNTIME, ...limits, '--network', 'none', '-e', 'CI=true', '-w', '/work', image(t), 'sh', '-c', steps.join('\n')])
    const given = path.join(tmp, 'in'); fs.mkdirSync(given)
    if (patch) fs.writeFileSync(path.join(given, 'patch'), patch)
    if (held) {
      const h = heldDir(t)
      if (fs.existsSync(path.join(h, 'files'))) fs.cpSync(path.join(h, 'files'), path.join(given, 'held'), { recursive: true })
      fs.writeFileSync(path.join(given, 'gone'), (readJson(path.join(h, 'gone.json'), [])).map(f => f + '\n').join(''))
    }
    await sh('docker', ['cp', '-q', given, `${box}:/`])
    const r = await sh('docker', ['start', '-a', box], { seconds, ok: true })
    if (r.late) await sh('docker', ['kill', box], { ok: true })
    await sh('docker', ['cp', '-q', `${box}:/out`, tmp], { ok: true })
    const out = path.join(tmp, 'out')
    const text = f => fs.existsSync(path.join(out, f)) ? fs.readFileSync(path.join(out, f), 'utf8') : ''
    const state = r.late ? 'late' : text('state').trim() === 'RAN' ? 'ran' : text('state').trim() === 'NOAPPLY' ? 'noapply' : 'broken'
    const tests = {}
    if (fs.existsSync(out)) for (const f of fs.readdirSync(out).sort()) {
      const got = f.endsWith('.xml') ? junit(text(f)) : f.endsWith('.gojson') ? gojson(text(f)) : null
      if (got) for (const [id, v] of Object.entries(got)) tests[id] = worse(tests[id], v)
    }
    return { state, tests, log: (text('log') || r.err).slice(-6000), seconds: Math.round((Date.now() - start) / 100) / 10 }
  } finally {
    await sh('docker', ['rm', '-f', box], { ok: true })
    fs.rmSync(tmp, { recursive: true, force: true })
  }
}

// Two tests with one name count as one, and it passes only if both do.
const rank = { pass: 0, skip: 1, fail: 2 }
const worse = (a, b) => !a ? b : rank[a.s] >= rank[b.s] ? a : b

const plain = s => s.replace(/&#(x?)([0-9a-f]+);/gi, (_, x, n) => String.fromCodePoint(parseInt(n, x ? 16 : 10)))
  .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&amp;/g, '&')

export function junit(xml) {
  const out = {}, suites = []
  let test = null
  const re = /<!\[CDATA\[[\s\S]*?\]\]>|<!--[\s\S]*?-->|<(\/?)([\w:]+)((?:\s+[\w:.-]+\s*=\s*(?:"[^"]*"|'[^']*'))*)\s*(\/?)>/g
  const done = () => { out[test.id] = worse(out[test.id], { s: test.s, why: test.why }); test = null }
  let from = 0
  for (const m of xml.matchAll(re)) {
    if (!m[2]) continue
    const [, close, tag, rest, self] = m
    const at = {}
    for (const a of rest.matchAll(/([\w:.-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g)) at[a[1]] = plain(a[2] ?? a[3])
    if (tag === 'testsuite' || tag === 'testsuites') {
      if (close) suites.pop()
      else if (!self) suites.push(tag === 'testsuite' ? at.name || '' : '')
    } else if (tag === 'testcase') {
      if (close) { if (test) done() }
      else {
        const where = [...suites.filter(s => s && s !== 'pytest' && !/^Mocha Tests$/.test(s)), at.classname, at.name].filter(Boolean).map(s => s.replace(/^\/work\//, ''))
        test = { id: where.filter((s, i) => s !== where[i - 1]).join(' > '), s: 'pass', why: '' }
        if (self) done()
      }
    } else if (test && (tag === 'failure' || tag === 'error' || tag === 'skipped')) {
      if (close) { if (!test.why && tag !== 'skipped') test.why = plain(xml.slice(from, m.index)).slice(0, 700) }
      else { test.s = tag === 'skipped' ? (test.s === 'fail' ? 'fail' : 'skip') : 'fail'; test.why ||= (at.message || '').slice(0, 700); from = m.index + m[0].length }
    }
  }
  return out
}

export function gojson(text) {
  const out = {}, said = {}
  for (const line of text.split('\n')) {
    let e
    try { e = JSON.parse(line) } catch { continue }
    if (!e.Test) continue
    const id = `${e.Package} > ${e.Test}`
    if (e.Action === 'output') { if ((said[id] || '').length < 700) said[id] = (said[id] || '') + e.Output }
    else if (['pass', 'fail', 'skip'].includes(e.Action)) out[id] = worse(out[id], { s: e.Action, why: e.Action === 'fail' ? said[id] || '' : '' })
  }
  return out
}

export const passing = run => new Set(Object.entries(run.tests).filter(([, v]) => v.s === 'pass').map(([k]) => k))

// The lists every answer is judged by, worked out from the parent and the maintainers' own fix and never from an answer.
export function lists({ before, without, withFix }) {
  const good = withFix.map(passing).reduce((a, b) => new Set([...a].filter(x => b.has(x))))
  const ever = new Set(without.flatMap(r => [...passing(r)]))
  const must = [...good].filter(x => !ever.has(x)).sort()
  // New tests that already pass count too: they often say what must stay as it is.
  const always = without.map(passing).reduce((a, b) => new Set([...a].filter(x => b.has(x))))
  const old = passing(before), needed = new Set(must)
  const keep = [...good].filter(x => !needed.has(x) && (old.has(x) || always.has(x))).sort()
  return { must, keep }
}

export function judge(check, run) {
  if (run.state === 'noapply') return { result: 'missed', why: 'the diff does not apply to the starting commit' }
  if (run.state !== 'ran') return { result: 'missed', why: run.state === 'late' ? 'the tests did not finish in time' : 'the tests did not run' }
  const ok = passing(run)
  const failed = check.must.filter(x => !ok.has(x)), broke = check.keep.filter(x => !ok.has(x))
  const why = []
  if (failed.length) why.push(`${failed.length} of ${check.must.length} held-back tests failed`)
  if (broke.length) why.push(`${broke.length} test${broke.length > 1 ? 's' : ''} that passed before now fail${broke.length > 1 ? '' : 's'}`)
  return { result: why.length ? 'missed' : 'passed', why: why.join('; '), failed, broke }
}

export async function pool(items, n, work) {
  const left = [...items]
  await Promise.all(Array.from({ length: Math.max(1, n) }, async () => { while (left.length) await work(left.shift()) }))
}
