// One closed container per job. It never has a network (`--network none`). While packages install, a pipe to a read-only
// registry mirror is the only way out, and the customer's code is not inside yet. Nothing of the host is mounted into it,
// everything that can be written is memory that disappears with it, and the host only takes git objects out, as data.
import { spawn, spawnSync, execFile } from 'node:child_process'
import { createHash, randomUUID } from 'node:crypto'
import { promisify } from 'node:util'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { Mux } from '../../box/relay.mjs'
import { mirror, PORT, HOME } from './mirror.js'

const run = promisify(execFile), IMAGE = fileURLToPath(new URL('../../box/', import.meta.url))
const REPO = '/work/repo', USER = '10001:10001', LABEL = 'trippy.box'

export function boxConfig(env = process.env, over = {}) {
  return {
    docker: env.BOX_DOCKER || 'docker', runtime: env.BOX_RUNTIME || '', image: env.BOX_IMAGE || '',
    memory: env.BOX_MEMORY || '6g', cpus: env.BOX_CPUS || String(Math.min(4, os.availableParallelism())), pids: env.BOX_PIDS || '1024',
    disk: env.BOX_DISK || '4g',        // what the project and its packages may take; it is memory, so it counts against BOX_MEMORY too
    proxy: env.BOX_PROXY ?? (env.HTTPS_PROXY || env.https_proxy || ''),   // for the mirror on this side, never for the box
    ca: env.BOX_CA ?? (env.NODE_EXTRA_CA_CERTS || env.SSL_CERT_FILE || ''),
    ...over,
  }
}

// docker reads proxies from its own settings and copies them into every container, so it gets an empty settings folder here.
let bare
const dockerEnv = () => ({ PATH: process.env.PATH, HOME: process.env.HOME || '/', DOCKER_CONFIG: bare ??= fs.mkdtempSync(path.join(os.tmpdir(), 'trippy-docker-')),
  ...Object.fromEntries(['DOCKER_HOST', 'DOCKER_TLS_VERIFY', 'DOCKER_CERT_PATH'].filter(k => process.env[k]).map(k => [k, process.env[k]])) })

export async function dockerReady(cfg = boxConfig()) {
  try { await run(cfg.docker, ['version', '--format', '{{.Server.Version}}'], { env: dockerEnv(), timeout: 10000 }); return true } catch { return false }
}

/** The image for this version of the box folder, built the first time it is needed. */
let building
export function image(cfg = boxConfig()) {
  if (cfg.image) return Promise.resolve(cfg.image)
  return building ??= (async () => {
    const h = createHash('sha256')
    for (const f of ['Dockerfile', 'tools.mjs', 'relay.mjs', 'probe.py']) h.update(fs.readFileSync(path.join(IMAGE, f)))
    const tag = `trippy-box:${h.digest('hex').slice(0, 12)}`
    if (await run(cfg.docker, ['image', 'inspect', tag], { env: dockerEnv() }).then(() => true, () => false)) return tag
    const a = ['build', '-q', '-t', tag]
    if (cfg.proxy) a.push('--network', 'host', '--build-arg', `HTTPS_PROXY=${cfg.proxy}`)
    if (cfg.ca) a.push('--secret', `id=ca,src=${cfg.ca}`)
    await run(cfg.docker, [...a, IMAGE], { env: { ...process.env, DOCKER_BUILDKIT: '1' }, timeout: 20 * 60e3, maxBuffer: 1 << 26 })
    return tag
  })().catch(e => { building = null; throw new Error(`The box image could not be built: ${(e.stderr || e.message).slice(-600)}`) })
}

