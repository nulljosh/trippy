// The only way out while packages are installed: a read-only copy of the public package registries.
// The box talks plain HTTP to it over a pipe; the TLS to the real registry happens here. GET and HEAD of a package, nothing else,
// so an install script cannot send anything anywhere, and no private address can be named at all.
import http from 'node:http'
import https from 'node:https'
import tls from 'node:tls'
import fs from 'node:fs'

export const PORT = 4873, HOME = `http://127.0.0.1:${PORT}`
const NPM = 'https://registry.npmjs.org', PYPI = 'https://pypi.org', FILES = 'https://files.pythonhosted.org', GO = 'https://proxy.golang.org', SUM = 'https://sum.golang.org'

/** The real address of a path in the mirror, or null when it is not a package. */
export function route(path) {
  // No query, no odd characters and nothing long: a web address is also a way to carry data out.
  if (path.length > 500 || !/^\/[\w@.\-/!+%~]*$/.test(path) || path.includes('..') || /%(?!2f|40|2b)/i.test(path) || path.split('/').some(s => s.length > 200)) return null
  const m = /^\/(npm|pypi|files|go)\/(.+)$/.exec(path)
  if (!m) return null
  const [, where, p] = m
  if (where === 'npm') return p.startsWith('-/') ? null : `${NPM}/${p}`
  if (where === 'pypi') return /^simple\/[\w.-]+\/?$/.test(p) ? `${PYPI}/${p}` : null
  if (where === 'files') return p.startsWith('packages/') ? `${FILES}/${p}` : null
  if (p.startsWith('sumdb/')) return p.startsWith('sumdb/sum.golang.org/') ? `${SUM}/${p.slice(21)}` : null
  return /\/@(v|latest)(\/|$)/.test(p) ? `${GO}/${p}` : null
}

/** Points the addresses inside a registry's answer, or a lockfile, back at the mirror. */
export const rewrite = s => s.replaceAll(/https:\/\/registry\.(npmjs\.org|yarnpkg\.com|npmjs\.com)\//g, `${HOME}/npm/`)
  .replaceAll(`${FILES}/`, `${HOME}/files/`).replaceAll(`${PYPI}/simple`, `${HOME}/pypi/simple`)

// Node's own proxy support is newer than the oldest Node this runs on, and it is only this much.
function agent({ proxy, ca }) {
  const roots = ca ? [...tls.rootCertificates, fs.readFileSync(ca, 'utf8')] : undefined
  if (!proxy) return new https.Agent({ keepAlive: true, maxSockets: 24, ca: roots })
  const p = new URL(proxy), a = new https.Agent({ keepAlive: true, maxSockets: 24 })
  a.createConnection = (o, cb) => {
    const auth = p.username ? { 'proxy-authorization': 'Basic ' + Buffer.from(`${decodeURIComponent(p.username)}:${decodeURIComponent(p.password)}`).toString('base64') } : {}
    http.request({ host: p.hostname, port: p.port || 80, method: 'CONNECT', path: `${o.host}:443`, headers: { host: `${o.host}:443`, ...auth }, timeout: 30000 })
      .on('connect', (r, socket) => r.statusCode === 200 ? cb(null, tls.connect({ socket, servername: o.host, ca: roots })) : cb(new Error(`the proxy answered ${r.statusCode} for ${o.host}`)))
      .on('timeout', function () { this.destroy(new Error('the proxy did not answer')) }).on('error', cb).end()
  }
  return a
}

/** An http.Server that is never listened on: box.js hands it the connections that come out of the box. `seen` says what was asked and refused. */
export function mirror({ proxy, ca, maxBytes = 4e9 } = {}) {
  const via = agent({ proxy, ca }), seen = { bytes: 0, refused: [], failed: [] }
  const get = (url, req, hops = 0) => new Promise((ok, no) => {
    const headers = { 'accept-encoding': 'identity', 'user-agent': 'package-mirror' }
    for (const h of ['accept', 'range']) if (req.headers[h]) headers[h] = req.headers[h]
    https.request(url, { method: req.method, agent: via, headers, timeout: 60000 }, r => {
      if (![301, 302, 303, 307, 308].includes(r.statusCode)) return ok(r)
      r.resume()
      const to = new URL(r.headers.location, url)
      if (hops > 3 || ![NPM, PYPI, FILES, GO, SUM].includes(to.origin)) return no(new Error(`${to.host} is not a package registry`))
      get(to.href, req, hops + 1).then(ok, no)
    }).on('timeout', function () { this.destroy(new Error('the registry did not answer')) }).on('error', no).end()
  })
  const server = http.createServer(async (req, res) => {
    const refuse = (code, why) => { seen.refused.push(`${req.method} ${req.url.slice(0, 200)}`); res.writeHead(code, { connection: 'close' }); res.end(why + '\n') }
    if (req.method !== 'GET' && req.method !== 'HEAD') return refuse(405, 'This registry is read-only.')
    if (/^\/go\/sumdb\/sum\.golang\.org\/supported$/.test(req.url)) return res.end()
    const url = route(req.url)
    if (!url) return refuse(403, 'Only package registries can be read.')
    if (seen.bytes > maxBytes) return refuse(403, 'Too much was downloaded.')
    try {
      const r = await get(url, req), type = r.headers['content-type'] || ''
      if (r.statusCode >= 400) seen.failed.push(`${r.statusCode} ${req.url}`)
      const headers = {}
      for (const h of ['content-type', 'content-range', 'accept-ranges', 'etag', 'last-modified']) if (r.headers[h]) headers[h] = r.headers[h]
      if (req.method === 'GET' && /json|html/.test(type) && r.statusCode === 200) {
        const parts = []
        for await (const d of r) { parts.push(d); if ((seen.bytes += d.length) > maxBytes) throw new Error('too big') }
        const body = Buffer.from(rewrite(Buffer.concat(parts).toString('utf8')))
        res.writeHead(200, { ...headers, 'content-length': body.length }); return res.end(body)
      }
      if (r.headers['content-length']) headers['content-length'] = r.headers['content-length']
      res.writeHead(r.statusCode, headers)
      r.on('data', d => { seen.bytes += d.length }).on('error', () => res.destroy()).pipe(res)
      res.on('close', () => r.destroy())
    } catch (e) { seen.failed.push(`${e.message} ${req.url}`); if (res.headersSent) res.destroy(); else { res.writeHead(502); res.end(`${e.message}\n`) } }
  })
  // Answers of our own to "connect me through" and protocol upgrades: no.
  server.on('connect', (req, socket) => { seen.refused.push(`CONNECT ${req.url.slice(0, 200)}`); socket.end('HTTP/1.1 405 Not allowed\r\nconnection: close\r\n\r\n') })
  server.on('upgrade', (req, socket) => socket.destroy())
  return { server, seen, close: () => { server.closeAllConnections(); via.destroy() } }
}
