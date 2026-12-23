// A pretend Claude for the engine's tests: a local server that streams scripted answers, so the tests cost nothing.
import http from 'node:http'

/** `script` is a list of answers, or a function (request, n) => answer. An answer is { text, tools: [[name, input]], stop, usage, model, content, breakOff, status }. */
export async function pretend(script) {
  const seen = []
  const server = http.createServer(async (req, res) => {
    let body = ''; for await (const d of req) body += d
    const q = JSON.parse(body), n = seen.length
    seen.push({ ...q, headers: req.headers })
    const a = typeof script === 'function' ? script(q, n) : script[n]
    if (!a) { res.writeHead(400, { 'content-type': 'application/json' }); return res.end(JSON.stringify({ type: 'error', error: { type: 'invalid_request_error', message: 'the script is over' } })) }
    if (a.status) { res.writeHead(a.status, { 'content-type': 'application/json' }); return res.end(JSON.stringify({ type: 'error', error: { type: 'api_error', message: 'pretend trouble' } })) }
    const content = a.content || [...(a.text ? [{ type: 'text', text: a.text }] : []), ...(a.tools || []).map(([name, input], i) => ({ type: 'tool_use', id: `toolu_${n}_${i}`, name, input }))]
    const usage = { input_tokens: 100, cache_read_input_tokens: 1000, cache_creation_input_tokens: 200, output_tokens: 50, ...a.usage }
    res.writeHead(200, { 'content-type': 'text/event-stream' })
    const send = (type, o) => res.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...o })}\n\n`)
    send('message_start', { message: { id: `msg_${n}`, type: 'message', role: 'assistant', model: a.model || q.model, content: [], stop_reason: null, stop_sequence: null, usage: { ...usage, output_tokens: 1 } } })
    content.forEach((b, index) => {
      if (b.type === 'text') { send('content_block_start', { index, content_block: { type: 'text', text: '' } }); send('content_block_delta', { index, delta: { type: 'text_delta', text: b.text } }) }
      else if (b.type === 'tool_use') { send('content_block_start', { index, content_block: { ...b, input: {} } }); send('content_block_delta', { index, delta: { type: 'input_json_delta', partial_json: a.raw ?? JSON.stringify(b.input) } }) }
      else send('content_block_start', { index, content_block: b })
      if (!a.breakOff) send('content_block_stop', { index })
    })
    if (a.breakOff) return setTimeout(() => res.destroy(), 100)
    send('message_delta', { delta: { stop_reason: a.stop || (content.some(b => b.type === 'tool_use') ? 'tool_use' : 'end_turn'), stop_sequence: null, ...(a.details && { stop_details: a.details }) }, usage })
    send('message_stop', {}); res.end()
  })
  await new Promise(ok => server.listen(0, '127.0.0.1', ok))
  return { url: `http://127.0.0.1:${server.address().port}`, seen, close: () => { server.closeAllConnections(); server.close() } }
}
