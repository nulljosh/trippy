// The same loop run by the installed Claude Code, for the owner's own use and for measuring. It has none of its own tools
// and none of this machine's settings. One process holds one conversation, so later rounds reuse what it has read.
import { spawn } from 'node:child_process'
import net from 'node:net'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import readline from 'node:readline'
import { fileURLToPath } from 'node:url'
import { price } from '../ledger.js'

const RELAY = fileURLToPath(new URL('./mcp.js', import.meta.url))
// It needs its own sign-in, not the service's.
const OURS = /^(GITHUB_|GH_|STRIPE_|SESSION_SECRET|DATA_DIR|AWS_|BOX_|CLOUDSDK_)/

export async function open({ system, tools, call, model, effort, ledger, step, signal, onText = () => {}, command = 'claude' }) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'trippy-claude-')), sock = path.join(dir, 's')
  fs.mkdirSync(path.join(dir, 'empty'))
  const p = price(model), maxOut = Math.round(Math.min(64000, Math.max(8000, ledger.maxUsd * 0.15 / p[1] * 1e6)))
  let proc, wait = null, stop = null, reported = 0, seen = 0, noted = 0, started = 0, current = model, written, err = ''
  const fail = e => { stop ??= e; wait?.no(e); wait = null; proc?.kill('SIGKILL') }
  // Claude Code only looks at its own limit after a call. It cannot make the next one until its tools answer, so the check is here.
  const fits = () => ledger.left >= (seen * p[2] + 8000 * p[0] * 1.25 + maxOut * p[1]) / 1e6

  const server = net.createServer(c => {
    c.on('error', () => {})
    const reply = (id, result) => c.write(JSON.stringify({ jsonrpc: '2.0', id, result }) + '\n')
    readline.createInterface({ input: c }).on('line', async l => {
      let m; try { m = JSON.parse(l) } catch { return }
      if (m.id === undefined) return
      if (m.method === 'initialize') return reply(m.id, { protocolVersion: m.params.protocolVersion, capabilities: { tools: {} }, serverInfo: { name: 'box', version: '1' } })
      if (m.method === 'tools/list') return reply(m.id, { tools: tools.map(t => ({ name: t.name, description: t.description, inputSchema: t.input_schema })) })
      if (m.method === 'tools/call') {
        try {
          const r = await call(m.params.name, m.params.arguments || {})
          if (!fits()) return fail(ledger.over())
          return reply(m.id, { content: [{ type: 'text', text: r.out || '(nothing)' }], isError: !r.ok })
        } catch (e) { return fail(e) }
      }
      if (m.method === 'ping') return reply(m.id, {})
      c.write(JSON.stringify({ jsonrpc: '2.0', id: m.id, error: { code: -32601, message: 'no such method' } }) + '\n')
    })
  })
  await new Promise((ok, no) => server.on('error', no).listen(sock, ok))

  const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !OURS.test(k)))
  Object.assign(env, { MCP_TOOL_TIMEOUT: '900000', MCP_TIMEOUT: '30000', ENABLE_TOOL_SEARCH: 'false', CLAUDE_CODE_MAX_OUTPUT_TOKENS: String(maxOut), CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: '1', CLAUDE_AUTO_BACKGROUND_TASKS: 'false', DISABLE_AUTOUPDATER: '1' })
  const args = ['-p', '--restricted', '--tools', '', '--strict-mcp-config', '--mcp-config', JSON.stringify({ mcpServers: { box: { command: process.execPath, args: [RELAY, sock] } } }),
    '--allowedTools', tools.map(t => `mcp__box__${t.name}`).join(','), '--permission-mode', 'dontAsk', '--disable-slash-commands', '--no-session-persistence', '--system-prompt', system,
    '--model', model, '--effort', effort, '--input-format', 'stream-json', '--output-format', 'stream-json', '--include-partial-messages', '--verbose']
  if (Number.isFinite(ledger.maxUsd)) args.push('--max-budget-usd', String(Math.max(0.01, ledger.left).toFixed(2)))
  proc = spawn(command, args, { cwd: path.join(dir, 'empty'), env, stdio: ['pipe', 'pipe', 'pipe'] })
  proc.stdin.on('error', () => {})
  proc.stderr.on('data', d => { err = (err + d).slice(-2000) })
  proc.on('error', e => fail(new Error(e.code === 'ENOENT' ? 'Claude Code is not installed.' : e.message)))
  proc.on('close', code => fail(new Error(`Claude Code stopped (${code}). ${err.trim().slice(-300)}`)))
  const aborted = () => fail(signal.reason)
  signal?.addEventListener('abort', aborted, { once: true })

  readline.createInterface({ input: proc.stdout }).on('line', l => {
    let e; try { e = JSON.parse(l) } catch { return }
    const ev = e.type === 'stream_event' && e.event
    if (ev?.type === 'message_start') { started = Date.now(); current = ev.message.model; written = ev.message.usage?.cache_creation }
    if (ev?.type === 'message_delta' && ev.usage) {
      const u = { cache_creation: written, ...ev.usage }, had = ledger.usd
      ledger.add(step(), current, u, Date.now() - started)
      noted += ledger.usd - had
      seen = (u.input_tokens || 0) + (u.cache_read_input_tokens || 0) + (u.cache_creation_input_tokens || 0) + (u.output_tokens || 0)
    }
    if (e.type === 'assistant') for (const b of e.message.content) if (b.type === 'text' && b.text.trim()) onText(b.text.trim().split('\n')[0].slice(0, 200))
    if (e.type === 'result') {
      // Its own total also has calls it does not show, so the difference is written down too.
      const total = e.total_cost_usd || 0, rest = total - reported - noted
      if (Math.abs(rest) > 0.0005) ledger.calls.push({ step: step(), model: 'claude-code (not itemised)', input: 0, cacheRead: 0, cacheWrite: 0, output: 0, usd: Math.round(rest * 1e6) / 1e6, ms: 0 })
      reported = total; noted = 0
      const w = wait; wait = null
      if (e.is_error || e.subtype !== 'success') w?.no(/budget/.test(e.subtype) ? ledger.over() : new Error(`Claude Code: ${String(e.result || e.subtype).slice(0, 300)}`))
      else w?.ok(e.result || '')
    }
  })

  return {
    say(text) {
      if (stop) return Promise.reject(stop)
      if (!fits()) return Promise.reject(ledger.over())
      return new Promise((ok, no) => { wait = { ok, no }; proc.stdin.write(JSON.stringify({ type: 'user', message: { role: 'user', content: text } }) + '\n') })
    },
    close() {
      signal?.removeEventListener('abort', aborted)
      stop ??= new Error('closed'); proc.kill('SIGKILL'); server.close(); fs.rmSync(dir, { recursive: true, force: true })
    },
  }
}
