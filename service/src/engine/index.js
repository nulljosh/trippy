// One issue, from a checkout to a tested and read change. The order never varies: install (network, no code), test as it is,
// write (no network), test twice, see that the new test really catches the problem, and let someone else read it.
import path from 'node:path'
import { Box, boxConfig, git } from './box.js'
import { plan, parse, worse, trim, asRun, isTest, q, whyNot } from './project.js'
import { refuse, odd, weakened } from './guard.js'
import { Ledger, Limit } from './ledger.js'
import { READ, WRITE, hands } from './tools.js'
import * as say from './prompt.js'
import * as api from './drivers/api.js'
import * as claude from './drivers/claude.js'

export { refuse } from './guard.js'
const ROUNDS = 3
class Stuck extends Error {}

/** See the Engine section of DESIGN.md for what goes in and comes out. It does not throw: whatever goes wrong is in the result, with what it cost. */
export async function fix(task, opts = {}) {
  const o = { driver: 'api', model: 'claude-opus-5-6', effort: 'medium', maxUsd: 5, maxMinutes: 45, testMinutes: 10, onStep() {}, ...opts }
  const t0 = Date.now(), ledger = new Ledger(o.maxUsd), clock = new AbortController()
  const timer = setTimeout(() => clock.abort(new Limit(`It reached the limit of ${o.maxMinutes} minutes for one issue.`)), o.maxMinutes * 60e3)
  const signal = o.signal ? AbortSignal.any([o.signal, clock.signal]) : clock.signal
  const r = { outcome: 'failed', summary: '', why: '', files: [], diff: '', tests: { command: null, before: null, after: [], proof: false }, review: null, cost: null, seconds: 0 }
  const open = []   // what has to be shut again
  let step = 'setup'
  const at = (s, text) => { step = s; try { o.onStep(s, text) } catch {} }

  try {
    signal.throwIfAborted()
    at('setup', 'Installing the packages')
    const { box, project, before } = await prepare(task, { ...o, signal, open, onStep: at })
    r.tests.command = project.test
    if (before) r.tests.before = count(before)
    await work(box, project, before)
  } catch (e) {
    const why = signal.aborted ? (signal.reason instanceof Limit ? signal.reason.message : 'It was stopped.') : e.message
    Object.assign(r, { outcome: e instanceof Stuck && !signal.aborted ? 'stuck' : 'failed', why })
  } finally {
    clearTimeout(timer)
    for (const x of open.reverse()) await Promise.resolve(x.close()).catch(() => {})
  }
  // A change that is not for sending is not handed over, so nobody sends it by mistake.
  if (r.outcome !== 'ready' && r.outcome !== 'part') r.diff = ''
  r.cost = ledger.summary(); r.seconds = Math.round((Date.now() - t0) / 1000)
  return r

  async function talk(box, system, defs, slow) {
    const text = t => at(step, t), d = o.driver === 'claude' ? claude : api
    const c = await d.open({ system, tools: defs, call: hands(box, defs, text), model: o.model, effort: o.effort, ledger, step: () => step, signal, onText: text, slow, apiKey: o.apiKey, baseURL: o.baseURL, command: o.command })
    open.push(c)
    return c
  }

  async function work(box, project, before) {
    const test = project.test, startTree = (await box.git(['rev-parse', 'HEAD^{tree}'])).trim(), slow = before?.seconds > 200
    const run = async cmd => runTests(box, cmd, o.testMinutes * 60)
    const writer = await talk(box, say.WRITER, WRITE, slow)
    at('write', 'Reading the project')
    let msg = say.first(task, { layout: project.layout, notes: project.notes, test, before }), asked = {}, corrected = false, doubted = false

    for (let round = 0; ; round++) {
      const last = round >= ROUNDS, { summary, end, why } = say.readEnd(await writer.say(msg))
      r.summary = summary
      const tree = await box.tree()
      if (end === 'stuck') throw new Stuck(why || 'Nothing in this project can move it along.')
      if (tree === startTree) {
        if (end === 'done') {
          at('review', 'Checking that it really is done')
          const v = await read(box, say.isDone(task, why), slow)
          if (v.verdict === 'merge') return Object.assign(r, { outcome: 'done', why, review: v })
          if (doubted || last) throw new Stuck(`It looked done, but a second look says: ${v.why}`)
          doubted = true; at('write', 'A second look found something missing'); msg = say.missing(v.why); continue
        }
        if (asked.nothing) throw new Stuck(summary.slice(-300) || 'The model changed nothing.')
        asked.nothing = true; msg = say.nothing; continue
      }

      const p = await box.patch(task.dir, task.base, tree)
      Object.assign(r, { files: p.files, diff: p.diff })
      const no = refuse(p.files) || odd(p.changes)
      if (no) { if (asked.no || last) throw new Stuck(no); asked.no = true; msg = say.undo(no); continue }

      // Our own runs, not the model's word for it. The second one catches a test that only passes sometimes.
      at('test', 'Running all the tests')
      const after = []
      let bad = [], which = ''
      if (test) for (const nth of ['first', 'second']) {
        after.push(await run(test)); await box.restore(tree)
        bad = worse(before, after.at(-1))
        if (bad.length) { which = nth === 'second' ? nth : ''; break }
      }
      r.tests.after = after.map(count); r.tests.proof = false
      if (bad.length) {
        if (last) throw new Error(`Tests that passed before fail with this change: ${bad.slice(0, 5).join(', ')}.`)
        at('write', `${bad.length} test${bad.length > 1 ? 's' : ''} broke`); msg = say.broke(bad, trim(after.at(-1).text, 2000, 7000), which); continue
      }
      const shown = await prove(box, project, p, tree, after[0], run)
      r.tests.proof = shown.proof
      const code = p.files.some(f => !isTest(f) && /\.([cm]?[jt]sx?|py|go|vue|svelte)$/.test(f))
      if (!shown.proof && test && code && !asked.proof && !last) { asked.proof = true; at('write', 'Asking for a test that shows the problem'); msg = say.noProof(shown.some, shown.out); continue }
      const weak = weakened(p.diff)
      if (weak && !asked.weak && !last) { asked.weak = true; at('write', weak); msg = say.weak(weak); continue }

      at('review', 'A last reader is reading it')
      const v = await read(box, say.review(task, { diff: p.diff, tests: r.tests, proof: shown.proof, cut: p.files }), slow)
      if (v.verdict === 'hold' && v.fixable && !corrected && !last) { corrected = true; at('write', 'The last reader wants a change'); msg = say.held(v.why); continue }
      // No reader's yes covers tests that were made easier: a person looks at those.
      r.review = weak ? { verdict: 'hold', why: [weak, v.verdict === 'hold' && v.why].filter(Boolean).join(' ') } : { verdict: v.verdict, why: v.why }
      Object.assign(r, { outcome: end === 'part' ? 'part' : 'ready', why: end === 'part' ? why : '' })
      return
    }
  }

  // A new conversation each time, so it never sees what the writer thought.
  async function read(box, text, slow) {
    const c = await talk(box, say.READER, READ, slow)
    try { return say.readVerdict(await c.say(text)) } finally { c.close() }
  }
}

