// A pretend Stripe for tests and the demo: the few calls Trippy makes, with Stripe's own rules about keys, repeats and signatures.
import { createHash, createHmac } from 'node:crypto'

class No extends Error { constructor(status, type, message, code) { super(message); Object.assign(this, { status, type, code }) } }

export class FakeStripe {
  constructor({ base, site, key, webhookSecret }) { Object.assign(this, { base, site, key, webhookSecret, things: new Map(), keys: new Map(), events: [], sending: Promise.resolve(), n: 0, log: [] }) }
  add(kind, o) { const x = { id: `${kind}_${String(++this.n).padStart(6, '0')}`, livemode: false, ...o }; this.things.set(x.id, x); return x }
  get(id) { return this.things.get(id) ?? (() => { throw new No(404, 'invalid_request_error', `No such object: ${id}`, 'resource_missing') })() }
  all(kind) { return [...this.things.values()].filter(x => x.id.startsWith(kind + '_')) }

  tell(type, object, extra = {}) { return this.deliver(JSON.stringify({ id: `evt_${++this.n}`, object: 'event', type, livemode: false, data: { object }, ...extra })) }
  deliver(raw, secret = this.webhookSecret) {
    const t = Math.floor(Date.now() / 1000), d = { raw }
    this.events.push(d)
    return this.sending = this.sending.then(async () => {
      try { d.status = (await fetch(`${this.site}/hooks/stripe`, { method: 'POST', body: raw, headers: { 'stripe-signature': `t=${t},v1=${createHmac('sha256', secret).update(`${t}.${raw}`).digest('hex')}` } })).status } catch { d.status = 0 }
      return d
    })
  }
  async settled() { let s; do { s = this.sending; await s; await new Promise(r => setTimeout(r, 5)) } while (s !== this.sending) }

  listener = async (req, res) => {
    const raw = []; for await (const d of req) raw.push(d)
    const text = Buffer.concat(raw).toString(), url = new URL(req.url, this.base), send = (status, o) => { res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify(o)) }
    if (!url.pathname.startsWith('/v1/')) return this.page(req, res, url, new URLSearchParams(text))
    if (req.headers.authorization !== `Bearer ${this.key}`) return send(401, { error: { type: 'invalid_request_error', message: 'Invalid API Key provided' } })
    // The same key gives the same answer, errors about cards included. With other contents it is a mistake.
    const key = req.headers['idempotency-key'], print = createHash('sha256').update(req.method + url.pathname + text).digest('hex'), had = req.method === 'POST' && key && this.keys.get(key)
    if (had) return had.print === print ? send(had.status, had.out) : send(400, { error: { type: 'idempotency_error', message: 'Keys for idempotent requests can only be used with the same parameters' } })
    let status = 200, out
    this.log.push(`${req.method} ${url.pathname}`)
    try { out = this.answer(req.method, url.pathname.slice(3), nest(new URLSearchParams(text || url.search))) } catch (e) { if (!e.status) console.error('pretend Stripe', e); status = e.status ?? 500; out = { error: { type: e.type ?? 'api_error', message: e.message, code: e.code } } }
    if (req.method === 'POST' && key && status < 500) this.keys.set(key, { print, status, out })
    send(status, out)
  }

  answer(method, path, b) {
    let m
    if (path === '/customers') return this.add('cus', { ...b })
    if ((m = path.match(/^\/customers\/(\w+)$/))) return Object.assign(this.get(m[1]), b)
    if (path === '/checkout/sessions') {
      this.get(b.customer)
      const s = this.add('cs', { ...b, object: 'checkout.session', status: 'open' })
      return Object.assign(s, { url: `${this.base}/stripe/checkout/${s.id}` })
    }
    if ((m = path.match(/^\/setup_intents\/(\w+)$/))) return this.get(m[1])
    if (path === '/invoices' && method === 'GET') return { object: 'list', has_more: false, data: this.all('in').filter(i => i.customer === b.customer) }
    if (path === '/invoices') { this.get(b.customer); return this.add('in', { ...b, status: 'draft', total: 0, attempted: false, lines: [] }) }
    if (path === '/invoiceitems') {
      const i = this.get(b.invoice), x = this.add('ii', { ...b, amount: Number(b.amount) })
      if (i.status !== 'draft') throw new No(400, 'invalid_request_error', 'You can only add to a draft invoice')
      i.lines.push(x); i.total += x.amount
      return x
    }
    if ((m = path.match(/^\/invoices\/(\w+)(\/finalize|\/pay)?$/))) {
      const i = this.get(m[1])
      if (m[2] === '/finalize') Object.assign(i, { status: 'open', hosted_invoice_url: `${this.base}/stripe/invoice/${i.id}` })
      if (m[2] === '/pay') {
        if (i.status === 'paid') throw new No(400, 'invalid_request_error', 'Invoice is already paid', 'invoice_already_paid')
        const card = this.things.get(this.get(i.customer).invoice_settings?.default_payment_method)
        i.attempted = true
        if (!card || card.bad) { this.tell('invoice.payment_failed', i); throw new No(402, 'card_error', 'Your card was declined.', 'card_declined') }
        i.status = 'paid'; this.tell('invoice.paid', i)
      }
      return i
    }
    throw new No(404, 'invalid_request_error', `Unrecognized request URL (${method} ${path})`)
  }

  /** The person fills in a card on Stripe's page. */
  async saveCard(session, bad = false) {
    const s = this.get(session), card = this.add('pm', { bad })
    Object.assign(s, { status: 'complete', setup_intent: this.add('seti', { status: 'succeeded', payment_method: card.id, customer: s.customer }).id })
    await this.tell('checkout.session.completed', s)
    return s.success_url
  }
  async page(req, res, url, form) {
    const [, kind, id] = url.pathname.match(/^\/stripe\/(checkout|invoice)\/(\w+)$/) ?? []
    const x = kind && this.things.get(id)
    if (!x) { res.writeHead(404); return res.end('Not found') }
    if (req.method === 'POST' && kind === 'checkout') { res.writeHead(303, { location: await this.saveCard(id, form.get('card') === 'bad') }); return res.end() }
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' })
    res.end(`<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width"><title>Pretend Stripe</title><style>body{font:16px/1.5 system-ui;max-width:34rem;margin:3rem auto;padding:0 1rem;color:#1a1f36;background:#fff}button{font:inherit;padding:.5rem 1rem;margin:0 .25rem .25rem 0;border:1px solid #888;border-radius:6px;background:#f6f8fa;color:inherit;cursor:pointer}</style><p>Pretend Stripe, only on this computer. No real card and no real money.</p>`
      + (kind === 'invoice' ? `<h1>$${(x.total / 100).toFixed(2)}, ${x.status}</h1><ul>${x.lines.map(l => `<li>${l.description.replace(/[&<>]/g, c => `&#${c.charCodeAt(0)};`)}: $${(l.amount / 100).toFixed(2)}`).join('')}</ul>`
        : `<h1>Save a card</h1><form method=post><button name=card value=good>Use a pretend card</button> <button name=card value=bad>Use one that will be declined</button></form>`))
  }
}

/** Stripe's way of sending nested things in a form: metadata[team]=1. */
function nest(form) {
  const out = {}
  for (const [k, v] of form) { const [a, ...more] = k.split(/\[|\]\[|\]/).filter(Boolean); let o = out, at = a; for (const p of more) { o = o[at] ??= {}; at = p } o[at] = v }
  return out
}
