// Every setting comes in here, once. Nothing else reads the environment.
import { createHash, createHmac, createCipheriv, createDecipheriv, hkdfSync, randomBytes, timingSafeEqual } from 'node:crypto'
import { fileURLToPath } from 'node:url'
import { join } from 'node:path'

export const ROOT = fileURLToPath(new URL('..', import.meta.url))
const local = u => ['localhost', '127.0.0.1', '[::1]'].includes(u.hostname)

export function readConfig(env = process.env) {
  const wrong = [], need = (name, why) => env[name] || (wrong.push(`${name} is missing: ${why}`), '')
  const number = (name, or) => {
    const n = env[name] === undefined || env[name] === '' ? or : Number(env[name])
    if (!Number.isFinite(n) || n < 0) wrong.push(`${name} must be a number`)
    return n
  }
  const base = (name, or) => { try { return new URL(env[name] || or).href.replace(/\/$/, '') } catch { wrong.push(`${name} is not a web address`); return or || 'http://localhost' } }
  const port = number('PORT', 8080)
  const publicUrl = base('PUBLIC_URL', `http://localhost:${port}`), url = new URL(publicUrl)
  // A sign-in cookie over plain http can be read on the way, so that is only for this machine.
  if (url.protocol !== 'https:' && !local(url)) wrong.push('PUBLIC_URL must start with https://')
  const c = {
    port, host: env.HOST || '127.0.0.1', publicUrl, origin: url.origin, https: url.protocol === 'https:',
    production: env.NODE_ENV === 'production' || url.protocol === 'https:',
    dataDir: env.DATA_DIR || join(ROOT, 'data'), webDir: join(ROOT, 'web'), scoreDir: join(ROOT, 'bench/results'),
    trustProxy: env.TRUST_PROXY === 'yes', demo: false,
    sessionSecret: need('SESSION_SECRET', 'any long random text, for example from: openssl rand -hex 32'),
    github: {
      appId: need('GITHUB_APP_ID', 'the number on the App\'s page'), slug: need('GITHUB_APP_SLUG', 'the App\'s name in its web address'),
      clientId: need('GITHUB_CLIENT_ID', 'on the App\'s page'), clientSecret: need('GITHUB_CLIENT_SECRET', 'made on the App\'s page'),
      privateKey: pem(need('GITHUB_PRIVATE_KEY', 'the .pem file GitHub gave you, as text')),
      webhookSecret: need('GITHUB_WEBHOOK_SECRET', 'the same text you typed on the App\'s page'),
      api: base('GITHUB_API', 'https://api.github.com'), web: base('GITHUB_WEB', 'https://github.com'),
    },
    stripe: { key: env.STRIPE_SECRET_KEY || '', webhookSecret: env.STRIPE_WEBHOOK_SECRET || '', api: env.STRIPE_API ? base('STRIPE_API') : '', live: env.TRIPPY_LIVE === 'yes' },
    engine: { driver: env.ENGINE_DRIVER || 'api', ...(env.ENGINE_MODEL && { model: env.ENGINE_MODEL }), ...(env.ENGINE_EFFORT && { effort: env.ENGINE_EFFORT }), maxUsd: number('JOB_MAX_USD', 4), maxMinutes: number('JOB_MAX_MINUTES', 40) },
    boxRuntime: env.BOX_RUNTIME || '',
    // price is the most one fix can cost, held against the limit until the size is known
    price: 2000, mail: { url: env.AUTHMAIL_URL || 'https://authmail.jaybulb.com/internal/mail', secret: env.AUTHMAIL_SECRET || '' }, jobsPerProject: number('JOBS_PER_PROJECT', 1),
    // Rule 11, the tries nobody pays for: pull requests open at once for a new team, the most it can grow to, fixes without a card, and unpaid model cost a month.
    freeOpen: number('FREE_OPEN', 3), maxOpen: number('MAX_OPEN', 20), noCardFixes: number('NO_CARD_FIXES', 3), freeCostUsd: number('FREE_COST_USD', 10),
    quietMs: 5 * 60_000,   // how long a commit without any checks waits before an auto-merge believes there are none
    leaseMs: 60_000,       // a worker that says nothing for this long is taken for dead
  }
  if (c.sessionSecret && c.sessionSecret.length < 32) wrong.push('SESSION_SECRET is too short: use at least 32 characters')
  if (/^(sk|rk)_live_/.test(c.stripe.key) && !c.stripe.live) wrong.push('STRIPE_SECRET_KEY is a live key, which moves real money. Use a test key, or set TRIPPY_LIVE=yes if you mean it')
  if (c.stripe.key && !c.stripe.webhookSecret) wrong.push('STRIPE_WEBHOOK_SECRET is missing: Stripe shows it when you add the webhook')
  if (wrong.length) throw new Error('Trippy cannot start:\n- ' + wrong.join('\n- '))
  return c
}

// Hosting panels often flatten the key to one line, so "\n" as two characters and base64 are fine too.
function pem(t) {
  if (!t || t.includes('\n')) return t
  return t.includes('\\n') ? t.replaceAll('\\n', '\n') : t.startsWith('-----') ? t : Buffer.from(t, 'base64').toString()
}

// ---- small tools for secrets ----
export const random = (n = 32) => randomBytes(n).toString('base64url')
export const sha256 = t => createHash('sha256').update(t).digest('hex')
export const same = (a, b) => { const x = Buffer.from(String(a ?? '')), y = Buffer.from(String(b ?? '')); return x.length === y.length && timingSafeEqual(x, y) }
export const hmac = (secret, body) => createHmac('sha256', secret).update(body).digest('hex')

const key = secret => Buffer.from(hkdfSync('sha256', secret, 'trippy', 'seal', 32))
/** Encrypts text. `what` is bound in, so a sealed sign-in token cannot be passed off as a sealed cookie. */
export function seal(secret, what, text) {
  const iv = randomBytes(12), c = createCipheriv('aes-256-gcm', key(secret), iv).setAAD(Buffer.from(what))
  return Buffer.concat([iv, c.update(text, 'utf8'), c.final(), c.getAuthTag()]).toString('base64url')
}
export function unseal(secret, what, sealed) {
  try {
    const b = Buffer.from(sealed ?? '', 'base64url'), d = createDecipheriv('aes-256-gcm', key(secret), b.subarray(0, 12), { authTagLength: 16 })
    d.setAAD(Buffer.from(what)).setAuthTag(b.subarray(-16))
    return d.update(b.subarray(12, -16), undefined, 'utf8') + d.final('utf8')
  } catch { return null }
}

/** Nothing that looks like a key gets into a log or in front of a person, whoever wrote the message. */
export const clean = t => String(t ?? '').replace(/\b(gh[a-z]_|github_pat_|v1\.|sk-ant-|sk_|rk_|whsec_)[\w.-]{6,}/g, '$1***')
  .replace(/\b(Bearer|Basic|token)\s+[\w.+/=-]{12,}/gi, '$1 ***').replace(/\/\/[^/\s@]+@/g, '//***@')
export const log = (...a) => console.log(new Date().toISOString(), ...a.map(x => clean(x instanceof Error ? x.stack || x.message : typeof x === 'object' ? JSON.stringify(x) : x)))

/** An error whose words are meant for the person. Everything else becomes "Something went wrong". */
export class Plain extends Error { constructor(status, message) { super(message); this.status = status } }