// ---- Leaving nothing behind: on a crash the exit hook removes the boxes, and after a kill -9 the next start (or their own clock) does.
const live = new Map()
process.on('exit', () => { if (live.size) spawnSync([...live.values()][0], ['rm', '-f', ...live.keys()], { env: dockerEnv(), timeout: 20000, stdio: 'ignore' }); if (bare) fs.rmSync(bare, { recursive: true, force: true }) })
const alive = pid => { try { process.kill(pid, 0); return true } catch (e) { return e.code === 'EPERM' } }
export async function sweep(cfg = boxConfig()) {
  const { stdout } = await run(cfg.docker, ['ps', '-a', '--filter', `label=${LABEL}`, '--format', `{{.Names}} {{.Label "${LABEL}"}} {{.Label "${LABEL}.host"}}`], { env: dockerEnv() })
  const gone = stdout.split('\n').map(l => l.split(' ')).filter(([n, pid, host]) => n && host === os.hostname() && !alive(+pid)).map(([n]) => n)
  if (gone.length) await run(cfg.docker, ['rm', '-f', ...gone], { env: dockerEnv() }).catch(() => {})
  return gone
}

const COMMON = {
  HOME: '/home/box', LANG: 'C.UTF-8', TZ: 'UTC', TERM: 'dumb', CI: 'true', NO_COLOR: '1', VIRTUAL_ENV: '/home/box/venv',
  PYTHONDONTWRITEBYTECODE: '1', PIP_DISABLE_PIP_VERSION_CHECK: '1', UV_PYTHON_DOWNLOADS: 'never', UV_LINK_MODE: 'hardlink', UV_NO_PROGRESS: '1',
  SETUPTOOLS_SCM_PRETEND_VERSION: '99.0.0', PBR_VERSION: '99.0.0',   // the box has no tags to read a version from
  npm_config_audit: 'false', npm_config_fund: 'false', npm_config_update_notifier: 'false', npm_config_nodedir: '/usr/local', npm_config_progress: 'false',
  pnpm_config_verify_deps_before_run: 'false', npm_config_verify_deps_before_run: 'false',
  COREPACK_HOME: '/home/box/corepack', COREPACK_ENABLE_DOWNLOAD_PROMPT: '0', YARN_ENABLE_TELEMETRY: '0', YARN_CACHE_FOLDER: '/home/box/yarn',
  HUSKY: '0', PUPPETEER_SKIP_DOWNLOAD: '1', PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD: '1', CYPRESS_INSTALL_BINARY: '0', GOTELEMETRY: 'off', GOFLAGS: '-buildvcs=false',
}
const ONLINE = {
  npm_config_registry: `${HOME}/npm/`, YARN_REGISTRY: `${HOME}/npm`, YARN_NPM_REGISTRY_SERVER: `${HOME}/npm`, YARN_UNSAFE_HTTP_WHITELIST: '127.0.0.1', COREPACK_NPM_REGISTRY: `${HOME}/npm`,
  PIP_INDEX_URL: `${HOME}/pypi/simple`, UV_DEFAULT_INDEX: `${HOME}/pypi/simple`, GOPROXY: `${HOME}/go`, GOSUMDB: 'sum.golang.org',
}
// Without these a tool that wants the network waits a long time to find out there is none.
const OFFLINE = { npm_config_offline: 'true', YARN_ENABLE_NETWORK: '0', COREPACK_ENABLE_NETWORK: '0', PIP_NO_INDEX: '1', UV_OFFLINE: '1', GOPROXY: 'off' }

// The host's git only reads: no hooks, no filters, no settings of this machine, and no fetching what a shallow copy lacks.
const gitEnv = extra => ({ PATH: process.env.PATH, HOME: '/nonexistent', LANG: 'C.UTF-8', GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_SYSTEM: '/dev/null', GIT_NO_LAZY_FETCH: '1', GIT_OPTIONAL_LOCKS: '0', GIT_TERMINAL_PROMPT: '0', ...extra })
const SAFE = ['-c', 'core.hooksPath=/dev/null', '-c', 'core.fsmonitor=false', '-c', 'core.quotepath=off', '-c', 'safe.directory=*']

