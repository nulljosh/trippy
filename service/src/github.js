// Everything that talks to GitHub: the App's own key, tokens for one project at a time, sign-in, the API, and git.
import { createHash, createSign } from 'node:crypto'
import { spawn } from 'node:child_process'
import { tmpdir } from 'node:os'
import { clean, random } from './config.js'

export class GitHubError extends Error {
  constructor(status, message) { super(clean(`GitHub said ${status}: ${message}`)); this.status = status }
}

// What each step may do, and nothing more. GitHub refuses anything outside this, whatever the code later tries.
export const MAY = {
  clone: { contents: 'read' },
  read: { contents: 'read', issues: 'read', pull_requests: 'read', checks: 'read', actions: 'read', statuses: 'read' },
  write: { contents: 'write', pull_requests: 'write' },
  rerun: { actions: 'write' },
}

export function createGitHub(config, { fetch = globalThis.fetch, now = () => new Date() } = {}) {
  const g = config.github, cache = new Map()

  async function call(auth, method, path, body, { base = g.api, accept = 'application/vnd.github+json' } = {}) {
    for (let go = 0; ; go++) {
      let r
      try {
        r = await fetch(base + path, {
          method, signal: AbortSignal.timeout(30_000), body: body === undefined ? undefined : JSON.stringify(body),
          headers: { accept, 'user-agent': 'trippy', 'x-github-api-version': '2022-11-28', ...(auth && { authorization: `Bearer ${auth}` }), ...(body !== undefined && { 'content-type': 'application/json' }) },
        })
      } catch (e) { if (method === 'GET' && go < 1) continue; throw new GitHubError(0, `no answer (${e.cause?.code || e.name})`) }
      if (r.status >= 500 && method === 'GET' && go < 1) continue
      const text = await r.text()
      const data = accept.endsWith('diff') && r.ok ? text : text ? (() => { try { return JSON.parse(text) } catch { return {} } })() : null
      if (!r.ok) throw new GitHubError(r.status, data?.message || 'no reason given')
      return data
    }
  }
  /** Every page of a list, up to a sane number of them. */
  async function pages(auth, path, pick = x => x, most = 10) {
    const out = []
    for (let page = 1; page <= most; page++) {
      const list = pick(await call(auth, 'GET', `${path}${path.includes('?') ? '&' : '?'}per_page=100&page=${page}`))
      out.push(...list)
      if (list.length < 100) break
    }
    return out
  }

  /** The App proves who it is with a short-lived note signed by its private key. */
  function appJwt() {
    const t = Math.floor(Date.now() / 1000), b = o => Buffer.from(JSON.stringify(o)).toString('base64url')
    const head = b({ alg: 'RS256', typ: 'JWT' }) + '.' + b({ iat: t - 60, exp: t + 480, iss: String(g.appId) })
    return head + '.' + createSign('RSA-SHA256').update(head).sign(g.privateKey, 'base64url')
  }
  /** A new token for one project with the named permissions. Lives an hour at most; `drop` ends it sooner. */
  async function mint(project, may) {
    const t = await call(appJwt(), 'POST', `/app/installations/${project.install}/access_tokens`, { repository_ids: [project.github_id], permissions: may })
    return { token: t.token, until: Date.parse(t.expires_at) }
  }
  const drop = token => call(token, 'DELETE', '/installation/token').catch(() => {})
  /** For API calls only. git gets its own token every time. */
  async function token(project, may) {
    const k = [project.install, project.github_id, JSON.stringify(may)].join(), had = cache.get(k)
    if (had && had.until - Date.now() > 5 * 60_000) return had.token
    const t = await mint(project, may)
    if (cache.size > 500) cache.clear()
    cache.set(k, t)
    return t.token
  }
  const get = async (p, path, o) => call(await token(p, MAY.read), 'GET', `/repos/${p.repo}${path}`, undefined, o)
  const list = async (p, path, pick, most) => pages(await token(p, MAY.read), `/repos/${p.repo}${path}`, pick, most)
  const write = async (p, method, path, body) => call(await token(p, MAY.write), method, `/repos/${p.repo}${path}`, body)

  return {
    web: g.web, mint, drop, now,
    // ---- a person signing in ----
    signIn() {
      const state = random(), verifier = random(48)
      const q = new URLSearchParams({ client_id: g.clientId, redirect_uri: `${config.publicUrl}/auth/github/callback`, state, code_challenge: createHash('sha256').update(verifier).digest('base64url'), code_challenge_method: 'S256' })
      return { state, verifier, url: `${g.web}/login/oauth/authorize?${q}` }
    },
    async exchange(code, verifier) {
      const t = await call(null, 'POST', '/login/oauth/access_token', { client_id: g.clientId, client_secret: g.clientSecret, code, code_verifier: verifier, redirect_uri: `${config.publicUrl}/auth/github/callback` }, { base: g.web, accept: 'application/json' })
      if (!t?.access_token) throw new GitHubError(401, t?.error || 'no token')   // GitHub answers 200 with an error inside
      return { token: t.access_token, seconds: t.expires_in }
    },
    user: t => call(t, 'GET', '/user'),
    installsOf: t => pages(t, '/user/installations', x => x.installations),
    reposOf: (t, install) => pages(t, `/user/installations/${Number(install)}/repositories`, x => x.repositories, 20),
    // ---- one project ----
    repo: async p => call(await token(p, MAY.read), 'GET', `/repositories/${p.github_id}`),   // by number, so a renamed project is still found
    issue: (p, n) => get(p, `/issues/${n}`),
    issues: async p => (await list(p, '/issues?state=open', undefined, 20)).filter(i => !i.pull_request),
    comments: (p, n) => list(p, `/issues/${n}/comments`, undefined, 3),
    pull: (p, n) => get(p, `/pulls/${n}`),
    pullFor: async (p, branch) => (await get(p, `/pulls?state=all&head=${encodeURIComponent(p.repo.split('/')[0] + ':' + branch)}`))[0],
    openPull: (p, o) => write(p, 'POST', '/pulls', o),
    closePull: (p, n) => write(p, 'PATCH', `/pulls/${n}`, { state: 'closed' }),
    mergePull: (p, n, o) => write(p, 'PUT', `/pulls/${n}/merge`, o),
    updatePull: (p, n, sha) => write(p, 'PUT', `/pulls/${n}/update-branch`, { expected_head_sha: sha }),
    dropBranch: (p, name) => write(p, 'DELETE', `/git/refs/heads/${name}`).catch(() => {}),
    behind: async (p, base, head) => (await get(p, `/compare/${encodeURIComponent(base)}...${head}`)).behind_by,
    commit: (p, ref) => get(p, `/commits/${encodeURIComponent(ref)}`),
    commitDiff: (p, sha) => get(p, `/commits/${sha}`, { accept: 'application/vnd.github.diff' }),
    commits: (p, q) => list(p, `/commits?${new URLSearchParams(q)}`, undefined, 5),
    runs: (p, sha) => list(p, `/actions/runs?head_sha=${sha}`, x => x.workflow_runs),
    attempt: (p, run, n) => get(p, `/actions/runs/${run}/attempts/${n}`),
    rerun: async (p, run) => call(await token(p, MAY.rerun), 'POST', `/repos/${p.repo}/actions/runs/${run}/rerun`, {}),
    /** Every check on a commit, the new kind and the old kind, as { name, state: 'ok' | 'red' | 'waiting' }. */
    async checks(p, sha) {
      const runs = await list(p, `/commits/${sha}/check-runs`, x => x.check_runs), old = await get(p, `/commits/${sha}/status`)
      return [
        ...runs.map(c => ({ name: c.name, state: c.status !== 'completed' ? 'waiting' : ['success', 'neutral', 'skipped'].includes(c.conclusion) ? 'ok' : 'red' })),
        ...(old.statuses || []).map(s => ({ name: s.context, state: s.state === 'success' ? 'ok' : s.state === 'pending' ? 'waiting' : 'red' })),
      ]
    },
  }
}

