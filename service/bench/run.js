// Runs the engine over the tasks and scores each answer with the maintainers' held-back tests.
//   node bench/run.js --run <name> --split tune|test|all [--model m] [--driver claude|api] [--effort e] [--tries 1] [--jobs 2]
//                     [--max-usd 20] [--usd-each 3] [--minutes 30] [--engine path] [--pretend nothing|real|break] [id...]
// Lines go to BENCH_DATA/runs/<name>.jsonl. Run it again with the same name to go on where it stopped.
import fs from 'node:fs'
import path from 'node:path'
import { pathToFileURL } from 'node:url'
import { randomUUID } from 'node:crypto'
import { DATA, HERE, WORK, args, readTasks, readJson, writeJson, checkFile, checkout, repoDir, runTests, judge, hash, hasImage, pool } from './lib.js'
import { prepare } from './fetch.js'
import { pretend } from './pretend.js'

// Which engine was measured: a hash over its files.
export function engineHash(file) {
  const dir = path.dirname(file)
  const all = fs.readdirSync(dir, { recursive: true, withFileTypes: true }).filter(f => f.isFile()).map(f => path.join(f.parentPath, f.name)).sort()
  return hash(all.map(f => `${path.relative(dir, f)}\0${hash(fs.readFileSync(f))}`).join('\n')).slice(0, 12)
}

// The engine gets the issue and a checkout, and nothing that says it is being measured or where the answers are.
export async function askEngine(fix, t, opts) {
  const home = path.join(WORK, randomUUID())
  const dir = path.join(home, 'repo')
  const stop = new AbortController()
  const outer = () => stop.abort()
  opts.signal?.addEventListener('abort', outer)
  const timers = []
  try {
    const base = await checkout(repoDir(t), t.parent, dir, t.commands?.tag)
    const task = { repo: t.repo, dir, base, issue: { number: 1, title: t.title, body: t.issue, comments: [] } }
    const ms = opts.maxMinutes * 60000
    timers.push(setTimeout(outer, ms + 120000))
    const late = new Promise((_, no) => timers.push(setTimeout(() => no(new Error('the engine did not stop at its time limit')), ms + 240000)))
    const { driver, model, effort, maxUsd, maxMinutes } = opts
    return await Promise.race([fix(task, { driver, model, effort, maxUsd, maxMinutes, signal: stop.signal, onStep() {} }), late])
  } finally {
    timers.forEach(clearTimeout)
    opts.signal?.removeEventListener('abort', outer)
    fs.rmSync(home, { recursive: true, force: true })
  }
}

// Only what the service would really offer counts: a diff the engine itself gave up on is a miss even if it happens to pass.
export async function scoreAnswer(t, answer) {
  const check = readJson(checkFile(t))
  if (!answer.diff?.trim()) return { result: 'missed', why: `no change (${answer.outcome})`, failed: check.must, broke: [] }
  const run = await runTests(t, { diff: answer.diff })
  const s = judge(check, run)
  if (s.result === 'passed' && !['ready', 'part'].includes(answer.outcome)) return { ...s, result: 'missed', why: `the engine did not offer it (${answer.outcome}), though the tests pass` }
  return { ...s, log: run.log }
}