/** Runs a program and gives back what it wrote. Keeps the first and last part of a very long output. */
function sh(cmd, args, { input, env, ms, signal, max = 24e6 } = {}) {
  return new Promise((ok, no) => {
    const p = spawn(cmd, args, { env, signal, stdio: ['pipe', 'pipe', 'pipe'] }), out = [], err = []
    let size = 0, errSize = 0, late = false
    const t = ms && setTimeout(() => { late = true; p.kill('SIGKILL') }, ms)
    p.stdout.on('data', d => { if (size < max) out.push(d); size += d.length })
    p.stderr.on('data', d => { if (errSize < 1e6) err.push(d); errSize += d.length })
    p.on('error', e => { clearTimeout(t); no(e) })
    p.on('close', code => { clearTimeout(t); ok({ code: code ?? 137, late, out: Buffer.concat(out), err: Buffer.concat(err).toString('utf8'), full: size <= max }) })
    p.stdin.on('error', () => {})
    if (input?.pipe) input.pipe(p.stdin); else p.stdin.end(input)
  })
}
export const git = async (dir, args, { input, env, max } = {}) => {
  const r = await sh('git', [...SAFE, '-C', dir, ...args], { input, env: gitEnv(env), ms: 5 * 60e3, max })
  if (r.code !== 0 || !r.full) throw new Error(`git ${args[0]}: ${r.err.trim().slice(-300) || 'too much output'}`)
  return r.out
}

export class Box {
  static async open({ cfg = boxConfig(), minutes = 60, signal } = {}) {
    signal?.throwIfAborted()
    await sweep(cfg).catch(() => {})
    const tag = await image(cfg), b = new Box(), t = (size, uid = 10001) => `rw,exec,nosuid,nodev,size=${size},uid=${uid},gid=${uid},mode=0755`
    Object.assign(b, { cfg, signal, name: `trippy-${randomUUID().slice(0, 13)}`, mode: OFFLINE, runs: 0, queue: Promise.resolve() })
    live.set(b.name, cfg.docker)
    const a = ['run', '-d', '--rm', '--init', '--pull', 'never', '--name', b.name, '--label', `${LABEL}=${process.pid}`, '--label', `${LABEL}.host=${os.hostname()}`,
      '--network', 'none', '--read-only', '--cap-drop', 'ALL', '--security-opt', 'no-new-privileges', '--log-driver', 'none', '--hostname', 'box',
      // The first process is another user, so nothing the project starts can stop the box or outlive a clean-up.
      '--user', '10002:10002', '--memory', cfg.memory, '--memory-swap', cfg.memory, '--cpus', cfg.cpus, '--pids-limit', cfg.pids, '--shm-size', '256m', '--ulimit', 'core=0',
      '--tmpfs', `/work:${t(cfg.disk)}`, '--tmpfs', `/home/box:${t(cfg.disk)}`, '--tmpfs', `/tmp:${t('1g')}`, '--tmpfs', `/out:${t('64m')}`]
    if (cfg.runtime) a.push('--runtime', cfg.runtime)
    try {
      const r = await sh(cfg.docker, [...a, tag, 'sleep', String(Math.ceil(minutes * 60) + 300)], { env: dockerEnv(), ms: 120e3 })
      if (r.code) throw new Error(`The box did not start: ${r.err.trim().slice(-400)}`)
      signal?.throwIfAborted()
      b.stop = () => { b.close() }
      signal?.addEventListener('abort', b.stop, { once: true })
      return b
    } catch (e) { await b.close(); throw e }
  }

  async close() {
    if (!live.has(this.name)) return this.closing
    this.signal?.removeEventListener('abort', this.stop)
    return this.closing ??= sh(this.cfg.docker, ['rm', '-f', this.name], { env: dockerEnv(), ms: 60e3 }).then(() => { live.delete(this.name) }, () => {})
  }

  // One at a time: clearing up after a command kills everything the box user is running.
  turn(f) { const p = this.queue.then(() => { this.signal?.throwIfAborted(); return f() }); this.queue = p.catch(() => {}); return p }
  args(env = {}) { return ['exec', '-i', '-u', USER, ...Object.entries({ ...COMMON, ...this.mode, ...env }).flatMap(([k, v]) => ['-e', `${k}=${v}`]), this.name] }
  async raw(cmd, { input, seconds = 120, env, max } = {}) {
    const r = await sh(this.cfg.docker, [...this.args(env), ...cmd], { input, env: dockerEnv(), ms: (seconds + 20) * 1000, max }).catch(e => { this.signal?.throwIfAborted(); throw e })
    this.signal?.throwIfAborted()
    return r
  }

