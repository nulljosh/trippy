// A pretend GitHub for tests and the demo. Real HTTP, real git repositories behind it, real signatures, and it says no where GitHub would.
// It has no passwords, so it only ever answers on this machine.
import { createHash, createHmac, createVerify, randomBytes, randomUUID } from 'node:crypto'
import { execFileSync, spawn } from 'node:child_process'
import { mkdirSync, mkdtempSync, rmSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { createGunzip } from 'node:zlib'

const ENV = { PATH: process.env.PATH, HOME: '/nonexistent', GIT_CONFIG_NOSYSTEM: '1', GIT_CONFIG_GLOBAL: '/dev/null' }
const esc = t => String(t ?? '').replace(/[&<>"]/g, c => `&#${c.charCodeAt(0)};`)
class No extends Error { constructor(status, message) { super(message); this.status = status } }

export class FakeGitHub {
  /** `base` is where it answers, `root` a folder for the repositories, `app` what the service was told about its App, `site` the service. */
  constructor({ base, root, app, site, permissions = { contents: 'write', pull_requests: 'write', issues: 'read', checks: 'read', statuses: 'read', actions: 'write', metadata: 'read' } }) {
    Object.assign(this, { base, root, app, site, permissions, users: [], repos: [], installs: [], tokens: new Map(), codes: new Map(), deliveries: [], sending: Promise.resolve(), working: 0, last: 1000, log: [] })
  }
  id() { return ++this.last }
  now() { return new Date().toISOString().replace(/\.\d+/, '') }

  // ---- making things ----
  user(login, name = login, type = 'User') { const u = { id: this.id(), login, name, type, avatar_url: `${this.base}/avatar/${login}.svg` }; this.users.push(u); return u }
  who(login) { return this.users.find(u => u.login === login) }
  repo(full, { files, people, private: hidden = false, ci = null }) {
    const [owner] = full.split('/'), dir = join(this.root, `${full}.git`)
    mkdirSync(dirname(dir), { recursive: true })
    execFileSync('git', ['init', '--quiet', '--bare', '-b', 'main', dir], { env: ENV })
    const r = { id: this.id(), full, dir, owner: this.who(owner), private: hidden, main: 'main', people, ci, number: 0, issues: new Map(), pulls: new Map(), checks: new Map(), runs: [], squash: true }
    for (const [k, v] of [['http.receivepack', 'true'], ['uploadpack.allowAnySHA1InWant', 'true']]) this.git(r, ['config', k, v])
    this.repos.push(r)
    this.commit(r, 'main', files, 'First version', people.owner ?? owner, { quiet: true })
    return r
  }
  issue(r, { title, body = '', by, assoc = 'NONE', comments = [] }) {
    const i = { number: ++r.number, id: this.id(), title, body, by, assoc, state: 'open', updated: this.now(), comments: [] }
    r.issues.set(i.number, i)
    for (const c of comments) this.comment(r, i.number, c, true)
    this.hook('issues', { action: 'opened', issue: this.issueOut(r, i) }, r)
    return i
  }
  comment(r, n, { by, assoc = 'NONE', body, at = this.now() }) { r.issues.get(n).comments.push({ id: this.id(), user: { login: by }, author_association: assoc, body, created_at: at, updated_at: at }) }
  edit(r, n, change) { const i = Object.assign(r.issues.get(n), change, { updated: this.now() }); this.hook('issues', { action: 'edited', issue: this.issueOut(r, i) }, r) }
  install(account, repoIds, by) {
    const i = { id: this.id(), account, repoIds, by }
    this.installs.push(i)
    this.hook('installation', { action: 'created', repositories: repoIds.map(id => ({ id })), sender: by }, null, i)
    return i
  }
  uninstall(i) { this.installs = this.installs.filter(x => x !== i); this.hook('installation', { action: 'deleted' }, null, i) }

  // ---- git ----
  git(r, args, input, env) { return execFileSync('git', ['--git-dir', r.dir, ...args], { env: { ...ENV, ...env }, input, stdio: ['pipe', 'pipe', 'pipe'], maxBuffer: 64 << 20 }).toString().trim() }
  sha(r, ref) { try { return this.git(r, ['rev-parse', '--verify', '--quiet', `${ref}^{commit}`]) } catch { return null } }
  as(login) {
    const mail = login === this.bot ? `${this.app.id}+${login}@users.noreply.github.com` : `${login}@example.com`
    return { GIT_AUTHOR_NAME: login, GIT_AUTHOR_EMAIL: mail, GIT_COMMITTER_NAME: login, GIT_COMMITTER_EMAIL: mail }
  }
  get bot() { return `${this.app.slug}[bot]` }
  /** Someone pushes: `files` maps a path to its text, or to null to remove it. */
  commit(r, branch, files, message, login, { quiet, web, from = branch } = {}) {
    const work = mkdtempSync(join(this.root, 'work-')), parent = this.sha(r, `refs/heads/${from}`), env = { ...this.as(login), GIT_INDEX_FILE: join(work, 'index') }
    if (web) Object.assign(env, { GIT_COMMITTER_NAME: 'GitHub', GIT_COMMITTER_EMAIL: 'noreply@github.com' })
    if (parent) this.git(r, ['read-tree', parent], undefined, env)
    for (const [path, text] of Object.entries(files)) {
      if (text === null) this.git(r, ['update-index', '--force-remove', path], undefined, env)
      else this.git(r, ['update-index', '--add', '--cacheinfo', `100644,${this.git(r, ['hash-object', '-w', '--stdin'], text)},${path}`], undefined, env)
    }
    const c = this.git(r, ['commit-tree', this.git(r, ['write-tree'], undefined, env), ...(parent ? ['-p', parent] : []), '-F', '-'], message, env)
    this.git(r, ['update-ref', `refs/heads/${branch}`, c])
    rmSync(work, { recursive: true })
    if (!quiet) this.moved(r, branch, parent, c, login)
    return c
  }
  /** What GitHub does when a branch moves: it tells people, updates the pull request, and starts the checks. */
  moved(r, branch, before, after, login) {
    const commits = after && this.git(r, ['log', '--reverse', '--format=%H', before ? `${before}..${after}` : after, '--max-count=20']).split('\n').filter(Boolean).map(id => {
      const names = f => this.git(r, ['diff-tree', '-r', '--root', '--no-commit-id', '--name-only', `--diff-filter=${f}`, '-m', '--first-parent', id]).split('\n').filter(Boolean)
      return { id, message: this.git(r, ['log', '-1', '--format=%B', id]), added: names('A'), modified: names('M'), removed: names('D') }
    })
    this.hook('push', { ref: `refs/heads/${branch}`, before, after, commits, sender: { login } }, r)
    for (const p of r.pulls.values()) if (p.branch === branch && p.state === 'open') { p.head = after; this.hook('pull_request', { action: 'synchronize', pull_request: this.pullOut(r, p), sender: { login } }, r) }
    if (after) this.check(r, after, branch)
  }
  /** The project's checks: `ci(sha, branch)` says 'success' or 'failure', after as long as it likes. */
  async check(r, sha, branch, again) {
    if (!r.ci) return
    const run = again ?? { id: this.id(), sha, branch, attempts: [] }, c = { id: this.id(), name: 'test', status: 'in_progress', conclusion: null }
    if (!again) r.runs.push(run)
    run.status = 'in_progress'; run.conclusion = null
    r.checks.set(sha, [c])
    this.working++
    try { run.conclusion = c.conclusion = await r.ci(sha, branch) } catch { run.conclusion = c.conclusion = 'failure' }
    run.status = c.status = 'completed'; run.attempts.push(c.conclusion)
    this.working--
    this.hook('check_suite', { action: 'completed', check_suite: { head_sha: sha, conclusion: c.conclusion } }, r)
    this.hook('workflow_run', { action: 'completed', workflow_run: this.runOut(run) }, r)
  }

  // ---- telling the service ----
  hook(event, payload, r, install = r && this.installs.find(i => i.repoIds.includes(r.id))) {
    if (!install) return
    const raw = JSON.stringify({ ...payload, installation: { id: install.id, account: install.account }, ...(r && { repository: this.repoOut(r) }) })
    return this.deliver({ id: randomUUID(), event, raw })
  }
  deliver({ id, event, raw, secret = this.app.webhookSecret }) {
    const d = { id, event, raw }
    this.deliveries.push(d)
    return this.sending = this.sending.then(async () => {
      try {
        const x = await fetch(`${this.site}/hooks/github`, { method: 'POST', body: raw, headers: { 'content-type': 'application/json', 'x-github-event': event, 'x-github-delivery': id, 'x-hub-signature-256': 'sha256=' + createHmac('sha256', secret).update(raw).digest('hex') } })
        d.status = x.status; d.answer = await x.json()
      } catch (e) { d.status = 0; d.answer = e.message }
      return d
    })
  }
  async settled() { let s; do { s = this.sending; await s; await new Promise(r => setTimeout(r, 5)) } while (s !== this.sending || this.working) }

  // ---- shapes ----
  repoOut(r, user) {
    const role = user && (r.people[user.login] ?? (r.private ? null : 'pull'))
    return { id: r.id, full_name: r.full, private: r.private, default_branch: r.main, owner: { login: r.owner.login, id: r.owner.id }, html_url: `${this.base}/${r.full}`, open_issues_count: [...r.issues.values()].filter(i => i.state === 'open').length, allow_squash_merge: r.squash, allow_merge_commit: true, archived: false,
      ...(user && { permissions: { admin: role === 'admin', push: ['admin', 'push'].includes(role), pull: Boolean(role) } }) }
  }
  issueOut(r, i) { return { id: i.id, number: i.number, title: i.title, body: i.body, state: i.state, user: { login: i.by }, author_association: i.assoc, html_url: `${this.base}/${r.full}/issues/${i.number}`, updated_at: i.updated } }
  pullOut(r, p) {
    return { number: p.number, state: p.state, merged: Boolean(p.merged), merged_at: p.merged ?? null, merge_commit_sha: p.mergeSha ?? null, draft: false, title: p.title, body: p.body, user: { login: p.by }, html_url: `${this.base}/${r.full}/pull/${p.number}`,
      head: { ref: p.branch, sha: p.head }, base: { ref: p.baseRef, sha: this.sha(r, `refs/heads/${p.baseRef}`) } }
  }
  runOut(x) { return { id: x.id, head_sha: x.sha, head_branch: x.branch, status: x.status, conclusion: x.conclusion, run_attempt: x.attempts.length + (x.status === 'completed' ? 0 : 1), name: 'CI' } }
  commitOut(r, sha) {
    const [h, parents, an, ae, cn, ce, cd, ...m] = this.git(r, ['log', '-1', '--format=%H%n%P%n%an%n%ae%n%cn%n%ce%n%cI%n%B', sha]).split('\n')
    const login = (n, mail) => mail === 'noreply@github.com' ? 'web-flow' : mail.includes('+') ? mail.split('+')[1].split('@')[0] : n
    return { sha: h, parents: parents.split(' ').filter(Boolean).map(sha => ({ sha })), author: { login: login(an, ae) }, committer: { login: login(cn, ce) }, commit: { message: m.join('\n'), committer: { date: cd }, verification: { verified: ce === 'noreply@github.com' } } }
  }

  // ---- pull requests ----
  merge(r, p, login, method = 'squash') {
    if (p.state !== 'open') throw new No(405, 'Pull Request is not mergeable')
    const main = this.sha(r, `refs/heads/${p.baseRef}`)
    let tree
    try { tree = this.git(r, ['merge-tree', '--write-tree', main, p.head]) } catch { throw new No(405, 'Pull Request has merge conflicts') }
    const env = { ...this.as(login), GIT_COMMITTER_NAME: 'GitHub', GIT_COMMITTER_EMAIL: 'noreply@github.com' }
    const text = method === 'squash' ? `${p.title} (#${p.number})\n\n${p.squash ?? this.git(r, ['log', '--format=* %B', `${main}..${p.head}`])}` : `Merge pull request #${p.number}\n\n${p.title}`
    const c = this.git(r, ['commit-tree', tree.split('\n')[0], '-p', main, ...(method === 'squash' ? [] : ['-p', p.head]), '-F', '-'], text, env)
    this.git(r, ['update-ref', `refs/heads/${p.baseRef}`, c])
    Object.assign(p, { state: 'closed', merged: this.now(), mergeSha: c })
    this.hook('pull_request', { action: 'closed', pull_request: this.pullOut(r, p), sender: { login } }, r)
    this.moved(r, p.baseRef, main, c, login)
    for (const m of (p.body + '\n' + text).matchAll(/\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?):? #(\d+)/gi)) {
      const i = r.issues.get(Number(m[1]))
      if (i?.state === 'open') { i.state = 'closed'; i.updated = this.now(); this.hook('issues', { action: 'closed', issue: this.issueOut(r, i) }, r) }
    }
    return c
  }
  close(r, p, login) { p.state = 'closed'; this.hook('pull_request', { action: 'closed', pull_request: this.pullOut(r, p), sender: { login } }, r) }
  reopen(r, p, login) { p.state = 'open'; this.hook('pull_request', { action: 'reopened', pull_request: this.pullOut(r, p), sender: { login } }, r) }
  open(r, { title, head, base, body = '' }, login) {
    const sha = this.sha(r, `refs/heads/${head}`)
    if (!sha) throw new No(422, 'Validation Failed: head is not a branch')
    if ([...r.pulls.values()].some(p => p.branch === head && p.state === 'open')) throw new No(422, 'A pull request already exists')
    const p = { number: ++r.number, title, body, branch: head, baseRef: base, head: sha, state: 'open', by: login }
    r.pulls.set(p.number, p)
    this.hook('pull_request', { action: 'opened', pull_request: this.pullOut(r, p), sender: { login } }, r)
    return p
  }
  /** What the Revert button does, and then merging it. */
  revert(r, p, login) {
    const main = this.sha(r, 'refs/heads/main'), tree = this.git(r, ['merge-tree', '--write-tree', `--merge-base=${p.mergeSha}`, main, `${p.mergeSha}^`]).split('\n')[0]
    const branch = `revert-${p.number}`, c = this.git(r, ['commit-tree', tree, '-p', main, '-F', '-'], `Revert "${p.title}"\n\nThis reverts commit ${p.mergeSha}.`, this.as(login))
    this.git(r, ['update-ref', `refs/heads/${branch}`, c])
    const q = this.open(r, { title: `Revert "${p.title}"`, head: branch, base: 'main', body: `Reverts ${r.full}#${p.number}` }, login)
    return this.merge(r, q, login)
  }

  // ---- answering ----
  listener = (req, res) => {
    if (!/^(::1|127\.|::ffff:127\.)/.test(req.socket.remoteAddress ?? '')) { res.writeHead(403); return res.end('Only on this machine.') }
    const url = new URL(req.url, this.base), path = decodeURIComponent(url.pathname.slice(new URL(this.base).pathname.replace(/\/$/, '').length))
    const parts = path.match(/^\/([\w.-]+\/[\w.-]+)\.git(\/.*)$/)
    if (parts) return this.gitHttp(req, res, parts[1], parts[2], url.search.slice(1))
    this.answer(req, url, path).then(out => {
      if (out?.go) { res.writeHead(303, { location: out.go, ...(out.cookie && { 'set-cookie': `pretend_github=${out.cookie}; Path=/; HttpOnly; SameSite=Lax` }) }); return res.end() }
      const type = out?.text === undefined ? 'application/json' : out.type, b = out?.text === undefined ? (out === null ? '' : JSON.stringify(out)) : out.text
      res.writeHead(out === null ? 204 : out?.status ?? 200, { 'content-type': type }); res.end(b)
    }).catch(e => {
      if (!e.status) console.error('pretend GitHub', e)
      res.writeHead(e.status ?? 500, { 'content-type': 'application/json' }); res.end(JSON.stringify({ message: e.status ? e.message : 'broken' }))
    })
  }

  jwt(t) {
    const [h, p, s] = t.split('.'), o = JSON.parse(Buffer.from(p ?? '', 'base64url').toString() || '{}'), now = Date.now() / 1000
    if (JSON.parse(Buffer.from(h, 'base64url')).alg !== 'RS256' || !createVerify('RSA-SHA256').update(`${h}.${p}`).verify(this.app.publicKey, s ?? '', 'base64url')) throw new No(401, 'A JSON web token could not be decoded')
    if (o.iss !== String(this.app.id) || o.iat > now || o.exp < now || o.exp - o.iat > 660) throw new No(401, 'Expiration time claim is too far in the future')
  }
  /** The token behind a request, and whether it may do this to that project. GitHub answers 404 for what a token cannot see. */
  may(auth, r, what, level) {
    const t = this.tokens.get(auth)
    if (!t || t.until < Date.now()) throw new No(401, 'Bad credentials')
    if (!t.install || !this.installs.includes(t.install) || !t.repoIds.includes(r?.id)) throw new No(404, 'Not Found')
    if (what && !(t.permissions[what] === 'write' || t.permissions[what] === level)) throw new No(403, 'Resource not accessible by integration')
    return t
  }

  async answer(req, url, path) {
    const raw = []; for await (const d of req) raw.push(d)
    const text = Buffer.concat(raw).toString(), form = req.headers['content-type']?.includes('urlencoded') ? new URLSearchParams(text) : null, body = !form && text ? JSON.parse(text) : {}
    const q = url.searchParams, method = req.method, me = this.who((req.headers.cookie ?? '').match(/pretend_github=([\w-]+)/)?.[1])
    const page = (title, html) => ({ type: 'text/html; charset=utf-8', text: `<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width"><title>${esc(title)}</title><style>body{font:16px/1.5 system-ui;max-width:52rem;margin:3rem auto;padding:0 1rem;color:#1f2328;background:#fff}button{font:inherit;padding:.5rem 1rem;margin:.25rem .25rem .25rem 0;border:1px solid #888;border-radius:6px;cursor:pointer;background:#f6f8fa;color:inherit}pre{background:#f6f8fa;padding:1rem;overflow:auto;font-size:13px}.t{color:#59636e;font-size:14px}</style><p class=t>Pretend GitHub, only on this computer</p><h1>${esc(title)}</h1>${html}` })

    // ---- pages a person sees ----
    if (path.startsWith('/avatar/')) { const n = path.slice(8, -4), hue = createHash('md5').update(n).digest()[0] * 1.4; return { type: 'image/svg+xml', text: `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 40"><rect width="40" height="40" fill="hsl(${hue} 45% 45%)"/><text x="20" y="27" font-family="sans-serif" font-size="19" fill="#fff" text-anchor="middle">${esc(n[0]?.toUpperCase())}</text></svg>` } }
    if (path === '/login/oauth/authorize') {
      if (q.get('client_id') !== this.app.clientId || q.get('redirect_uri') !== `${this.site}/auth/github/callback` || q.get('code_challenge_method') !== 'S256') throw new No(400, 'The redirect_uri is not associated with this application.')
      const u = this.who(q.get('as'))
      if (!u) return page('Sign in to Trippy', this.users.filter(u => u.type === 'User' && !u.hidden).map(u => { q.set('as', u.login); return `<form action="${this.base}/login/oauth/authorize">${[...q].map(([k, v]) => `<input type=hidden name="${esc(k)}" value="${esc(v)}">`).join('')}<button>Continue as ${esc(u.name)} (${esc(u.login)})</button></form>` }).join(''))
      const code = randomBytes(12).toString('hex')
      this.codes.set(code, { user: u, challenge: q.get('code_challenge') })
      return { go: `${q.get('redirect_uri')}?${new URLSearchParams({ code, state: q.get('state') ?? '' })}`, cookie: u.login }
    }
    if (path === '/login/oauth/access_token') {
      const c = this.codes.get(body.code)
      this.codes.delete(body.code)
      if (!c || body.client_id !== this.app.clientId || body.client_secret !== this.app.clientSecret || createHash('sha256').update(body.code_verifier ?? '').digest('base64url') !== c.challenge) return { error: 'bad_verification_code' }
      const token = 'ghu_' + randomBytes(18).toString('hex')
      this.tokens.set(token, { user: c.user, until: Date.now() + 8 * 3600_000 })
      return { access_token: token, token_type: 'bearer', expires_in: 28_800 }
    }
    if (path === `/apps/${this.app.slug}/installations/new`) {
      if (!me) throw new No(401, 'Sign in first')
      const state = (form ?? q).get('state') ?? '', can = this.repos.filter(r => r.people[me.login] === 'admin')
      if (!form) return page('Install Trippy', `<p>Which projects may Trippy work on?</p><form method=post><input type=hidden name=state value="${esc(state)}">${can.map(r => `<p><label><input type=checkbox name=repo value=${r.id} checked> ${esc(r.full)}</label></p>`).join('')}<button>Install</button></form>`)
      const picked = can.filter(r => form.getAll('repo').includes(String(r.id)))
      if (!picked.length) return page('Install Trippy', '<p>Pick at least one project, then go back.</p>')
      let i = this.installs.find(i => i.account === picked[0].owner)
      if (!i) i = this.install(picked[0].owner, picked.map(r => r.id), me)
      else {
        const was = i.repoIds; i.repoIds = picked.map(r => r.id)
        this.hook('installation_repositories', { action: 'added', repositories_added: picked.filter(r => !was.includes(r.id)).map(r => ({ id: r.id })), repositories_removed: was.filter(id => !i.repoIds.includes(id)).map(id => ({ id })) }, null, i)
      }
      await this.sending
      return { go: `${this.site}/app?${new URLSearchParams({ installation_id: i.id, setup_action: 'install', state })}` }
    }
    const seen = path.match(/^\/([\w.-]+\/[\w.-]+)(?:\/(issues|pull)\/(\d+)(?:\/(merge|close|reopen|revert))?)?$/)
    if (seen && !path.startsWith('/api/')) {
      const r = this.repos.find(r => r.full === seen[1]), here = `${this.base}/${r?.full}`
      if (!r) throw new No(404, 'Not Found')
      if (seen[2] === 'pull') {
        const p = r.pulls.get(Number(seen[3]))
        if (!p) throw new No(404, 'Not Found')
        if (seen[4] && method === 'POST') { if (!me || !['admin', 'push'].includes(r.people[me.login])) throw new No(403, 'You cannot push here'); this[seen[4]](r, p, me.login); await this.sending; return { go: `${here}/pull/${p.number}` } }
        const b = (n, t) => `<form method=post action="${here}/pull/${p.number}/${n}" style="display:inline"><button>${t}</button></form>`
        return page(`${p.title} #${p.number}`, `<p><b>${p.merged ? 'Merged' : p.state}</b> · ${esc(p.branch)} into ${p.baseRef}, by ${esc(p.by)}</p><p>${p.merged ? b('revert', 'Revert') : p.state === 'open' ? b('merge', 'Merge') + b('close', 'Close') : b('reopen', 'Reopen')}</p><pre style="white-space:pre-wrap">${esc(p.body)}</pre><pre>${esc(this.git(r, ['diff', `${this.git(r, ['merge-base', 'main', p.head])}`, p.head]))}</pre>`)
      }
      if (seen[2]) { const i = r.issues.get(Number(seen[3])); if (!i) throw new No(404, 'Not Found'); return page(`${i.title} #${i.number}`, `<p><b>${i.state}</b>, by ${esc(i.by)} (${i.assoc})</p><pre style="white-space:pre-wrap">${esc(i.body)}</pre>${i.comments.map(c => `<p><b>${esc(c.user.login)}</b>: ${esc(c.body)}</p>`).join('')}`) }
      return page(r.full, `<ul>${[...r.issues.values()].map(i => `<li><a href="${here}/issues/${i.number}">#${i.number} ${esc(i.title)}</a> (${i.state})`).join('')}</ul><ul>${[...r.pulls.values()].map(p => `<li><a href="${here}/pull/${p.number}">#${p.number} ${esc(p.title)}</a> (${p.merged ? 'merged' : p.state})`).join('')}</ul>`)
    }

    // ---- the API ----
    if (!path.startsWith('/api/')) throw new No(404, 'Not Found')
    const at = path.slice(4), auth = req.headers.authorization?.replace(/^Bearer /, '') ?? '', per = Number(q.get('per_page') ?? 30), cut = l => l.slice((Number(q.get('page') ?? 1) - 1) * per, Number(q.get('page') ?? 1) * per)
    this.log.push(`${method} ${at}`)
    let m
    if ((m = at.match(/^\/app\/installations\/(\d+)\/access_tokens$/))) {
      this.jwt(auth)
      const i = this.installs.find(i => i.id === Number(m[1])), ids = body.repository_ids ?? i?.repoIds
      if (!i) throw new No(404, 'Not Found')
      if (!ids.every(id => i.repoIds.includes(id))) throw new No(422, 'There is at least one repository that does not exist or is not accessible to the parent installation.')
      for (const [k, v] of Object.entries(body.permissions ?? {})) if (!(this.permissions[k] === 'write' || this.permissions[k] === v)) throw new No(422, `The permissions requested are not granted to this installation (${k}).`)
      const token = 'ghs_' + randomBytes(18).toString('hex'), until = Date.now() + 3600_000
      this.tokens.set(token, { install: i, repoIds: ids, permissions: { metadata: 'read', ...(body.permissions ?? this.permissions) }, until })
      return { status: 201, token, expires_at: new Date(until).toISOString() }
    }
    if (at === '/installation/token') { this.tokens.delete(auth); return null }
    if (at.startsWith('/user')) {
      const u = this.tokens.get(auth)?.user
      if (!u) throw new No(401, 'Bad credentials')
      const sees = r => !r.private || r.people[u.login], mine = this.installs.filter(i => this.repos.some(r => i.repoIds.includes(r.id) && r.people[u.login]))
      if (at === '/user') return u
      if (at === '/user/installations') return { installations: cut(mine.map(i => ({ id: i.id, account: i.account }))) }
      m = at.match(/^\/user\/installations\/(\d+)\/repositories$/)
      const i = m && mine.find(i => i.id === Number(m[1]))
      if (!i) throw new No(404, 'Not Found')
      return { repositories: cut(this.repos.filter(r => i.repoIds.includes(r.id) && sees(r)).map(r => this.repoOut(r, u))) }
    }
    if ((m = at.match(/^\/repositories\/(\d+)$/))) { const r = this.repos.find(r => r.id === Number(m[1])); this.may(auth, r); return this.repoOut(r) }
    if (!(m = at.match(/^\/repos\/([\w.-]+\/[\w.-]+)(\/.*)?$/))) throw new No(404, 'Not Found')
    const r = this.repos.find(r => r.full === m[1]), rest = m[2] ?? '', can = (what, level = 'read') => this.may(auth, r, what, level)
    const pull = n => r.pulls.get(Number(n)) ?? (() => { throw new No(404, 'Not Found') })(), sha = ref => this.sha(r, /^[0-9a-f]{40}$/.test(ref) ? ref : `refs/heads/${ref}`) ?? (() => { throw new No(422, `No commit found for SHA: ${ref}`) })()
    can()
    if (rest === '/issues') { can('issues'); return cut([...r.issues.values()].filter(i => i.state === (q.get('state') ?? 'open')).map(i => this.issueOut(r, i)).concat([...r.pulls.values()].filter(p => p.state === 'open').map(p => ({ number: p.number, pull_request: {} })))) }
    if ((m = rest.match(/^\/issues\/(\d+)(\/comments)?$/))) { can('issues'); const i = r.issues.get(Number(m[1])); if (!i) throw new No(404, 'Not Found'); return m[2] ? cut(i.comments) : this.issueOut(r, i) }
    if (rest === '/pulls' && method === 'POST') { can('pull_requests', 'write'); return { status: 201, ...this.pullOut(r, this.open(r, body, this.bot)) } }
    if (rest === '/pulls') { can('pull_requests'); return cut([...r.pulls.values()].filter(p => `${r.owner.login}:${p.branch}` === q.get('head')).map(p => this.pullOut(r, p))) }
    if ((m = rest.match(/^\/pulls\/(\d+)$/))) { can('pull_requests', method === 'GET' ? 'read' : 'write'); const p = pull(m[1]); if (method === 'PATCH' && body.state === 'closed' && p.state === 'open') this.close(r, p, this.bot); return this.pullOut(r, p) }
    if ((m = rest.match(/^\/pulls\/(\d+)\/merge$/))) {
      can('contents', 'write'); const p = pull(m[1])
      if (body.sha && body.sha !== p.head) throw new No(409, 'Head branch was modified. Review and try the merge again.')
      return { merged: true, sha: this.merge(r, p, this.bot, body.merge_method) }
    }
    if ((m = rest.match(/^\/pulls\/(\d+)\/update-branch$/))) {
      can('contents', 'write'); const p = pull(m[1]), main = sha(p.baseRef), was = p.head
      if (body.expected_head_sha !== was) throw new No(422, 'expected head sha didn’t match current head ref.')
      let tree; try { tree = this.git(r, ['merge-tree', '--write-tree', was, main]).split('\n')[0] } catch { throw new No(422, 'merge conflict between base and head') }
      const c = this.git(r, ['commit-tree', tree, '-p', was, '-p', main, '-F', '-'], `Merge branch 'main' into ${p.branch}`, { ...this.as(this.bot), GIT_COMMITTER_NAME: 'GitHub', GIT_COMMITTER_EMAIL: 'noreply@github.com' })
      this.git(r, ['update-ref', `refs/heads/${p.branch}`, c]); this.moved(r, p.branch, was, c, this.bot)
      return { status: 202, message: 'Updating pull request branch.' }
    }
    if ((m = rest.match(/^\/git\/refs\/heads\/(.+)$/)) && method === 'DELETE') { can('contents', 'write'); try { this.git(r, ['update-ref', '-d', `refs/heads/${m[1]}`]) } catch {} return null }
    if ((m = rest.match(/^\/compare\/(.+)\.\.\.(\w+)$/))) { can('contents'); const [behind, ahead] = this.git(r, ['rev-list', '--left-right', '--count', `${sha(m[1])}...${sha(m[2])}`]).split(/\s+/).map(Number); return { behind_by: behind, ahead_by: ahead } }
    if (rest === '/commits') {
      can('contents')
      const f = ['since', 'until'].filter(k => q.get(k)).map(k => `--${k}=${q.get(k)}`)
      return cut(this.git(r, ['log', '--format=%H', ...f, sha(q.get('sha')), ...(q.get('path') ? ['--', q.get('path')] : [])]).split('\n').filter(Boolean).map(s => this.commitOut(r, s)))
    }
    if ((m = rest.match(/^\/commits\/(.+?)(\/check-runs|\/status)?$/))) {
      const s = sha(m[1])
      if (m[2] === '/check-runs') { can('checks'); return { check_runs: cut(r.checks.get(s) ?? []) } }
      if (m[2] === '/status') { can('statuses'); return { statuses: [] } }
      can('contents')
      return req.headers.accept?.includes('diff') ? { type: 'text/plain', text: this.git(r, ['show', '--format=', '--first-parent', '-m', s]) + '\n' } : this.commitOut(r, s)
    }
    if (rest === '/actions/runs') { can('actions'); return { workflow_runs: cut(r.runs.filter(x => x.sha === q.get('head_sha')).map(x => this.runOut(x))) } }
    if ((m = rest.match(/^\/actions\/runs\/(\d+)\/(?:attempts\/(\d+)|rerun)$/))) {
      const x = r.runs.find(x => x.id === Number(m[1]))
      if (m[2]) { can('actions'); return { conclusion: x.attempts[m[2] - 1] } }
      can('actions', 'write'); this.check(r, x.sha, x.branch, x); return { status: 201 }
    }
    throw new No(404, 'Not Found')
  }

  /** git over HTTP, through git's own server program. The token is the password, exactly as on GitHub. */
  gitHttp(req, res, full, path, query) {
    const r = this.repos.find(r => r.full === full), writes = path.endsWith('git-receive-pack') || query.includes('git-receive-pack')
    const pass = Buffer.from(req.headers.authorization?.replace(/^Basic /, '') ?? '', 'base64').toString().split(':')[1]
    this.log.push(`git ${req.method} ${path}`)
    try { if (!pass) throw new No(401, 'Authentication required'); this.may(pass, r, 'contents', writes ? 'write' : 'read') } catch (e) { res.writeHead(e.status, { 'www-authenticate': 'Basic realm="GitHub"' }); return res.end(e.message) }
    const refs = () => Object.fromEntries(this.git(r, ['for-each-ref', '--format=%(refname:short) %(objectname)', 'refs/heads']).split('\n').filter(Boolean).map(l => l.split(' '))), before = refs()
    const p = spawn('git', ['http-backend'], { env: { ...ENV, GIT_PROJECT_ROOT: this.root, GIT_HTTP_EXPORT_ALL: '1', PATH_INFO: `/${full}.git${path}`, REQUEST_METHOD: req.method, QUERY_STRING: query, CONTENT_TYPE: req.headers['content-type'] ?? '', REMOTE_USER: 'app', REMOTE_ADDR: '127.0.0.1', GIT_PROTOCOL: req.headers['git-protocol'] ?? '' } })
    p.stdin.on('error', () => {}); (req.headers['content-encoding'] === 'gzip' ? req.pipe(createGunzip()) : req).pipe(p.stdin)
    let head = Buffer.alloc(0), sent = false
    p.stdout.on('data', d => {
      if (sent) return res.write(d)
      head = Buffer.concat([head, d]); const end = head.indexOf('\r\n\r\n')
      if (end < 0) return
      const h = Object.fromEntries(head.subarray(0, end).toString().split('\r\n').map(l => [l.slice(0, l.indexOf(':')).toLowerCase(), l.slice(l.indexOf(':') + 1).trim()]))
      sent = true; res.writeHead(parseInt(h.status ?? '200'), h); res.write(head.subarray(end + 4))
    })
    p.on('close', () => {
      if (!sent) res.writeHead(500)
      if (writes && req.method === 'POST') { const after = refs(); for (const b of new Set([...Object.keys(before), ...Object.keys(after)])) if (before[b] !== after[b]) this.moved(r, b, before[b], after[b], this.bot) }
      res.end()
    })
  }
  /** A copy of the project at a commit, for running its checks for real. */
  export(r, sha) { const dir = mkdtempSync(join(this.root, 'run-')); execFileSync('tar', ['-x', '-C', dir], { input: execFileSync('git', ['--git-dir', r.dir, 'archive', sha], { env: ENV, maxBuffer: 64 << 20 }) }); return dir }
}