// ---- git ----

/**
 * git with nothing of this machine in it: no settings, no hooks, no filters, no helpers, no questions. The token reaches it through the
 * environment and is only ever given to GitHub's own address, so it is in no URL, no argument and no file.
 */
export function git(config, args, { cwd, token, input, signal, timeout = 300_000, max = 64 << 20, ok = [0] } = {}) {
  const settings = {
    'core.hooksPath': '/dev/null', 'core.fsmonitor': 'false', 'core.attributesFile': '/dev/null', 'core.quotePath': 'off', 'core.autocrlf': 'false', 'protocol.ext.allow': 'never',
    'http.followRedirects': 'false', 'submodule.recurse': 'false', 'fetch.recurseSubmodules': 'false', 'gc.auto': '0', 'init.defaultBranch': 'main', 'advice.detachedHead': 'false', 'credential.helper': '',
    ...(token && { [`credential.${new URL(config.github.web).origin}.helper`]: '!f() { test "$1" = get && echo username=x-access-token && echo "password=$TRIPPY_TOKEN"; }; f' }),
  }
  const env = {
    PATH: process.env.PATH, HOME: '/nonexistent', LANG: 'C.UTF-8', TMPDIR: tmpdir(), GIT_CONFIG_NOSYSTEM: '1', GIT_CONFIG_GLOBAL: '/dev/null', GIT_ATTR_NOSYSTEM: '1', GIT_TERMINAL_PROMPT: '0', GIT_LFS_SKIP_SMUDGE: '1',
    GIT_ALLOW_PROTOCOL: new URL(config.github.web).protocol.slice(0, -1), GIT_CONFIG_COUNT: String(Object.keys(settings).length),
    // A machine that reaches the network through a proxy needs these, and they hold nothing of ours.
    ...Object.fromEntries(['HTTPS_PROXY', 'https_proxy', 'NO_PROXY', 'no_proxy', 'SSL_CERT_FILE', 'GIT_SSL_CAINFO'].filter(k => process.env[k]).map(k => [k, process.env[k]])),
    ...(token && { TRIPPY_TOKEN: token }),
  }
  Object.entries(settings).forEach(([k, v], i) => { env[`GIT_CONFIG_KEY_${i}`] = k; env[`GIT_CONFIG_VALUE_${i}`] = v })
  return new Promise((done, fail) => {
    const p = spawn('git', args, { cwd, env, signal, timeout, killSignal: 'SIGKILL', stdio: ['pipe', 'pipe', 'pipe'] })
    const out = []; let size = 0, err = ''
    p.stdout.on('data', d => { size += d.length; if (size > max) p.kill('SIGKILL'); else out.push(d) })
    p.stderr.on('data', d => { if (err.length < 4000) err += d })
    p.stdin.on('error', () => {}); p.stdin.end(input)
    p.on('error', fail)
    p.on('close', code => ok.includes(code) ? done(Object.assign(new String(Buffer.concat(out).toString()), { code })) : fail(Object.assign(new Error(clean(`git ${args[0]} failed (${code}): ${err.trim().slice(0, 600)}`)), { code })))
  })
}
export const remote = (config, repo) => `${config.github.web}/${repo}.git`