export async function main(a) {
  const split = a.split
  if (!a.run || !/^[\w.-]+$/.test(a.run)) throw new Error('give the run a name: --run <name>')
  if (!['tune', 'test', 'all'].includes(split)) throw new Error('--split tune, test or all')
  if (split !== 'tune' && !a.pretend && !a['for-score']) throw new Error('the test split is only run for a score that gets published. If this is one, add --for-score')
  const file = path.join(DATA, 'runs', `${a.run}.jsonl`)
  const enginePath = path.resolve(a.engine || path.join(HERE, '../src/engine/index.js'))
  const settings = {
    split, pretend: a.pretend || null, driver: a.driver || 'claude', model: a.model || null, effort: a.effort || null,
    usdEach: Number(a['usd-each'] || 3), minutes: Number(a.minutes || 30), engine: a.pretend ? null : engineHash(enginePath)
  }
  const engine = a.pretend ? null : (await import(pathToFileURL(enginePath))).fix
  const maxUsd = Number(a['max-usd'] || 20), tries = Number(a.tries || 1)

  fs.mkdirSync(path.dirname(file), { recursive: true })
  const lines = fs.existsSync(file) ? fs.readFileSync(file, 'utf8').split('\n').filter(Boolean).map(l => JSON.parse(l)) : []
  const write = line => { lines.push(line); fs.appendFileSync(file, JSON.stringify(line) + '\n') }
  const head = lines.find(l => l.settings)
  if (!head) write({ run: a.run, started: new Date().toISOString(), settings })
  else if (JSON.stringify(head.settings) !== JSON.stringify(settings)) throw new Error(`run ${a.run} was started with other settings or another engine: ${JSON.stringify(head.settings)}. Use a new name.`)

  const tasks = readTasks(a.tasks).filter(t => split === 'all' || t.split === split).filter(t => !a._.length || a._.includes(t.id))
  const done = new Set(lines.filter(l => l.id && l.result !== 'error').map(l => `${l.id}#${l.try}`))
  const todo = []
  for (let n = 1; n <= tries; n++) for (const t of tasks) if (!done.has(`${t.id}#${n}`)) todo.push([t, n])

  // A try whose cost is not known counts as the most it could have cost. Tries under way hold their full price back.
  const cost = l => l.usd ?? settings.usdEach
  let spent = lines.filter(l => l.id).reduce((s, l) => s + cost(l), 0), held = 0, skipped = 0
  const stop = new AbortController()
  const onInt = () => { console.log('stopping'); stop.abort() }
  process.once('SIGINT', onInt)

  await pool(todo, Number(a.jobs || 2), async ([t, n]) => {
    if (stop.signal.aborted) return
    const line = { at: new Date().toISOString(), id: t.id, try: n, repo: t.repo, split: t.split, model: a.pretend ? `pretend:${a.pretend}` : settings.model, task: hash(JSON.stringify(t)).slice(0, 12) }
    if (t.cannot) return write({ ...line, result: 'cannot', why: t.cannot, usd: 0, seconds: 0 })
    if (spent + held + settings.usdEach > maxUsd + 1e-9) { skipped++; return }
    held += settings.usdEach
    let answer, usd = 0
    try {
      const check = readJson(checkFile(t))
      if (!check?.ok) throw Object.assign(new Error('not checked, run bench/check.js'), { ours: true })
      if (!await hasImage(t)) await prepare(t)
      const started = Date.now()
      const fix = engine || pretend(a.pretend, t)
      try {
        usd = null
        answer = await askEngine(fix, t, { driver: settings.driver, model: settings.model || undefined, effort: settings.effort || undefined, maxUsd: settings.usdEach, maxMinutes: settings.minutes, signal: stop.signal })
        usd = answer.cost?.usd ?? null
      } catch (e) { usd = e.cost?.usd ?? null; throw e }
      // Nothing was asked of a model: the box or the key was at fault, not the answer.
      if (answer.outcome === 'failed' && !a.pretend && !answer.cost?.calls?.length) throw new Error(`the engine never started: ${answer.why}`)
      const seconds = answer.seconds ?? Math.round((Date.now() - started) / 1000)
      const s = await scoreAnswer(t, answer)
      writeJson(path.join(DATA, 'answers', a.run, `${t.id}-${n}.json`), { ...answer, scored: s })
      const verdict = answer.review?.verdict || null
      const says = answer.outcome === 'ready' && verdict === 'merge'
      write({ ...line, model: line.model || answer.cost?.calls?.[0]?.model || null, outcome: answer.outcome, verdict, result: s.result, why: s.why, agree: says === (s.result === 'passed'), usd, seconds, files: answer.files?.length ?? 0 })
      console.log(s.result.padEnd(7), t.id, s.why || '')
    } catch (e) {
      // Not an answer: tried again on the next start. If it stays, the score counts it as a miss.
      write({ ...line, result: 'error', why: String(e.message).slice(0, 500), usd })
      console.log('error  ', t.id, String(e.message).slice(0, 300))
    } finally {
      held -= settings.usdEach
      spent += usd ?? settings.usdEach
    }
  })
  process.off('SIGINT', onInt)
  const last = new Map(lines.filter(l => l.id).map(l => [`${l.id}#${l.try}`, l]))
  const count = r => [...last.values()].filter(l => l.result === r).length
  console.log(`${file}\npassed ${count('passed')}, missed ${count('missed')}, cannot ${count('cannot')}, error ${count('error')}, $${spent.toFixed(2)} of $${maxUsd}${skipped ? `, ${skipped} not started: money limit` : ''}`)
  return { file, skipped }
}

if (process.argv[1] === import.meta.filename) main(args()).catch(e => { console.error(e.message); process.exitCode = 1 })