  /** A shell command in the project, as the box user, with a time limit. What it leaves running is stopped. */
  run(command, { seconds = 120, cwd = REPO, env } = {}) {
    return this.turn(async () => {
      const file = `/out/run-${++this.runs}.txt`
      // Straight to a file, not through a pipe: a server left in the background would hold a pipe open for ever.
      const r = await this.raw(['bash', '-c', `cd "$4" || exit 9; [ "$(du -sm /out | cut -f1)" -gt 32 ] && rm -f /out/*; s=$(date +%s%N); timeout -k 3 "$1" bash -c "$2" >"$3" 2>&1 </dev/null; c=$?; e=$(date +%s%N); [ "$5" ] && kill -9 -1 2>/dev/null; echo "$c $(( (e-s)/1000000 ))"; cat "$3"`,
        '_', String(seconds), command, file, cwd, this.mode === OFFLINE ? 'clear' : ''], { seconds, env })
      const s = r.out.toString('utf8'), nl = s.indexOf('\n'), [code, ms] = s.slice(0, nl).split(' ').map(Number)
      if (r.late || nl < 0 || Number.isNaN(code)) throw new Error(`The box stopped answering: ${r.err.trim().slice(-200) || 'out of memory or time'}`)
      return { code, seconds: ms / 1000, late: code === 124 || (code === 137 && ms >= seconds * 1000), out: clean(s.slice(nl + 1)), file }
    })
  }
  /** Runs a git command in the box's own copy. */
  async git(args, opt = {}) {
    const r = await this.turn(() => this.raw(['git', '-c', 'core.hooksPath=/dev/null', '-c', 'user.name=box', '-c', 'user.email=box@localhost', '-C', REPO, ...args], { seconds: 180, ...opt }))
    if (r.code !== 0 && !opt.any) throw new Error(`git ${args[0]} in the box: ${r.err.trim().slice(-300)}`)
    return opt.raw ? r : r.out.toString('utf8')
  }
  /** One of the file tools in box/tools.mjs. */
  async tool(name, args) {
    const r = await this.turn(() => this.raw(['node', '/opt/box/tools.mjs', name], { input: JSON.stringify(args), seconds: 60 }))
    try { return JSON.parse(r.out.toString('utf8')) } catch { return { ok: false, out: `The box did not answer. ${r.err.trim().slice(-200)}` } }
  }
  async put(root, files) {
    const r = await this.tool('unpack', { root, files: Object.fromEntries(Object.entries(files).map(([k, v]) => [k, Buffer.from(v).toString('base64')])) })
    if (!r.ok) throw new Error(r.out)
  }

  /** Runs `f` while the box can read package registries. Only for before the code is in it. */
  async online(f) {
    if (this.loaded) throw new Error('The code is in the box, so it stays closed.')
    const { cfg } = this, m = mirror(cfg)
    this.mode = ONLINE
    const p = spawn(cfg.docker, [...this.args(), 'node', '/opt/box/relay.mjs', 'listen', String(PORT)], { env: dockerEnv(), stdio: ['pipe', 'pipe', 'pipe'] })
    try {
      await new Promise((ok, no) => { p.stderr.on('data', d => { if (/ready/.test(d)) ok() }); p.on('close', () => no(new Error('The way to the registries did not open.'))); p.on('error', no) })
      new Mux(p.stdout, p.stdin, s => m.server.emit('connection', s))
      return await f(m.seen)
    } finally {
      this.mode = OFFLINE
      p.kill('SIGKILL'); m.close()
      if (!this.signal?.aborted) await this.turn(() => this.raw(['bash', '-c', 'kill -9 -1']))   // the relay, and anything an install script left waiting
    }
  }

