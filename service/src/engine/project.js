// Works out how to install and test a project from its files, and reads what its test runner prints.
// Installing comes in two halves that never overlap: `online` sees only the manifests, `offline` sees the code but no network.
import path from 'node:path'
import { rewrite, HOME } from './mirror.js'

const DEV = /^(dev|devel|develop|development|tests?|testing|ci|unit|check|tox|tests_require|hatch-test|default)$/i
const OTHER = { 'Cargo.toml': 'Rust', 'pom.xml': 'Java', 'build.gradle': 'Java', 'build.gradle.kts': 'Kotlin', Gemfile: 'Ruby', 'composer.json': 'PHP', 'Package.swift': 'Swift', 'mix.exs': 'Elixir', 'pubspec.yaml': 'Dart', 'build.sbt': 'Scala', 'CMakeLists.txt': 'C and C++', 'stack.yaml': 'Haskell' }
const OTHER_EXT = { '.csproj': 'C#', '.sln': 'C#', '.fsproj': 'F#', '.xcodeproj': 'Swift', '.cabal': 'Haskell', '.rockspec': 'Lua', '.gemspec': 'Ruby' }
export const q = s => `'${String(s).replaceAll("'", `'\\''`)}'`
const json = s => { try { return JSON.parse(s) } catch { return null } }

export const isTest = f => /(^|\/)(tests?|__tests__|specs?|testing)\/|[._-](test|spec)s?\.[cm]?[jt]sx?$|(^|\/)test_[^/]*\.py$|_test\.(py|go)$|(^|\/)(conftest|tests)\.py$|(^|\/)test\.[cm]?[jt]sx?$/i.test(f)

/**
 * `files` is every path in the project, `read(path)` gives a file's text, `probe()` runs box/probe.py.
 * Gives { kinds, manifests, online, offline, test, only(files), why }. Each entry of `online` is a list of commands to try in turn.
 */
export async function plan({ files, read, probe, setup, test }) {
  const has = new Set(files), p = { kinds: [], manifests: {}, online: [], offline: [], test: null, build: null, only: () => null, hints: [] }
  const tests = [], only = []
  const take = async f => { if (has.has(f)) p.manifests[f] = await read(f) }

  if (has.has('package.json')) await js()
  const py = ['pyproject.toml', 'setup.py', 'setup.cfg', 'requirements.txt', 'tox.ini', 'Pipfile', 'manage.py'].some(f => has.has(f)) || files.some(f => /(^|\/)(test_[^/]*|[^/]*_test)\.py$/.test(f))
  // A Python file or two in a JavaScript project is usually tooling.
  if (py && (!tests.length || ['pyproject.toml', 'setup.py', 'setup.cfg'].some(f => has.has(f)))) await python()
  const mods = files.filter(f => /(^|\/)go\.mod$/.test(f) && !/(^|\/)(vendor|testdata|node_modules|examples?)\//.test(f)).sort((a, b) => a.length - b.length)
  if (mods.length && (mods[0] === 'go.mod' || !tests.length)) await go()

  const strange = files.map(f => (f.includes('/') ? null : OTHER[f] || OTHER_EXT[path.extname(f)])).find(Boolean)
  if (!tests.length && !test) {
    const mk = ['Makefile', 'makefile', 'GNUmakefile'].find(f => has.has(f))
    if (!strange && mk && /^test\s*:/m.test(await read(mk))) { p.kinds.push('make'); tests.push('make test') }
    else if (strange) return { ...p, why: `This project is written in ${strange}. This language is not supported yet.` }
  }
  if (setup) p.offline.push({ cmd: setup, must: true })
  p.test = test || tests.join(' && ') || null
  // Only what changed, when the runner is one we know: much quicker, and it says more about those tests.
  p.only = list => { const c = only.map(f => f(list)).filter(Boolean); return c.length ? c.join(' && ') : null }
  return p

  async function js() {
    p.kinds.push('js')
    const pkg = json(await read('package.json')) || {}, scripts = pkg.scripts || {}, deps = { ...pkg.dependencies, ...pkg.devDependencies, ...pkg.optionalDependencies, ...pkg.peerDependencies }
    for (const f of files) if (/(^|\/)package\.json$/.test(f) && !/(^|\/)(node_modules|fixtures?|testdata|__fixtures__)\//.test(f)) await take(f)
    for (const f of ['package-lock.json', 'npm-shrinkwrap.json', 'yarn.lock', 'pnpm-lock.yaml']) { await take(f); if (p.manifests[f]) p.manifests[f] = rewrite(p.manifests[f]) }
    for (const f of files) if (/^(pnpm-workspace\.yaml|\.pnpmfile\.cjs|\.yarnrc\.yml|\.yarn\/(releases|patches|plugins)\/.*|patches\/.*\.patch)$/.test(f)) await take(f)
    // Settings such as legacy-peer-deps matter; where to fetch from and with whose key is ours to say.
    if (has.has('.npmrc')) p.manifests['.npmrc'] = (await read('.npmrc')).split('\n').filter(l => !/registry|\/\/|_auth|_password|token|cafile|^\s*(https?-)?proxy|ignore-scripts/i.test(l)).join('\n')
    if (p.manifests['.yarnrc.yml']) p.manifests['.yarnrc.yml'] = p.manifests['.yarnrc.yml'].split('\n').filter(l => !/^\s*(npmRegistryServer|npmAuthToken|enableScripts)\s*:/.test(l)).join('\n')
    p.hints.push(...Object.entries(deps).filter(([, v]) => /^(git|github:|https?:|ssh:)|^[\w-]+\/[\w.-]+(#|$)/.test(v)).map(([k]) => k))

    const named = /^(npm|pnpm|yarn)@(\d+)/.exec(pkg.packageManager || ''), lock = p.manifests['pnpm-lock.yaml'] || ''
    const pm = named?.[1] || (lock || has.has('pnpm-workspace.yaml') ? 'pnpm' : has.has('yarn.lock') ? 'yarn' : 'npm')
    const berry = pm === 'yarn' && (named ? +named[2] > 1 : has.has('.yarnrc.yml') || /^__metadata:/m.test(p.manifests['yarn.lock'] || ''))
    const pack = pkg.packageManager?.split('+')[0]
    if (pm === 'pnpm') {
      const v = named ? pack : /lockfileVersion: '?5/.test(lock) ? 'pnpm@7' : /lockfileVersion: '?6/.test(lock) ? 'pnpm@8' : 'pnpm@10'
      p.online.push([`mkdir -p ~/bin && corepack enable --install-directory ~/bin pnpm && corepack prepare ${q(v)} --activate`],
        ['pnpm install --frozen-lockfile --ignore-scripts', 'pnpm install --no-frozen-lockfile --ignore-scripts'])
      p.offline.push({ cmd: 'pnpm rebuild -r' })
    } else if (berry) {
      if (!Object.keys(p.manifests).some(f => f.startsWith('.yarn/releases/'))) p.online.push([`mkdir -p ~/bin && corepack enable --install-directory ~/bin yarn && corepack prepare ${q(named ? pack : 'yarn@4')} --activate`])
      p.online.push(['yarn install --immutable --mode=skip-build', 'yarn install --mode=skip-build'])
      p.offline.push({ cmd: 'yarn rebuild' })
    } else if (pm === 'yarn') {
      p.online.push(['yarn install --frozen-lockfile --ignore-scripts --non-interactive --ignore-engines', 'yarn install --ignore-scripts --non-interactive --ignore-engines'])
      p.offline.push({ cmd: 'npm rebuild' })
    } else {
      const lockless = ['npm install --ignore-scripts --no-package-lock', 'npm install --ignore-scripts --no-package-lock --legacy-peer-deps']
      p.online.push(has.has('package-lock.json') || has.has('npm-shrinkwrap.json') ? ['npm ci --ignore-scripts', ...lockless] : lockless)
      p.offline.push({ cmd: 'npm rebuild' })
    }
    // npm runs the project's own install steps in a rebuild, but not this one, which is where many projects build themselves.
    for (const s of pm === 'npm' || pm === 'yarn' && !berry ? ['prepare'] : ['postinstall', 'prepare']) if (scripts[s] && !/^\s*(husky|is-ci|npx only-allow)/.test(scripts[s])) p.offline.push({ cmd: `${pm} run ${s}` })

    const good = s => s && !/no test specified|^\s*(echo\b[^&|;]*|exit 0|true)\s*$/.test(s)
    const name = ['test', 'test:unit', 'test:ci', 'unit', 'tests'].find(s => good(scripts[s]))
    if (name) { tests.push(name === 'test' ? `${pm} test` : `${pm} run ${name}`); if (scripts.build && !/\bbuild\b/.test(scripts[name] + (scripts['pre' + name] || ''))) p.build = `${pm} run build` }
    else if (files.some(f => /[._-]test\.[cm]?js$|(^|\/)test\/.*\.[cm]?js$/.test(f))) tests.push('node --test')
    only.push(list => {
      const mine = list.filter(f => /\.[cm]?[jt]sx?$/.test(f))
      if (!mine.length) return null
      // In a project of many packages each has its own runner, so ask the nearest package.json that has one.
      const by = new Map()
      for (const f of mine) {
        let d = path.dirname(f), run = null
        for (;; d = path.dirname(d)) { const m = p.manifests[d === '.' ? 'package.json' : `${d}/package.json`]; run = m && runner(json(m) || {}, pkg); if (run || d === '.') break }
        if (!run) return null
        const k = `${d}\n${run}`; by.set(k, [...(by.get(k) || []), f])
      }
      return [...by].map(([k, fs]) => { const [d, run] = k.split('\n'); return `${d === '.' ? '' : `cd ${q(d)} && `}${run} ${fs.map(f => q(path.relative(d, f))).join(' ')}` }).map((c, _, a) => a.length > 1 ? `(${c})` : c).join(' && ')
    })
  }

  function runner(pkg, root) {
    const s = Object.entries(pkg.scripts || {}).filter(([k]) => /^(test|unit)/.test(k)).map(([, v]) => v).join(' ; ')
    if (!s && pkg !== root) return null
    const flags = [...s.matchAll(/(?:--import|--require|--loader|--experimental-loader|-r)[= ]\S+|--experimental-[\w-]+/g)].map(m => m[0]).join(' ')
    if (/\bvitest\b/.test(s)) return 'npx --no-install vitest run'
    if (/\bjest\b/.test(s)) return `${/NODE_OPTIONS=\S*vm-modules|experimental-vm-modules/.test(s) ? 'NODE_OPTIONS=--experimental-vm-modules ' : ''}npx --no-install jest --runTestsByPath`
    if (/\bmocha\b/.test(s)) return 'npx --no-install mocha ' + [...s.matchAll(/(?:--require|-r|--import)[= ]\S+/g)].map(m => m[0]).join(' ')
    if (/\bava\b/.test(s)) return 'npx --no-install ava'
    if (/\btsx\b[^;&|]*--test\b/.test(s)) return 'npx --no-install tsx --test'
    if (/\bnode\b[^;&|]*--test\b/.test(s) || !s) return `node ${flags} --test`.replace('  ', ' ')
    return null
  }

  async function python() {
    p.kinds.push('python')
    const x = await probe(), list = o => Object.entries(o || {}).filter(([k]) => DEV.test(k)).flatMap(([, v]) => v)
    const local = /^\s*(-e\s*)?(\.{1,2}(\/|\s|\[|$)|file:)/
    const reqs = files.filter(f => /^(requirements[-_.]?(dev|devel|test|tests|testing|ci)?|(dev|tests?|ci)[-_]requirements|requirements\/(base|main|common|default|dev|devel|development|tests?|testing|ci|requirements)|tests?\/requirements)\.(txt|in)$/i.test(f))
      .filter((f, _, a) => !f.endsWith('.in') || !a.includes(f.replace(/in$/, 'txt')))
    for (const f of files.filter(f => /(^|\/)[^/]*(requirements|constraints)[^/]*\.(txt|in)$|(^|\/)requirements\/[^/]+\.(txt|in)$/i.test(f)))
      p.manifests[f] = (await read(f)).split('\n').filter(l => !local.test(l) && !/^\s*(--?(index-url|extra-index-url|find-links|trusted-host|no-index|i|f)\b)/.test(l)).join('\n')
    const core = x.requires.filter(r => !local.test(r)), extra = [...list(x.extras), ...list(x.groups)].map(r => r.replace(/^-r\s*(\{toxinidir\}\/)?/, '-r /work/repo/')).filter(r => !local.test(r) && (!r.startsWith('-r') || p.manifests[r.slice(14)] != null))
    // "package[extra]" of the project itself inside its own extras means "those too".
    const self = extra.flatMap(r => { const m = /^[\w.-]+\[([\w, -]+)\]$/.exec(r); return m && m[1].split(',').every(k => x.extras[k.trim()]) ? m[1].split(',').flatMap(k => x.extras[k.trim()]) : r })
    const build = [...(x.build.length ? x.build : ['setuptools<81', 'wheel']), 'editables']
    const file = (...a) => a.flat().join('\n') + '\n', from = reqs.map(f => `-r /work/repo/${f}`)
    const min = Math.max(0, ...[...(x.python || '').matchAll(/>=?\s*3\.(\d+)/g)].map(m => +m[1]))
    Object.assign(p.home ??= {}, { 'req/all.txt': file(core, self, build, from, 'pytest'), 'req/core.txt': file(core, build, 'pytest'), 'req/pins.txt': file(x.poetry_lock) })
    p.online.push([`uv venv -q --python ${min > 11 ? '3.13' : '3.11'} ~/venv`])
    const put = 'uv pip install -q'
    if (has.has('uv.lock')) {
      await take('uv.lock'); await take('pyproject.toml')
      const groups = Object.keys(x.groups).filter(k => DEV.test(k) && k !== 'tox').map(k => `--group ${q(k)}`), extras = Object.keys(x.extras).filter(k => DEV.test(k)).map(k => `--extra ${q(k)}`)
      p.online.push([`uv export -q --frozen --no-emit-workspace --no-hashes ${[...groups, ...extras].join(' ')} -o ~/req/lock.txt && ${put} -r ~/req/lock.txt ${build.map(q).join(' ')} pytest`,
        `${put} -r ~/req/all.txt`, `${put} -r ~/req/core.txt`])
    } else p.online.push([...(x.poetry_lock.length ? [`${put} -r ~/req/all.txt -c ~/req/pins.txt`] : []), `${put} -r ~/req/all.txt`,
      // One package that will not install should not cost the project all of its tests.
      `${put} -r ~/req/core.txt && { ${[...from, ...self.map(q)].map(r => `${put} ${r.replace(/^'(-r) (.*)'$/, "$1 '$2'")} || true`).join('; ') || 'true'}; }`])
    p.hints.push(...[...core, ...self].filter(r => /git\+|@ (git|https?):/.test(r)).map(r => r.split(/[ @[]/)[0]))
    const roots = `printf '%s\\n' /work/repo /work/repo/src > "$(python -c 'import site;print(site.getsitepackages()[0])')/box.pth"`
    p.offline.push({ cmd: has.has('setup.py') || (await text('pyproject.toml')).match(/^\[(project|build-system|tool\.poetry)\]/m) ? `uv pip install -q --no-deps --no-build-isolation -e . || uv pip install -q --no-deps --no-build-isolation . || ${roots}` : roots })
    const cfg = (await text('pyproject.toml')) + (await text('setup.cfg')) + (await text('tox.ini')) + (await text('pytest.ini'))
    if (has.has('manage.py') && !/\bpytest\b/.test(cfg) && !reqs.some(f => /pytest/.test(p.manifests[f]))) tests.push('python manage.py test')
    else if (files.some(f => isTest(f) && f.endsWith('.py'))) tests.push('python -m pytest -q')
    only.push(l => { const f = l.filter(f => /(^|\/)(test_[^/]*|[^/]*_test|tests)\.py$/.test(f)); return f.length ? `python -m pytest -q ${f.map(q).join(' ')}` : null })
  }
  async function text(f) { return has.has(f) ? await read(f) : '' }

  async function go() {
    p.kinds.push('go')
    for (const f of files) if (/(^|\/)go\.(mod|sum|work|work\.sum)$/.test(f)) await take(f)
    const root = mods[0] === 'go.mod', dirs = root ? ['.'] : mods.slice(0, 3).map(f => path.dirname(f))
    const cd = d => d === '.' ? '' : `cd ${q(d)} && `
    for (const d of dirs) if (!has.has(path.join(d, 'vendor/modules.txt'))) p.online.push([`${cd(d)}go mod download`])
    p.offline.push({ cmd: dirs.map(d => `(${cd(d)}go build ./...)`).join('; ') })
    tests.push(dirs.map(d => dirs.length > 1 ? `(${cd(d)}go test ./...)` : `${cd(d)}go test ./...`).join(' && '))
    only.push(l => {
      const by = new Map()
      for (const f of l.filter(f => f.endsWith('_test.go'))) {
        const m = mods.map(m => path.dirname(m)).filter(d => d === '.' || f.startsWith(d + '/')).sort((a, b) => b.length - a.length)[0] ?? '.'
        by.set(m, new Set([...(by.get(m) || []), './' + path.relative(m, path.dirname(f))]))
      }
      return [...by].map(([d, s]) => `${cd(d)}go test ${[...s].map(q).join(' ')}`).map((c, _, a) => a.length > 1 ? `(${c})` : c).join(' && ') || null
    })
  }
}

/** Why packages could not be installed, for a person. `seen` is what the mirror was asked for. */
export function whyNot(seen, plan, out) {
  const missing = [...new Set(seen.failed.filter(f => /^40[134] /.test(f)).map(f => /^\d+ \/(npm|pypi\/simple|go)\/(.+?)(\/(-|@v)\/.*|\/@latest|\/)?$/.exec(f)?.[2]).filter(Boolean).map(decodeURIComponent))]
  if (plan.hints.length) return `It installs ${plan.hints.slice(0, 3).join(', ')} straight from a web address or git, and the box only reads public package registries.`
  if (missing.length && !/\/go\//.test(seen.failed[0] || '')) return `${missing.slice(0, 3).join(', ')} is not in the public registry. Private packages are not supported yet.`
  return `Its packages could not be installed: ${out.trim().split('\n').filter(l => /err|fail|not |no /i.test(l)).slice(-2).join(' ').slice(0, 300) || out.trim().slice(-300)}`
}

const sum = (s, re) => [...s.matchAll(re)].reduce((n, m) => n + Number(m[1]), 0)
const all = (s, re) => [...s.matchAll(re)].map(m => m[1].trim())
const tidy = n => n.replace(/\s*[([]\d+(\.\d+)?\s*m?s[)\]]\s*$/, '').replace(/\s+/g, ' ').trim()

/** The test command as it is run. Go says which tests passed only in JSON. */
export const asRun = cmd => cmd.replace(/\bgo test (?!-json)/g, 'go test -json ')

/** Reads a test run: { ok, passed, failed, names, text }. `names` are the tests that failed, `text` what a person would have seen. */
export function parse(out, code, late = false) {
  const r = { ok: code === 0 && !late, passed: 0, failed: 0, names: [], text: out }
  const add = (passed, failed, names) => { r.passed += passed; r.failed += failed; r.names.push(...names.map(tidy)) }
  if (/^\{"(Time|ImportPath|Action)":/m.test(out)) {
    const text = [], by = new Map(), bad = new Set()
    for (const l of out.split('\n')) {
      const e = l.startsWith('{') ? json(l) : null
      if (!e) { if (l.trim()) text.push(l + '\n'); continue }
      const k = `${e.Package || e.ImportPath}${e.Test ? ' ' + e.Test : ''}`
      if (e.Action === 'output' || e.Action === 'build-output') by.set(k, (by.get(k) || '') + e.Output)
      else if (e.Action === 'build-fail') { bad.add(k); text.push(by.get(k) || '') }
      else if (e.Test && e.Action === 'pass') r.passed++
      else if (e.Test && e.Action === 'fail') { r.failed++; r.names.push(k); text.push(by.get(k) || '') }
      else if (!e.Test && e.Action === 'fail') { if (![...r.names].some(n => n.startsWith(k + ' '))) { r.failed++; r.names.push(k) } text.push(by.get(k) || `FAIL ${k}\n`) }
      else if (!e.Test && e.Action === 'pass') text.push(`ok ${k}\n`)
    }
    r.text = text.join('')
  } else {
    // A project of many packages prints a summary for each, so every one is added up.
    if (/^[#ℹ] pass \d+/m.test(out)) add(sum(out, /^[#ℹ] pass (\d+)/gm), sum(out, /^[#ℹ] fail (\d+)/gm), [...all(out, /^\s*not ok \d+ -? ?(.+?)(?: # .*)?$/gm), ...all(out, /^\s*✖ (.+ \(\d[\d.]*ms\))$/gm)])
    if (/^\s*Tests:\s.*\d+ total/m.test(out)) add(sum(out, /^\s*Tests:.*?(\d+) passed/gm), sum(out, /^\s*Tests:.*?(\d+) failed/gm) + (/^\s*Tests:.*failed/m.test(out) ? 0 : sum(out, /^\s*Test Suites:.*?(\d+) failed/gm)), [...new Set([...all(out, /^\s*● (.+ › .+)$/gm), ...(/Test suite failed to run/.test(out) ? all(out, /^\s*FAIL\s+(\S+)/gm) : [])])])
    if (/^\s*Tests\s+.*\(\d+\)/m.test(out)) add(sum(out, /^\s*Tests\s.*?(\d+) passed/gm), sum(out, /^\s*Tests\s.*?(\d+) failed/gm), [...new Set(all(out, /^\s*FAIL\s+(.+)$/gm))])
    if (/^\s*\d+ passing\b/m.test(out)) add(sum(out, /^\s*(\d+) passing\b/gm), sum(out, /^\s*(\d+) failing\b/gm), all(out.slice(out.search(/^\s*\d+ failing\b/m) >>> 0), /^\s+\d+\) (.+(?:\n\s{7,}\S.*)*)$/gm).map(n => n.replace(/:$/, '')))
    if (/^\s*\d+ tests? (passed|failed)/m.test(out)) add(sum(out, /^\s*(\d+) tests? passed/gm), sum(out, /^\s*(\d+) (?:tests? failed|uncaught exceptions?)/gm), all(out, /^\s*✘ \[fail\]: (.+?)(?: Error thrown.*)?$/gm))
    if (/\b(passed|failed|errors?|skipped)\b.* in [\d.]+s/.test(out)) {
      const l = [...out.matchAll(/^=*\s*((?:\d+ \w+,? ?)+) in [\d.]+s/gm)].map(m => m[1]).join(' , ')
      add(sum(l, /(\d+) passed/g), sum(l, /(\d+) (?:failed|errors?)/g), all(out, /^(?:FAILED|ERROR) (\S.*?)(?: - .*)?$/gm))
    } else if (/^Ran \d+ tests? in/m.test(out)) {
      const bad = sum(out, /^FAILED \(.*?failures=(\d+)/gm) + sum(out, /^FAILED \(.*?errors=(\d+)/gm)
      add(Math.max(0, sum(out, /^Ran (\d+) tests? in/gm) - bad), bad, all(out, /^(?:FAIL|ERROR): (.+)$/gm))
    }
  }
  r.names = [...new Set(r.names)]
  if (late) r.names.push('(the tests did not finish in time)')
  return r
}

/** What fails now and did not before, in words. Empty means the change broke nothing that a test can see. */
export function worse(before, after) {
  if (after.ok) return []
  if (before.ok) return after.names.length ? after.names : ['the test command']
  const had = new Set(before.names), fresh = after.names.filter(n => !had.has(n))
  if (fresh.length) return fresh
  if (after.failed > before.failed) return ['more tests fail than before']
  if (after.passed < before.passed && after.failed >= before.failed) return ['fewer tests pass than before']
  return []
}

/** The start and the end, where the news is. */
export function trim(s, head = 3000, tail = 7000) {
  s = s.trimEnd().split('\n').map(l => l.length > 600 ? l.slice(0, 600) + '...' : l).join('\n')
  if (s.length <= head + tail + 200) return s
  const a = s.lastIndexOf('\n', head), b = s.indexOf('\n', s.length - tail), cut = s.slice(a, b)
  return `${s.slice(0, a)}\n... (${cut.split('\n').length - 1} lines left out)${s.slice(b)}`
}
