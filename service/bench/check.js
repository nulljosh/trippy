// Is a task fair? On the parent the held-back tests must fail, with the maintainers' fix they must pass, three times in a row each.
// `node bench/check.js [id...]` writes the lists every answer is judged by to BENCH_DATA/checks.
import fs from 'node:fs'
import path from 'node:path'
import { DATA, args, readTasks, heldDir, checkFile, writeJson, runTests, lists, pool, passing } from './lib.js'
import { prepare } from './fetch.js'

export async function check(t, { times = 3, url } = {}) {
  await prepare(t, { url })
  const diff = fs.readFileSync(path.join(heldDir(t), 'fix.diff'), 'utf8')
  const before = await runTests(t, { held: false })
  const without = [], withFix = []
  for (let i = 0; i < times; i++) without.push(await runTests(t))
  for (let i = 0; i < times; i++) withFix.push(await runTests(t, { diff }))
  const all = [before, ...without, ...withFix]
  const { must, keep } = lists({ before, without, withFix })
  const why = all.some(r => r.state !== 'ran') ? `a run ended as ${all.map(r => r.state).join(', ')}` : !must.length ? 'no test fails before and passes after' : !keep.length ? 'nothing passed before' : ''
  const seen = new Set(withFix.flatMap(r => [...passing(r)]))
  const out = {
    id: t.id, ok: !why, why, must, keep, seconds: all.map(r => r.seconds),
    flaky: [...seen].filter(x => !withFix.every(r => r.tests[x]?.s === 'pass')).slice(0, 40),
    reasons: Object.fromEntries(must.map(x => [x, without[0].tests[x]?.why || (without[0].tests[x] ? without[0].tests[x].s : 'not there')])),
    log: { before: before.log, without: without[0].log, withFix: withFix[0].log }
  }
  writeJson(checkFile(t), out)
  writeJson(path.join(DATA, 'raw', `${t.id}.json`), all.map(r => ({ state: r.state, seconds: r.seconds, tests: Object.fromEntries(Object.entries(r.tests).map(([k, v]) => [k, v.s])) })))
  return out
}

if (process.argv[1] === import.meta.filename) {
  const a = args()
  const tasks = readTasks(a.tasks).filter(t => !a._.length || a._.includes(t.id)).filter(t => a.again || !fs.existsSync(checkFile(t)))
  await pool(tasks, Number(a.jobs || 2), async t => {
    try {
      const c = await check(t)
      console.log(c.ok ? 'fair' : 'DROP', t.id, `must ${c.must.length}, keep ${c.keep.length}, flaky ${c.flaky.length}, ${Math.max(...c.seconds)} s`, c.why)
    } catch (e) { console.log('FAIL', t.id, e.message.slice(-1500)) }
  })
}