  /** Puts the project at `base` in the box, as git objects. The host checks nothing out, so none of its files or filters run here. */
  async load(dir, base) {
    const tree = (await git(dir, ['rev-parse', `${base}^{tree}`])).toString().trim()
    const names = (await git(dir, ['rev-list', '--objects', tree], { max: 1 << 28 })).toString().split('\n').map(l => l.slice(0, 40)).join('\n')
    const pack = await git(dir, ['pack-objects', '--stdout', '-q'], { input: names, max: 2 ** 31 })
    this.loaded = true
    await this.turn(() => this.raw(['mkdir', '-p', REPO]))
    await this.git(['init', '-q', '-b', 'main'])
    await this.git(['index-pack', '--stdin'], { input: pack, seconds: 600 })
    this.head = (await this.git(['commit-tree', tree, '-m', 'The project before the fix'])).trim()
    await this.git(['update-ref', 'HEAD', this.head])
    await this.git(['reset', '-q', '--hard'], { seconds: 600 })
    await this.git(['config', 'core.fileMode', 'true'])
  }

  /** Whatever setup or a test run left behind is not part of the fix: tracked files go back, new ones are ignored from here on. */
  async settle() {
    await this.git(['checkout', '-q', '-f', 'HEAD', '--', '.'], { any: true })
    const left = (await this.git(['ls-files', '-o', '--exclude-standard', '--directory', '-z'])).split('\0').filter(Boolean)
    if (left.length) await this.turn(() => this.raw(['bash', '-c', `cat >> ${REPO}/.git/info/exclude`], { input: left.slice(0, 5000).map(f => '/' + f.replace(/[\\*?[\]!# ]/g, '\\$&')).join('\n') + '\n' }))
  }

  /** The project as it stands now, as a git tree. */
  async tree() {
    await this.git(['add', '-A'])
    const t = (await this.git(['write-tree'])).trim()
    await this.git(['reset', '-q'])
    return t
  }
  /** Makes the project's files exactly those of `tree`. Ignored files (installed packages, builds) stay. */
  async restore(tree) { await this.git(['add', '-A']); await this.git(['read-tree', '--reset', '-u', tree]); await this.git(['reset', '-q']) }

  /** The change from `base` to `tree`, worked out on the host from the git objects alone. Nothing the box says about it is trusted. */
  async patch(dir, base, tree) {
    if (!/^[0-9a-f]{40}$/.test(tree)) throw new Error('The box gave no tree.')
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'trippy-patch-'))
    try {
      const c = (await this.git(['commit-tree', tree, '-p', this.head, '-m', 'fix'])).trim()
      // Without the base's files, but with the box's own "before" commit: the host does not have that one, and --strict wants every parent.
      const r = await this.git(['pack-objects', '--revs', '--stdout', '-q'], { input: `${c}\n^${this.head}^{tree}\n`, raw: true, max: 32e6 })
      if (r.code || !r.full) throw new Error('The change is too big.')
      await git(tmp, ['init', '-q', '--bare', '.'])
      const objects = path.resolve(dir, (await git(dir, ['rev-parse', '--git-path', 'objects'])).toString().trim())
      fs.writeFileSync(path.join(tmp, 'objects/info/alternates'), objects + '\n')
      const empty = (await git(tmp, ['hash-object', '-w', '-t', 'tree', '--stdin'], { input: '' })).toString().trim()
      await git(tmp, ['index-pack', '--stdin', '--strict'], { input: r.out })
      const diff = (...a) => git(tmp, ['-c', `attr.tree=${empty}`, 'diff', '--no-renames', '--no-ext-diff', '--no-textconv', '--no-color', ...a, base, tree], { max: 32e6 })
      const raw = (await diff('--raw', '-z', '--no-abbrev')).toString().split('\0').filter(Boolean), changes = []
      for (let i = 0; i + 1 < raw.length; i += 2) {
        const [from, mode, , id, status] = raw[i].slice(1).split(' ')
        const link = mode === '120000' ? (await git(tmp, ['cat-file', 'blob', id])).toString() : null
        changes.push({ path: raw[i + 1], from, mode, status, link })
      }
      return { files: changes.map(x => x.path), changes, diff: (await diff('--binary')).toString('utf8') }
    } finally { fs.rmSync(tmp, { recursive: true, force: true }) }
  }
}

/** Colours and progress bars out: they cost tokens and say nothing. */
export const clean = s => s.replace(/\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07]*\x07|\x1b[()][A-B0]/g, '').replace(/[^\n]*\r(?!\n)/g, '').replaceAll('\r\n', '\n')