/** A closed box with the project in it, installed and tested as it is. Gives { box, project, before }. */
export async function prepare(task, { cfg = boxConfig(), box: over, signal, maxMinutes = 45, testMinutes = 10, open = [], onStep = () => {} } = {}) {
  cfg = { ...cfg, ...over }
  const { dir, base } = task, start = { cfg, signal, minutes: maxMinutes + 5 }
  const files = (await git(dir, ['ls-tree', '-r', '-z', '--name-only', base])).toString().split('\0').filter(Boolean)
  const read = async f => (await git(dir, ['cat-file', 'blob', `${base}:${f}`])).toString('utf8')
  // What an old setup.py asks for is only known by running it: in a box that is thrown away at once, so no copy of the code is left where the network will be.
  const probe = async () => {
    const b = await Box.open(start)
    try {
      await b.load(dir, base)
      const { out } = await b.run('python3.13 /opt/box/probe.py 2>/dev/null', { seconds: 60 })
      return JSON.parse(out.trim().split('\n').at(-1))
    } catch (e) { signal?.throwIfAborted(); throw new Stuck(`Its Python settings could not be read: ${e.message.slice(0, 200)}`) } finally { await b.close() }
  }
  const project = await plan({ files, read, probe, setup: task.setup, test: task.test })
  if (project.why) throw new Stuck(project.why)

  const box = await Box.open(start)
  open.push(box)
  if (project.online.length) {
    await box.put('/work/repo', project.manifests); await box.put('/home/box', project.home || {})
    await box.online(async seen => {
      for (const tries of project.online) {
        let r
        for (const cmd of tries) { r = await box.run(cmd, { seconds: 900 }); if (r.code === 0) break }
        if (r.code !== 0) throw new Stuck(whyNot(seen, project, r.out))
      }
    })
  }
  await box.load(dir, base)
  onStep('setup', 'Building it')
  for (const s of project.offline) {
    const r = await box.run(s.cmd || s, { seconds: 600 })
    if (r.code !== 0 && s.must) throw new Stuck(`The setup command failed: ${trim(r.out, 0, 400)}`)
  }
  await box.settle()

  let before = null
  if (project.test) {
    onStep('setup', 'Running the tests as they are')
    before = await runTests(box, project.test, testMinutes * 60)
    if (!before.ok && project.build && !task.test) {
      // Some projects test what they built. Only worth it when it helps.
      const cmd = `${project.build} && ${project.test}`, r = await runTests(box, cmd, testMinutes * 60)
      if (r.ok || r.passed > before.passed) { before = r; project.test = cmd; const only = project.only; project.only = l => { const c = only(l); return c && `${project.build} && ${c}` } }
    }
    await box.settle()
  }
  project.layout = outline(files)
  project.notes = files.filter(f => /^(\.github\/)?(claude|agents|contributing|readme|development|hacking)(\.(md|rst|txt))?$/i.test(f))
  return { box, project, before }
}