/** The same change has the same id wherever it lands: line numbers and white space do not count, the words around it do. */
export async function patchId(config, diff) {
  if (!diff || /^(GIT binary patch|Binary files .* differ)$/m.test(diff)) return null   // git cannot tell two pictures apart this way, so never guess
  return String(await git(config, ['patch-id', '--stable'], { input: diff })).split(' ')[0].trim() || null
}

/** Paths no fix may ever carry: things that run code, hold keys, or steer an agent. Any case, any folder. Returns the reason. */
export function refuse(files) {
  for (const f of files) {
    const p = f.toLowerCase().replaceAll('\\', '/'), parts = p.split('/'), n = parts.at(-1)
    if (p.startsWith('/') || parts.includes('..') || /[\0-\x1f]/.test(p)) return `The fix writes to a path that is not in the project (${JSON.stringify(f)}).`
    if (/(^|\/)\.github\/(workflows|actions)(\/|$)/.test(p) || /^(\.gitlab-ci\.yml|\.circleci\/|\.travis\.yml|azure-pipelines\.yml|jenkinsfile|bitbucket-pipelines\.yml|\.buildkite\/)/.test(p)) return `The fix edits a CI workflow (${f}), so a person should make it.`
    if (parts.includes('.claude') || n === '.mcp.json') return `The fix edits agent settings (${f}), so a person should make it.`
    if (parts.some(x => ['.git', '.githooks', '.husky'].includes(x)) || ['.gitattributes', '.gitmodules', '.gitconfig', '.lfsconfig'].includes(n)) return `The fix edits settings that make git run things (${f}), so a person should make it.`
    if (((n === '.env' || n.startsWith('.env.') || n === '.envrc') && !['.env.example', '.env.sample', '.env.template'].includes(n)) || /\.(p8|p12|pfx|pem|key|keystore|jks|ppk|mobileprovision)$/.test(n) || /^(id_(rsa|dsa|ecdsa|ed25519)|\.netrc|\.npmrc|\.pypirc|credentials)$/.test(n)) return `The fix touches a secret (${f}).`
  }
  return null
}
