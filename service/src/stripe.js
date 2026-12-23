// Cards and bills. Trippy never sees a card number: Stripe's own page takes it.
import Stripe from 'stripe'
import { clean, log } from './config.js'

export function createStripe(ctx) {
  const { config, db } = ctx, s = config.stripe
  if (!s.key) return null
  if (/^(sk|rk)_live_/.test(s.key) && !s.live) throw new Error('A live Stripe key needs TRIPPY_LIVE=yes')
  const at = s.api && new URL(s.api)
  const stripe = new Stripe(s.key, { maxNetworkRetries: 2, timeout: 20_000, telemetry: false, ...(at && { host: at.hostname, port: at.port || (at.protocol === 'https:' ? 443 : 80), protocol: at.protocol.slice(0, -1) }) })
  const team = id => db.get('select * from teams where id = ?', id)
  const paused = 'The last bill could not be paid, so nothing new starts. Update the card to go on.', noCard = 'There is a bill to pay and no card. Add one to go on.'
  const busy = new Set()

  async function customer(t) {
    if (t.stripe_customer) return t.stripe_customer
    const c = await stripe.customers.create({ name: t.name, metadata: { team: t.id } }, { idempotencyKey: `customer-${t.id}` })
    db.run('update teams set stripe_customer = ? where id = ? and stripe_customer is null', c.id, t.id)
    return team(t.id).stripe_customer
  }

  /** Reads the invoice from Stripe rather than trusting the order messages arrive in. */
  async function settle(bill) {
    const inv = await stripe.invoices.retrieve(bill.invoice), iso = ctx.now().toISOString()
    db.tx(() => {
      if (['paid', 'void'].includes(inv.status)) db.run(`update bills set state = 'paid', paid = coalesce(paid, ?), url = coalesce(?, url) where id = ?`, iso, inv.hosted_invoice_url, bill.id)
      else if (inv.attempted) db.run(`update bills set state = 'failed', tries = tries + 1, url = coalesce(?, url) where id = ? and state <> 'failed'`, inv.hosted_invoice_url, bill.id)
      const left = db.get(`select count(*) n from bills where team = ? and state = 'failed'`, bill.team).n, had = team(bill.team).paused
      if (left && had !== paused) { db.run('update teams set paused = ? where id = ?', paused, bill.team); db.event(bill.team, null, 'money', paused, iso) }
      if (!left && had) db.run('update teams set paused = null where id = ?', bill.team)
    })
  }

  /**
   * One invoice for one team and one month, with a line for each fix. Every step carries a key made from our own ids and is written
   * down when it is done, so stopping halfway and starting again never makes a second invoice or a second line.
   */
  async function send(billId, again) {
    if (busy.has(billId)) return
    busy.add(billId)
    try {
      let b = db.get('select * from bills where id = ?', billId), t = team(b.team)
      if (b.state !== 'new') {   // stopped halfway, or being tried again with a new card
        await settle(b); b = db.get('select * from bills where id = ?', billId)
        if (b.state === 'paid' || (b.state === 'failed' && !again)) return
        db.run(`update bills set state = 'sent' where id = ?`, b.id)
      } else {
        if (!t.stripe_ready) { if (t.paused !== noCard) db.run('update teams set paused = ? where id = ?', noCard, t.id); return }
        const charges = db.all('select c.*, p.repo, i.number, i.title from charges c join jobs j on j.id = c.job join projects p on p.id = j.project join issues i on i.id = j.issue where c.bill = ? order by c.due', b.id)
        const sum = charges.reduce((n, c) => n + c.cents, 0)
        if (!sum || sum !== b.cents) throw new Error(`bill ${b.id} does not add up: ${sum} and ${b.cents}`)
        if (!b.invoice) {
          // Stripe forgets a key after a while, so look first whether an earlier try got this far.
          const was = (await stripe.invoices.list({ customer: t.stripe_customer, limit: 100 })).data.find(i => i.metadata?.bill === b.id)
          const inv = was ?? await stripe.invoices.create({ customer: t.stripe_customer, currency: 'usd', collection_method: 'charge_automatically', auto_advance: false, pending_invoice_items_behavior: 'exclude', description: `Trippy, ${b.month}`, metadata: { bill: b.id, team: t.id } }, { idempotencyKey: `invoice-${b.id}` })
          db.run('update bills set invoice = ? where id = ?', inv.id, b.id); b.invoice = inv.id
        }
        for (const c of charges) if (!c.stripe_item) {
          const item = await stripe.invoiceItems.create({ customer: t.stripe_customer, invoice: b.invoice, amount: c.cents, currency: 'usd', description: `${c.repo} #${c.number}: ${c.title}`.slice(0, 200), metadata: { charge: c.id } }, { idempotencyKey: `item-${c.id}` })
          db.run('update charges set stripe_item = ? where id = ?', item.id, c.id)
        }
        let inv = await stripe.invoices.retrieve(b.invoice)
        // The last look before money moves: Stripe's total must be ours to the cent.
        if (inv.total !== b.cents) throw new Error(`invoice ${b.invoice} says ${inv.total} and the bill says ${b.cents}, so it was not sent`)
        if (inv.status === 'draft') inv = await stripe.invoices.finalizeInvoice(b.invoice, { auto_advance: false }, { idempotencyKey: `final-${b.id}` })
        db.tx(() => {
          db.run(`update bills set state = 'sent', url = ? where id = ?`, inv.hosted_invoice_url, b.id)
          db.run(`update charges set state = 'billed', invoiced = ? where bill = ? and state = 'due'`, ctx.now().toISOString(), b.id)
        })
      }
      b = db.get('select * from bills where id = ?', billId)
      try { await stripe.invoices.pay(b.invoice, {}, { idempotencyKey: `pay-${b.id}-${b.tries}` }) }
      catch (e) { if (e.type !== 'StripeCardError' && e.code !== 'invoice_already_paid') throw e }
      await settle(b)
    } finally { busy.delete(billId) }
  }

  return {
    send,
    /** Stripe's page for saving a card. Nothing is charged there. */
    async cardPage(t) {
      const session = await stripe.checkout.sessions.create({ mode: 'setup', currency: 'usd', customer: await customer(t), success_url: `${config.publicUrl}/app/money?card=saved`, cancel_url: `${config.publicUrl}/app/money`, client_reference_id: t.id, metadata: { team: t.id } })
      return session.url
    },
    /** Checks the signature on the raw bytes; throws when it is not Stripe. */
    read: (raw, signature) => stripe.webhooks.constructEvent(raw, signature, s.webhookSecret),
    async event(e) {
      if (e.livemode && !s.live) return
      const o = e.data.object
      if (e.type === 'checkout.session.completed' && o.mode === 'setup') {
        const t = db.get('select * from teams where stripe_customer = ?', o.customer)
        if (!t) return
        const intent = await stripe.setupIntents.retrieve(o.setup_intent)
        if (intent.status !== 'succeeded' || !intent.payment_method) return
        await stripe.customers.update(t.stripe_customer, { invoice_settings: { default_payment_method: intent.payment_method } })
        db.tx(() => {
          db.run('update teams set stripe_ready = 1, paused = case when paused = ? then null else paused end where id = ?', noCard, t.id)
          db.event(t.id, null, 'money', 'A card was added.', ctx.now().toISOString())
        })
        // A new card is a new chance for the bill that failed. Not part of answering Stripe, which would wait for it.
        for (const b of db.all(`select id from bills where team = ? and state in ('new','failed') order by month`, t.id)) send(b.id, true).catch(err => log('bill not paid after a new card', b.id, clean(err.message)))
      } else if (e.type.startsWith('invoice.')) {
        const b = db.get('select * from bills where invoice = ? and state <> ?', o.id, 'new')
        if (b) await settle(b)
      } else if (e.type === 'payment_method.detached' || e.type === 'customer.deleted') {
        const id = e.type === 'customer.deleted' ? o.id : e.data.previous_attributes?.customer
        if (id) db.run('update teams set stripe_ready = 0 where stripe_customer = ?', id)
      }
    },
  }
}
