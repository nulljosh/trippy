// What every call to the model cost, and whether the next one still fits.
// Dollars per million tokens: [input, output, cache read]. Five-minute cache writes cost 1.25 x input, one-hour writes 2 x.
export const PRICES = {
  'claude-opus-5-6': [4, 20, 0.2], 'claude-opus-5-5': [4, 20, 0.2], 'claude-opus-5': [5, 25, 0.5], 'claude-opus-4-8': [5, 25, 0.5],
  'claude-sonnet-5-6': [2, 10, 0.1], 'claude-sonnet-5-5': [2, 10, 0.1], 'claude-sonnet-5': [2, 10, 0.2],
  'claude-haiku-5-5': [0.1, 0.5, 0.01], 'claude-haiku-4-5': [1, 5, 0.1], 'claude-fable-5-2': [8, 40, 0.2], 'claude-fable-5-1': [10, 50, 0.25], 'claude-fable-5': [10, 50, 1],
}
const LONG_HAIKU = [0.5, 2.5, 0.05]   // Haiku 5.5 above 100,000 tokens of prompt
const warned = new Set()

export function price(model) {
  const p = PRICES[model] || PRICES[String(model).replace(/-\d{8}$/, '').replace(/\[.*\]$/, '')]
  if (p) return p
  // Counting an unknown model as free would switch the limit off, so it counts as the dearest one.
  if (!warned.has(model)) { warned.add(model); console.warn(`No price is known for ${model}. It is counted at the highest price in the table. Add it to src/engine/ledger.js.`) }
  return Object.values(PRICES).reduce((a, b) => b[1] > a[1] ? b : a)
}

/** The API's usage object in our words. */
export const tokens = u => {
  const long = u.cache_creation?.ephemeral_1h_input_tokens || 0, write = u.cache_creation_input_tokens || 0
  return { input: u.input_tokens || 0, cacheRead: u.cache_read_input_tokens || 0, cacheWrite: write, long: Math.min(long, write), output: u.output_tokens || 0 }
}
export function usd(model, t) {
  let p = price(model)
  if (/haiku-5-5/.test(model) && t.input + t.cacheRead + t.cacheWrite > 1e5) p = LONG_HAIKU
  return (t.input * p[0] + t.output * p[1] + t.cacheRead * p[2] + (t.cacheWrite - (t.long || 0)) * p[0] * 1.25 + (t.long || 0) * p[0] * 2) / 1e6
}

/** Thrown when a limit is reached. It ends the job as `failed`, with what it cost. */
export class Limit extends Error {}

export class Ledger {
  constructor(maxUsd = Infinity) { this.maxUsd = maxUsd; this.calls = [] }
  get usd() { return this.calls.reduce((n, c) => n + c.usd, 0) }
  get left() { return this.maxUsd - this.usd }
  /** Notes one answer. After a refusal another model may have written it, and then each model's part has its own price. */
  add(step, model, usage, ms) {
    const parts = (usage.iterations || []).some(i => i.type === 'fallback_message') ? usage.iterations.filter(i => /message/.test(i.type)) : [{ ...usage, model }]
    for (const u of parts) {
      const m = u.model || model, t = tokens(u)
      this.calls.push({ step, model: m, input: t.input, cacheRead: t.cacheRead, cacheWrite: t.cacheWrite, output: t.output, usd: round(usd(m, t)), ms })
      ms = 0
    }
  }
  over(what = 'the next call') { return new Limit(`It reached the limit of $${this.maxUsd} for one issue before ${what}.`) }
  summary() { return { usd: round(this.usd), calls: this.calls } }
}
const round = n => Math.round(n * 1e6) / 1e6
