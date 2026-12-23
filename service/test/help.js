// A person with a browser, and the whole service against the pretend GitHub and Stripe, on real HTTP.
import { startDemo, scripted } from '../src/demo.js'
import { createWorker } from '../src/worker.js'

export class Person {
  constructor(d, login) { Object.assign(this, { d, login, jar: {}, csrf: null }) }
  async raw(method, path, { body, headers = {}, form } = {}) {
    const url = path.startsWith('http') ? path : this.d.site + path
    const r = await fetch(url, { method, redirect: 'manual', headers: { cookie: Object.entries(this.jar).map(([k, v]) => `${k}=${v}`).join('; '), ...(form ? { 'content-type': 'application/x-www-form-urlencoded' } : {}), ...headers }, body: form ? new URLSearchParams(form).toString() : body })
    for (const c of r.headers.getSetCookie()) { const [k, v] = c.split(';')[0].split(/=(.*)/s); if (/Max-Age=0/.test(c)) delete this.jar[k]; else this.jar[k] = v }
    return r
  }
  /** Follows redirects like a browser would, and gives the last address. */
  async open(path, o) { let r = await this.raw('GET', path, o), at = path; for (let i = 0; r.status === 303 && i < 10; i++) { at = r.headers.get('location'); r = await this.raw('GET', at) } return { r, at } }
  async get(path) { const r = await this.raw('GET', path); return Object.assign(await r.json(), r.ok ? {} : { status: r.status }) }
  async post(path, body = {}, headers = {}) { const r = await this.raw('POST', path, { body: JSON.stringify(body), headers: { 'x-csrf': this.csrf, 'content-type': 'application/json', ...headers } }); const out = await r.json(); return r.ok ? out : { ...out, status: r.status } }
  async signIn(next = '/app') {
    const r = await this.raw('GET', `/auth/github?next=${encodeURIComponent(next)}`), end = await this.open(r.headers.get('location') + `&as=${this.login}`)
    const me = await this.get('/api/me')
    this.csrf = me.csrf
    return { me, ...end }
  }
  async install(...repos) {
    const page = await this.raw('GET', '/install'), url = page.headers.get('location'), state = new URL(url).searchParams.get('state')
    const r = await this.raw('POST', url, { form: [['state', state], ...repos.map(x => ['repo', String(x.id)])] })
    return this.open(r.headers.get('location'))
  }
}

/** The service with its clock in our hands and no worker running by itself. */
export async function world(o = {}) {
  let skip = 0
  const d = await startDemo({ pace: 0, ciMs: 0, worker: false, now: () => new Date(Date.now() + skip), ...o })
  const w = createWorker(d.ctx, { engine: o.engine ?? scripted(0) }); w.sweep()
  return Object.assign(d, {
    w, days(n) { skip += n * 864e5 }, person: login => new Person(d, login),
    async work(worker = w) { let n = 0; while (await worker.once()) n++; await d.settle(); return n },
    async settle() { for (let i = 0; i < 3; i++) { await d.github.settled(); await d.stripe.settled(); await new Promise(r => setTimeout(r, 30)) } },
    async sam({ on = true, limit = 10_000, card = true } = {}) {
      const sam = new Person(d, 'sam')
      await sam.signIn(); await sam.install(d.repos.tides)
      if (on) await sam.post(`/api/projects/${(await sam.get('/api/projects'))[0].id}`, { on: true })
      if (limit) await sam.post('/api/money/limit', { cents: limit })
      if (card) d.ctx.db.run('update teams set stripe_ready = 1')
      return sam
    },
    /** From an issue number to an open pull request. */
    async fixed(p, number, yes) {
      const i = (await p.get('/api/issues')).find(i => i.number === number), j = await p.post(`/api/issues/${i.id}/fix`, yes ? { yes } : {})
      await d.work()
      return p.get(`/api/jobs/${j.id}`)
    },
    row: id => d.ctx.db.get('select * from jobs where id = ?', id), charge: id => d.ctx.db.get('select * from charges where job = ?', id),
  })
}
/** An engine that gives back a fixed change without running anything. */
export const quick = ({ files = { 'NOTE.md': 'hello\n' }, ...more } = {}) => async (task, o) => {
  const names = Object.keys(files), n = task.issue.number
  return { outcome: 'ready', summary: `Fixes issue ${n}.`, why: null, files: names, review: { verdict: 'merge', why: 'Fine.' }, tests: { command: 'npm test', before: { ok: true, passed: 6, failed: 0 }, after: [{ ok: true, passed: 7, failed: 0, seconds: 1 }, { ok: true, passed: 7, failed: 0, seconds: 1 }], proof: true },
    diff: names.map(f => { const l = files[f].replaceAll('%n', n).split('\n').slice(0, -1), g = f.replaceAll('%n', n); return `diff --git a/${g} b/${g}\nnew file mode 100644\n--- /dev/null\n+++ b/${g}\n@@ -0,0 +1,${l.length} @@\n${l.map(x => '+' + x + '\n').join('')}` }).join(''),
    cost: { usd: .5, calls: [{ step: 'write', model: 'test', input: 1, cacheRead: 0, cacheWrite: 0, output: 1, usd: .5, ms: 1 }] }, seconds: 1, ...more }
}
