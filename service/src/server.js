// The web server: static pages, the API, webhooks and the clock. One process.
import { createServer } from 'node:http'
import { readFileSync, realpathSync, statSync, rmSync } from 'node:fs'
import { extname, join, sep } from 'node:path'
import { pathToFileURL } from 'node:url'
import { clean, log, Plain, readConfig, same } from './config.js'
import { openDb } from './db.js'
import { GitHubError, createGitHub } from './github.js'
import { createHooks } from './hooks.js'
import { tick } from './money.js'
import { createRoutes, page } from './routes.js'
import { createStripe } from './stripe.js'

/** Everything the parts share. The clock can be swapped, so tests can live through two weeks. */
export function createContext(config = readConfig(), { now = () => new Date(), fetch } = {}) {
  const ctx = { config, now, db: openDb(config.dataDir) }
  ctx.github = createGitHub(config, { fetch, now })
  ctx.stripe = createStripe(ctx)
  ctx.hooks = createHooks(ctx)
  return ctx
}

const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.svg': 'image/svg+xml', '.png': 'image/png', '.jpg': 'image/jpeg', '.webp': 'image/webp', '.ico': 'image/x-icon', '.json': 'application/json', '.woff2': 'font/woff2', '.txt': 'text/plain; charset=utf-8', '.webmanifest': 'application/manifest+json', '.mp4': 'video/mp4' }

