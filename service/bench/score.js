// Turns run lines into the public scoreboard: `node bench/score.js <run name> [--out file]`
import fs from 'node:fs'
import path from 'node:path'
import { DATA, HERE, args, readTasks, writeJson } from './lib.js'

// 95% interval for a share (Wilson).
export function interval(good, n) {
  if (!n) return [0, 1]
  const z = 1.96, p = good / n, d = 1 + z * z / n
  const mid = (p + z * z / (2 * n)) / d, half = z * Math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / d
  return [Math.max(0, mid - half), Math.min(1, mid + half)].map(x => Math.round(x * 1000) / 1000)
}

export function method(tasks, head) {
  const n = tasks.length, projects = new Set(tasks.map(t => t.repo)).size
  return [
    `${n} bugs from ${projects} public projects${head?.settings.split === 'test' ? ' that were not used to improve the engine' : ''}. All were fixed after 1 November 2026, after the model's training ended.`,
    'Projects were listed first. In each, the newest fixes that came with tests were taken by a fixed rule, before any model had tried them. How hard a bug looked played no part.',
    'The original issue was not read. The issue text was written by a model from the maintainers\' commit and tests, as a user would have reported it, without the cause, the file or the fix. That can make it clearer, or less clear, than a real issue.',
    'The engine saw the project as it was just before the fix, with no later history and without the new tests.',
    'Passed: the maintainers\' own new tests pass, and every test that passed before still passes. Everything else is missed, including runs that crashed or ran out of time or money.',
    'Cannot: the tests need a name or an exact text no report could contain. This was decided before any run. These bugs are left out of the share and were not tried.',
    'One try per bug counts. The interval is 95% (Wilson) and treats the bugs as independent, though two bugs can come from one project.',
    `Model: ${head?.settings.model || 'the engine\'s default'}. At most $${head?.settings.usdEach} and ${head?.settings.minutes} minutes per bug.`
  ]
}

export function score(lines, tasks) {
  const head = lines.find(l => l.settings)
  const byId = new Map(tasks.map(t => [t.id, t]))
  // The first real answer to try 1 counts. An error is only used if no answer ever came.
  const first = new Map()
  for (const l of lines) if (l.id && l.try === 1 && byId.has(l.id) && (!first.has(l.id) || first.get(l.id).result === 'error')) first.set(l.id, l)
  const all = [...first.values()]
  const tried = all.filter(l => l.result !== 'cannot'), passed = tried.filter(l => l.result === 'passed')
  // Everything spent on these tasks' first tries, also on ones that crashed. An unknown cost counts as the limit.
  const usd = lines.filter(l => l.id && l.try === 1 && byId.has(l.id)).reduce((s, l) => s + (l.usd ?? head?.settings.usdEach ?? 0), 0)
  const cents = x => Math.round(x * 100) / 100
  const merge = tried.filter(l => l.outcome === 'ready' && l.verdict === 'merge'), other = tried.filter(l => !merge.includes(l))
  const right = merge.filter(l => l.result === 'passed').length
  return {
    updated: new Date().toISOString(),
    method: method([...first.keys()].map(id => byId.get(id)), head),
    totals: { tried: tried.length, passed: passed.length, missed: tried.length - passed.length, cannot: all.length - tried.length },
    share: tried.length ? Math.round(passed.length / tried.length * 1000) / 1000 : null,
    interval: interval(passed.length, tried.length),
    cost: { perTry: tried.length ? cents(usd / tried.length) : null, perPass: passed.length ? cents(usd / passed.length) : null },
    verdict: { merge: merge.length, right, share: merge.length ? Math.round(right / merge.length * 1000) / 1000 : null, interval: interval(right, merge.length), held: other.length, heldButPassed: other.filter(l => l.result === 'passed').length },
    runs: all.map(l => {
      const t = byId.get(l.id)
      return { id: l.id, repo: t.repo, title: t.title, fixedOn: t.date.slice(0, 10), result: l.result === 'error' ? 'missed' : l.result, why: l.result === 'error' ? 'the run crashed' : l.why || '', usd: l.usd === null || l.usd === undefined ? null : cents(l.usd), seconds: l.seconds ?? null, model: l.model }
    }).sort((x, y) => x.id < y.id ? -1 : 1)
  }
}

if (process.argv[1] === import.meta.filename) {
  const a = args()
  const lines = a._.flatMap(n => fs.readFileSync(fs.existsSync(n) ? n : path.join(DATA, 'runs', `${n}.jsonl`), 'utf8').split('\n').filter(Boolean).map(l => JSON.parse(l)))
  const head = lines.find(l => l.settings), publish = !a.out
  const tasks = readTasks(a.tasks)
  const expected = tasks.filter(t => t.split === 'test')
  const answered = new Set(lines.filter(l => l.id && l.try === 1).map(l => l.id))
  const missing = expected.filter(t => !answered.has(t.id))
  if (publish && (a._.length !== 1 || head?.settings.pretend || head?.settings.split !== 'test' || missing.length)) {
    console.error(`bench/results/score.json only takes one full run of the test split with the real engine${missing.length ? ` (not run: ${missing.map(t => t.id).join(', ')})` : ''}. For anything else give --out <file>.`)
    process.exit(1)
  }
  const s = score(lines, tasks)
  writeJson(a.out ? path.resolve(a.out) : path.join(HERE, 'results/score.json'), s)
  const pc = x => `${Math.round(x * 100)}%`
  console.log(`passed ${s.totals.passed} of ${s.totals.tried} (${pc(s.interval[0])} to ${pc(s.interval[1])}), cannot ${s.totals.cannot}, $${s.cost.perTry} a try, $${s.cost.perPass} a pass; "merge" was right ${s.verdict.right} of ${s.verdict.merge} times`)
}