async function runTests(box, cmd, seconds) {
  const r = await box.run(asRun(cmd), { seconds })
  return { ...parse(r.out, r.code, r.late), late: r.late, seconds: Math.round(r.seconds * 10) / 10 }
}
const count = t => ({ ok: t.ok, passed: t.passed, failed: t.failed, seconds: t.seconds, ...(t.late && { late: true }) })

/** Runs the fix's tests against the code as it was. True when they fail there and pass on the new code. */
async function prove(box, project, p, tree, full, run) {
  const tests = p.changes.filter(c => isTest(c.path) && c.status !== 'D').map(c => c.path), rest = p.changes.filter(c => !isTest(c.path))
  if (!project.test || !tests.length || !rest.length) return { proof: false, some: false }
  const only = project.only(tests), cmd = only || project.test
  const now = only ? await run(only) : full
  await box.restore(tree)
  try {
    const old = rest.filter(c => c.status !== 'A').map(c => c.path), made = rest.filter(c => c.status === 'A').map(c => c.path)
    for (let i = 0; i < old.length; i += 200) await box.git(['checkout', '-q', 'HEAD', '--', ...old.slice(i, i + 200)])
    for (let i = 0; i < made.length; i += 200) await box.run(`rm -f -- ${made.slice(i, i + 200).map(q).join(' ')}`)
    const then = await run(cmd)
    return { proof: worse(now, then).length > 0, some: true, out: trim(then.text, 500, 2000) }
  } finally { await box.restore(tree) }
}

/** The project's files at a glance: enough to know where to look, short enough to send with every call. */
function outline(files) {
  if (files.length <= 120) return files.join('\n')
  for (let depth = 5; depth > 0; depth--) {
    const m = new Map()
    for (const f of files) { const s = f.split('/'), k = s.length > depth ? s.slice(0, depth).join('/') + '/' : f; m.set(k, (m.get(k) || 0) + 1) }
    if (m.size <= 120 || depth === 1) return [...m].slice(0, 200).map(([k, n]) => k.endsWith('/') ? `${k} (${n} files)` : k).join('\n')
  }
}
