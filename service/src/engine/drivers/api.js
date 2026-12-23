// The loop on the Claude API, which is what the service runs. History only ever grows: that keeps the cache warm,
// and the model refuses its own earlier thinking if anything before it was edited.
import Anthropic from '@anthropic-ai/sdk'
import { Limit, price } from '../ledger.js'

const FALLBACK = 'server-side-fallback-2026-07-01', MAX = 128000, MIN = 4000, TURNS = 250
// What a declined request may be answered by; the dearest of them is what the limit has to allow for.
const dearest = model => Math.max(price(model)[1], price('claude-opus-4-8')[1])

export function open({ system, tools, call, model, effort, ledger, step, signal, onText = () => {}, slow = false, apiKey, baseURL }) {
  const client = new Anthropic({ ...(apiKey && { apiKey }), ...(baseURL && { baseURL }), maxRetries: 4 })
  const cache = { type: 'ephemeral', ...(slow && { ttl: '1h' }) }   // tests longer than five minutes would let the short one lapse
  const messages = [], canFall = !/haiku/.test(model)
  const base = {
    model, output_config: { effort }, cache_control: cache, system: [{ type: 'text', text: system, cache_control: cache }],
    tools: tools.map(t => ({ ...t, eager_input_streaming: true })), ...(canFall && { betas: [FALLBACK], fallbacks: 'default' }),
  }
  let seen = 0, fresh = JSON.stringify([system, tools]).length   // tokens the last call had in it, and characters added since

  // The most the next answer may be, so that even the worst case stays under the limit. A declined answer can be billed twice.
  function room() {
    const twice = canFall ? 2 : 1, p = price(model), input = (seen * p[0] * 1.25 + fresh / 2 * p[0] * (slow ? 2 : 1.25)) / 1e6
    const n = Math.floor((ledger.left / twice - input) / (canFall ? dearest(model) : p[1]) * 1e6)
    // A warm cache is far cheaper than this assumes, so it only bites near the end, when it should.
    if (n < MIN) throw ledger.over()
    return Math.min(MAX, n)
  }

  async function ask() {
    for (let tries = 0; ; tries++) {
      signal?.throwIfAborted()
      const start = Date.now(), stream = client.beta.messages.stream({ ...base, max_tokens: room(), messages }, { signal })
      let last = null, chars = 0
      stream.on('streamEvent', (e, m) => { last = m; if (e.type === 'content_block_delta') chars += (e.delta.text || e.delta.partial_json || e.delta.thinking || '').length })
      try {
        const m = await stream.finalMessage()
        ledger.add(step(), m.model || model, m.usage, Date.now() - start)
        return m
      } catch (e) {
        // An answer that broke off was still paid for. Its length is only known roughly.
        if (last?.usage) ledger.add(step(), last.model || model, { ...last.usage, output_tokens: Math.max(last.usage.output_tokens || 0, Math.ceil(chars / 3)) }, Date.now() - start)
        signal?.throwIfAborted()
        if (e instanceof Anthropic.AuthenticationError || e instanceof Anthropic.PermissionDeniedError) throw new Error('The Claude API did not accept the key.')
        const again = e instanceof Anthropic.APIConnectionError || (e instanceof Anthropic.APIError ? !e.status || e.status === 429 || e.status >= 500 : true)   // the rest is a tool input that was not JSON
        if (!again || tries >= 2) throw new Error(`The Claude API failed: ${e.message.slice(0, 300)}`)
        await new Promise(r => setTimeout(r, e instanceof Anthropic.APIError ? 2000 * 4 ** tries : 0))
      }
    }
  }

  const push = (role, content) => { messages.push({ role, content }); if (role === 'user') fresh += typeof content === 'string' ? content.length : JSON.stringify(content).length }

  async function say(text) {
    push('user', text)
    let cutOff = 0
    for (let turn = 0; turn < TURNS; turn++) {
      const m = await ask(), u = m.usage
      if (m.stop_reason === 'max_tokens') {
        // It may hold half a tool call, so it is dropped whole. What it cost is already counted.
        if (++cutOff > 2) throw new Error('The answer was cut off three times.')
        push('user', 'Your last answer was longer than allowed and was thrown away, with nothing in it carried out. Go on in smaller steps.')
        continue
      }
      if (m.stop_reason === 'schema_enforcement_failed') { if (++cutOff > 2) throw new Error('The model gave no usable answer.'); continue }
      if (m.stop_reason === 'refusal') throw new Error(`The model declined to work on this${m.stop_details?.category ? ` (${m.stop_details.category})` : ''}.`)
      if (m.stop_reason === 'model_context_window_exceeded') throw new Error('The work grew too long for the model to hold.')
      const content = echo(m.content)
      push('assistant', content)
      seen = (u.input_tokens || 0) + (u.cache_read_input_tokens || 0) + (u.cache_creation_input_tokens || 0) + (u.output_tokens || 0); fresh = 0
      if (m.stop_reason === 'pause_turn') continue
      if (m.stop_reason === 'end_turn' || m.stop_reason === 'stop_sequence') return content.filter(b => b.type === 'text').map(b => b.text).join('\n')
      if (m.stop_reason !== 'tool_use') throw new Error(`The model stopped for a reason this version does not know: ${m.stop_reason}.`)
      const results = []
      for (const b of content) {
        if (b.type === 'text' && b.text.trim()) onText(b.text.trim().split('\n')[0].slice(0, 200))
        if (b.type !== 'tool_use') continue
        const r = await call(b.name, b.input)
        results.push({ type: 'tool_result', tool_use_id: b.id, content: r.out || '(nothing)', ...(!r.ok && { is_error: true }) })
      }
      push('user', results)
    }
    throw new Limit(`It took more than ${TURNS} steps.`)
  }
  return { say, close() {} }
}

/** An answer as it has to be sent back. After a hand-over to another model, the first one's thinking and tool calls stay out. */
export function echo(content) {
  const at = content.findLastIndex(b => b.type === 'fallback')
  return content.filter((b, i) => i >= at || b.type === 'text' || b.type === 'fallback')
}
