// Email accounts: register, sign in, forgot and reset. Nothing is stored for an address until its link is used.
import { randomBytes, scrypt, timingSafeEqual } from 'node:crypto'
import { promisify } from 'node:util'
import { log, Plain, random, sha256 } from './config.js'
import { newId } from './db.js'

const kdf = promisify(scrypt), COST = { N: 1 << 15, r: 8, p: 1, maxmem: 64 << 20 }
export async function hashPassword(password, salt = randomBytes(16)) {
  return `${salt.toString('base64url')}.${(await kdf(password, salt, 32, COST)).toString('base64url')}`
}
async function matches(password, stored) {
  const [salt, key] = (stored ?? '').split('.')
  // An unknown address costs the same work as a wrong password, so the two cannot be told apart by time.
  const got = await kdf(password, Buffer.from(salt || 'AAAAAAAAAAAAAAAAAAAAAA', 'base64url'), 32, COST), want = Buffer.from(key ?? '', 'base64url')
  return want.length === got.length && timingSafeEqual(want, got)
}

export function accountRoutes({ ctx, home, cookie, page, esc }) {
  const { db, config } = ctx, iso = (ms = 0) => new Date(+ctx.now() + ms).toISOString()
  ctx.outbox ??= []
  const tries = new Map()
  const limit = (key, most) => {
    const t = +ctx.now(), seen = (tries.get(key) ?? []).filter(x => t - x < 15 * 60_000)
    if (seen.length >= most) throw new Plain(429, 'That is a lot of tries. Wait a few minutes.')
    if (tries.size > 20_000) tries.clear()
    tries.set(key, [...seen, t])
  }

  const form = q => new URLSearchParams(q.raw?.toString() ?? '')
  const email = f => {
    const e = (f.get('email') ?? '').trim().toLowerCase()
    if (e.length > 254 || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(e)) throw new Plain(400, 'That does not look like an email address.')
    return e
  }
  const password = f => {
    const p = f.get('password') ?? ''
    if (p.length < 10 || p.length > 200) throw new Plain(400, 'A password is 10 to 200 characters.')
    return p
  }

  /** Mail goes through authmail, which dresses it in Trippy's colours. The demo keeps it in memory instead. */
  async function mail(to, type, link) {
    if (config.demo) { ctx.outbox.push({ to, type, link }); return }
    const r = await fetch(config.mail.url, { method: 'POST', headers: { 'content-type': 'application/json', 'x-internal-secret': config.mail.secret }, body: JSON.stringify({ to, type, link, dest: config.publicUrl }), signal: AbortSignal.timeout(15_000) }).catch(e => ({ ok: false, status: e.name }))
    if (!r.ok) { log('mail', type, r.status); throw new Plain(502, 'The mail did not go out. Try again in a minute.') }
  }
  const ready = () => { if (!config.demo && !config.mail.secret) throw new Plain(503, 'Email accounts are not set up here yet. Sign in with GitHub.') }
  async function link(to, kind) {
    const t = random(32)
    db.run('delete from mailtokens where expires < ? or (email = ? and kind = ?)', iso(), to, kind)
    db.insert('mailtokens', { hash: sha256(t), email: to, kind, expires: iso(3600_000) })
    await mail(to, kind, `${config.publicUrl}/${kind === 'signup' ? 'verify' : 'reset'}?t=${t}`)
  }
  const token = (t, kind) => db.get('select * from mailtokens where hash = ? and kind = ? and expires > ?', sha256(t ?? ''), kind, iso())
  const stale = () => new Plain(400, 'That link was used already or is too old. Ask for a new one.')

  function signedIn(user) {
    const secret = random(), seconds = 14 * 86_400
    db.insert('sessions', { id_hash: sha256(secret), user: user.id, team: home(user), csrf: random(24), token: null, created: iso(), expires: iso(seconds * 1000) })
    return { go: '/app', cookies: [cookie('session', secret, seconds)] }
  }

  const field = (label, name, type, auto) => `<label>${label}<input name="${name}" type="${type}" autocomplete="${auto}" required></label>`
  const mailIn = field('Email', 'email', 'email', 'email')
  const shell = (title, inner) => ({ html: page(title, `<div class="account">${inner}</div>`) })
  const post = (action, fields, button) => `<form method="post" action="${action}">${fields}<button class="btn go big">${button}</button></form>`
  const sent = () => shell('Check your mail', '<p>If that address can use it, a link is on its way. It works once.</p><p><a href="/login">Back to sign in</a></p>')

  const open = { public: true }
  return [
    ['GET', '/login', () => shell('Sign in', `${post('/login', mailIn + field('Password', 'password', 'password', 'current-password'), 'Sign in')}<p><a href="/forgot">Forgot password?</a></p><p><a href="/register">Create an account</a></p><p><a href="/auth/github">Continue with GitHub</a></p>`), open],
    ['GET', '/register', () => shell('Create an account', `${'<p class="dim">We mail you a link to choose a password.</p>' + post('/register', mailIn, 'Create account')}<p><a href="/login">I have one already</a></p>`), open],
    ['GET', '/forgot', () => shell('Forgot password', `${post('/forgot', mailIn, 'Send the link')}<p><a href="/login">Back to sign in</a></p>`), open],
    ['POST', '/register', async q => {
      const to = email(form(q))
      ready()
      limit('mail:' + to, 3)
      // Someone who has an account gets a way back in, and the page looks the same either way.
      await link(to, db.get('select 1 from users where email = ?', to) ? 'recovery' : 'signup')
      return sent()
    }, open],
    ['POST', '/forgot', q => {
      const to = email(form(q))
      ready()
      limit('mail:' + to, 3)
      // Not waited for, so the time this takes says nothing about who has an account.
      if (db.get('select 1 from users where email = ?', to)) link(to, 'recovery').catch(e => log('mail', e.message))
      return sent()
    }, open],
    ['GET', '/verify', q => {
      const t = q.query.get('t')
      if (!token(t, 'signup')) throw stale()
      return shell('Choose a password', post('/verify', `<input type="hidden" name="t" value="${esc(t)}">` + field('Password, 10 characters or more', 'password', 'password', 'new-password'), 'Create account'))
    }, open],
    ['POST', '/verify', async q => {
      const f = form(q), t = f.get('t'), hash = await hashPassword(password(f))
      const user = db.tx(() => {
        const row = token(t, 'signup')
        if (!row) throw stale()
        db.run('delete from mailtokens where email = ?', row.email)
        if (db.get('select 1 from users where email = ?', row.email)) throw stale()
        db.insert('users', { id: newId(), login: row.email, name: row.email.split('@')[0], email: row.email, password: hash, created: iso() })
        return db.get('select * from users where email = ?', row.email)
      })
      return signedIn(user)
    }, open],
    ['GET', '/reset', q => {
      const t = q.query.get('t')
      if (!token(t, 'recovery')) throw stale()
      return shell('A new password', post('/reset', `<input type="hidden" name="t" value="${esc(t)}">` + field('New password, 10 characters or more', 'password', 'password', 'new-password'), 'Save'))
    }, open],
    ['POST', '/reset', async q => {
      const f = form(q), t = f.get('t'), hash = await hashPassword(password(f))
      db.tx(() => {
        const row = token(t, 'recovery')
        if (!row) throw stale()
        db.run('delete from mailtokens where email = ?', row.email)
        db.run('update users set password = ? where email = ?', hash, row.email)
        db.run('delete from sessions where user = (select id from users where email = ?)', row.email)   // whoever had the old one is out
      })
      return shell('Password saved', '<p><a href="/login">Sign in</a></p>')
    }, open],
    ['POST', '/login', async q => {
      const f = form(q), to = email(f)
      limit('login:' + to, 8)
      const user = db.get('select * from users where email = ?', to)
      if (!await matches(f.get('password') ?? '', user?.password) || !user) throw new Plain(401, 'That email and password do not match.')
      return signedIn(user)
    }, open],
    ...(config.demo ? [['GET', '/mailbox', () => shell('Demo mailbox', ctx.outbox.map(m => `<p>${esc(m.to)}: <a href="${esc(m.link)}">${m.type === 'signup' ? 'confirm your email' : 'reset your password'}</a></p>`).reverse().join('') || '<p>Nothing yet.</p>'), open]] : []),
  ]
}