export function createService(ctx) {
  const { config, db } = ctx, routes = ctx.routes = createRoutes(ctx)
  const HEAD = {
    'content-security-policy': `default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data: https://avatars.githubusercontent.com; font-src 'self'; media-src 'self'; connect-src 'self'; manifest-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'`,
    'x-content-type-options': 'nosniff', 'x-frame-options': 'DENY', 'referrer-policy': 'same-origin', 'cross-origin-opener-policy': 'same-origin', 'cross-origin-resource-policy': 'same-origin',
    'permissions-policy': 'camera=(), microphone=(), geolocation=(), payment=()', ...(config.https && { 'strict-transport-security': 'max-age=31536000' }),
  }

  // How often someone may ask, in the memory of this process. Not for accuracy, only against hammering.
  const buckets = new Map()
  function slow(key, most, perMinute) {
    const t = Date.now()
    if (buckets.size > 20_000) buckets.clear()
    const b = buckets.get(key) ?? { left: most, t }
    b.left = Math.min(most, b.left + (t - b.t) / 60_000 * perMinute); b.t = t; buckets.set(key, b)
    if (b.left < 1) throw new Plain(429, 'That is a lot at once. Wait a minute.')
    b.left--
  }
  const ip = req => (config.trustProxy && req.headers['x-forwarded-for']?.split(',').at(-1).trim()) || req.socket.remoteAddress

  async function body(req, most) {
    const parts = []; let size = 0
    if (Number(req.headers['content-length']) > most) throw new Plain(413, 'That is too much.')
    for await (const d of req) { size += d.length; if (size > most) throw new Plain(413, 'That is too much.'); parts.push(d) }
    return Buffer.concat(parts)
  }

  function send(req, res, status, type, data, more = {}) {
    const b = Buffer.from(data)
    res.writeHead(status, { 'content-type': type, 'content-length': b.length, 'cache-control': 'no-store', ...more })
    res.end(req.method === 'HEAD' ? undefined : b)
  }
  const json = (req, res, status, o, more) => send(req, res, status, 'application/json', JSON.stringify(o), more)

  function file(req, res, path) {
    const name = path === '/' ? 'index.html' : path === '/score' ? 'score.html' : path === '/app' || path.startsWith('/app/') ? 'app.html' : path.slice(1)
    let full
    try {
      if (/(^|[\\/])\.|[\0\\]/.test(name) || !TYPES[extname(name)]) throw 0
      const root = realpathSync(config.webDir)
      full = realpathSync(join(root, name))   // follows links, so a link out of the folder is caught as well
      if (!full.startsWith(root + sep) || !statSync(full).isFile()) throw 0
    } catch { return send(req, res, 404, TYPES['.html'], page('Not found', '<p>There is nothing here. <a href="/">Go to the start</a></p>')) }
    send(req, res, 200, TYPES[extname(full)], readFileSync(full), { 'cache-control': extname(full) === '.html' ? 'no-cache' : 'public, max-age=300' })
  }

  async function handle(req, res) {
    for (const [k, v] of Object.entries(HEAD)) res.setHeader(k, v)
    const url = new URL(req.url, 'http://x'), path = url.pathname, method = req.method === 'HEAD' ? 'GET' : req.method
    const q = { query: url.searchParams, cookies: Object.fromEntries((req.headers.cookie ?? '').split(/;\s*/).map(c => [c.slice(0, c.indexOf('=')), c.slice(c.indexOf('=') + 1)])), body: {} }
    const reply = out => {
      const { cookies, ...rest } = out, more = cookies ? { 'set-cookie': cookies } : {}
      if (out.stream) return out.stream(res)
      if (out.go) { res.writeHead(303, { location: out.go, 'cache-control': 'no-store', ...more }); return res.end() }
      if (out.html) return send(req, res, 200, TYPES['.html'], out.html, more)
      return json(req, res, 200, Array.isArray(out) ? out : rest, more)
    }

    if (method === 'POST' && path === '/hooks/github') {
      const [status, words] = ctx.hooks.receive(await body(req, 25 << 20), req.headers)
      return json(req, res, status, status === 200 ? { ok: words } : { error: words })
    }
    if (method === 'POST' && path === '/hooks/stripe') {
      if (!ctx.stripe) throw new Plain(404, 'Not found.')
      let e
      try { e = ctx.stripe.read(await body(req, 1 << 20), req.headers['stripe-signature'] ?? '') } catch (x) { if (x instanceof Plain) throw x; throw new Plain(401, 'That signature is not right.') }
      const id = `stripe:${e.id}`
      if (db.get('select 1 from deliveries where id = ?', id)) return json(req, res, 200, { ok: 'seen before' })
      await ctx.stripe.event(e)   // safe to run twice, so the id is written down only once it worked
      db.run('insert or ignore into deliveries(id, created) values (?, ?)', id, ctx.now().toISOString())
      return json(req, res, 200, { ok: 'ok' })
    }

    if (method === 'GET' && path === '/app' && url.searchParams.has('installation_id')) {
      slow('in:' + ip(req), 30, 20)
      const go = await routes.backFromGitHub(q, routes.session(q))
      if (go) return reply(go)
    }
    const here = routes.list.filter(r => r.match.test(path)), r = here.find(x => x.method === method)
    if (!r) {
      if (here.length || (method !== 'GET')) throw new Plain(here.length ? 405 : 404, here.length ? 'That does not work here.' : 'Not found.')
      if (path.startsWith('/api/') || path.startsWith('/hooks/') || path.startsWith('/auth/')) throw new Plain(404, 'Not found.')
      return file(req, res, path)
    }
    const { may } = r, open = ['/health', '/api/score', '/auth/github', '/auth/github/callback'].includes(path)
    if (may.slow) slow('in:' + ip(req), 30, 20)
    if (may.public) {   // signing in and out of an email account: no session yet, so the page it came from is what is checked
      if (method === 'POST') {
        if (req.headers.origin !== config.origin) throw new Plain(403, 'That came from another site.')
        slow('pw:' + ip(req), 30, 20)
        if (path === '/register' || path === '/forgot') slow('mail:' + ip(req), 8, 0.2)
        q.raw = await body(req, 8 << 10)
      }
      return reply(await r.run(q))
    }
    const s = open ? null : routes.session(q)
    if (!s && !open && !may.maybe) throw new Plain(401, 'Sign in first.')
    if (may.write || may.form) {
      const from = req.headers.origin
      if (from && from !== config.origin) throw new Plain(403, 'That came from another site.')
      if (may.write && !same(req.headers['x-csrf'], s.csrf)) throw new Plain(403, 'This page is too old. Reload it.')
      slow('write:' + s.user.id, 60, 60)
      q.raw = await body(req, 64 << 10)
      if (may.write && q.raw.length) {
        try { q.body = JSON.parse(q.raw) } catch { throw new Plain(400, 'That is not JSON.') }
        if (!q.body || typeof q.body !== 'object' || Array.isArray(q.body)) throw new Plain(400, 'That is not what this expects.')
      }
    }
    if (may.fresh) await routes.fresh(s)
    reply(await r.run(q, s, path.match(r.match)[1]))
  }

  const listener = (req, res) => handle(req, res).catch(e => {
    if (e instanceof GitHubError) { log(req.method, req.url.split('?')[0], e.message); e = new Plain(502, 'GitHub did not do that. Try again in a minute.') }
    const plain = e instanceof Plain, status = plain ? e.status : 500
    if (!plain) log(req.method, req.url.split('?')[0], e)
    if (res.headersSent) return res.end()
    const words = plain ? clean(e.message) : 'Something went wrong on our side. Try again.', path = req.url.split('?')[0]
    const form = /^\/(login|register|forgot|verify|reset)$/.test(path)
    if (form || (req.method === 'GET' && !/^\/(api|hooks|health)/.test(path))) return send(req, res, status, TYPES['.html'], page(words, form ? '<p><a href="/login">Back to sign in</a></p>' : '<p><a href="/app">Go back</a></p>'), status === 413 ? { connection: 'close' } : {})
    json(req, res, status, { error: words }, status === 413 ? { connection: 'close' } : {})
  })

  const timers = []
  const every = (ms, what, fn) => { let on = false; const go = async () => { if (on) return; on = true; try { await fn() } catch (e) { log(what, e) } on = false }; timers.push(setInterval(go, ms)); return go }
  return {
    listener,
    /** The clock. The money tick is safe to run at any time, so it runs every hour and once at the start: a night of downtime loses nothing. */
    startClock() {
      db.run(`update jobs set merging = null where state = 'open'`)   // left by a stop in the middle of a merge
      rmSync(join(config.dataDir, 'revert'), { recursive: true, force: true })
      every(60_000, 'minute', () => ctx.hooks.minute())
      every(3600_000, 'hour', () => ctx.hooks.hour())()
      every(3600_000, 'money', () => tick(ctx))()
    },
    close() { timers.forEach(clearInterval); routes.close() },
  }
}

/** Slow senders are cut off, so nobody can hold every connection open with half a request. */
export const listen = (listener, port, host) => new Promise((done, fail) => {
  const s = createServer({ headersTimeout: 15_000, requestTimeout: 60_000, maxHeaderSize: 32 << 10 }, listener)
  s.on('error', fail); s.listen(port, host, () => done(s))
})

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const ctx = createContext(), service = createService(ctx), server = await listen(service.listener, ctx.config.port, ctx.config.host)
    service.startClock()
    log(`Trippy is at ${ctx.config.publicUrl} (listening on ${ctx.config.host}:${ctx.config.port})`)
    if (!ctx.stripe) log('No Stripe key, so cards and bills are off')
    for (const s of ['SIGTERM', 'SIGINT']) process.once(s, () => { service.close(); server.close(() => process.exit(0)); server.closeAllConnections(); })
  } catch (e) { console.error(clean(e.message)); process.exit(1) }
}
