// Opens a sealed fix once the maintainers have fixed the issue, and runs their tests on it.
//   node bench/open.js <sha256> --fix <commit> --image node:22-bookworm --setup "npm ci" --test "... writes /out/*.xml or *.gojson" [--url <git url>]
import fs from 'node:fs'
import { args, git, hash, readJson, writeJson, repoDir, heldDir, image, runTests, judge, passing, buildImage, checkout, sh } from './lib.js'
import { check } from './check.js'
import { LEDGER, sealedFile } from './seal.js'

export async function open({ sha256, fix, commands, url, ledger = LEDGER, times = 3 }) {
  const list = readJson(ledger, { sealed: [] })
  const entry = list.sealed.find(s => s.sha256 === sha256)
  if (!entry) throw new Error('this hash was never published')
  if (entry.result) throw new Error(`already opened: ${entry.result}`)
  const text = fs.readFileSync(sealedFile(sha256), 'utf8')
  if (hash(text) !== sha256) throw new Error('the stored fix does not match its published hash')
  const s = JSON.parse(text)
  if (s.time !== entry.time) throw new Error('the stored time does not match the published one')

  const from = url || `https://github.com/${s.repo}`
  const dir = repoDir(s)
  await git(dir, ['fetch', '-q', '--no-tags', '--depth=2', from, fix], { seconds: 600 })
  const [full, date, parent] = (await git(dir, ['log', '-1', '--format=%H%n%cI%n%P', fix])).out.trim().split(/\s+/)
  if (Date.parse(date) <= Date.parse(s.time)) throw new Error(`the maintainers' fix (${date}) is not later than the sealed one (${s.time})`)

  const t = { id: `sealed-${sha256.slice(0, 12)}`, repo: s.repo, parent, fix: full, commands: { ...commands, tag: s.tag } }
  const boxes = [t]
  try {
    const c = await check(t, { times, url: from })
    if (!c.ok) throw new Error(`cannot be judged by this commit: ${c.why}`)
    let run = await runTests(t, { diff: s.diff }), on = 'the commit before the fix'
    let verdict = judge(c, run)
    if (run.state === 'noapply') {
      // The project moved on. Judge it where it was written, by the tests that could already fail and pass there.
      const old = { ...t, id: `${t.id}-old`, parent: s.commit }
      boxes.push(old)
      const base = `${heldDir(old)}-base`
      await checkout(dir, s.commit, base, s.tag)
      await buildImage(old, base)
      fs.rmSync(base, { recursive: true, force: true })
      fs.cpSync(heldDir(t), heldDir(old), { recursive: true })
      const before = passing(await runTests(old)), plain = passing(await runTests(old, { held: false }))
      const must = c.must.filter(x => !before.has(x))
      if (!must.length) throw new Error('cannot be judged: the tests already pass where the fix was written')
      run = await runTests(old, { diff: s.diff })
      on = 'the commit it was written for'
      verdict = judge({ must, keep: c.keep.filter(x => plain.has(x) && before.has(x)) }, run)
    }
    Object.assign(entry, { opened: new Date().toISOString(), repo: s.repo, issue: s.issue.number, fix: full, fixedOn: date.slice(0, 10), on, result: verdict.result, why: verdict.why, said: s.verdict, model: s.model, usd: s.usd })
    writeJson(ledger, list)
    return { ...entry, failed: verdict.failed, broke: verdict.broke }
  } finally { for (const b of boxes) await sh('docker', ['image', 'rm', '-f', image(b)], { ok: true }) }
}

if (process.argv[1] === import.meta.filename) {
  const a = args()
  try {
    if (!a._[0] || !a.fix || !a.image || !a.setup || !a.test) throw new Error('needs the hash, --fix, --image, --setup and --test')
    const r = await open({ sha256: a._[0], fix: a.fix, url: a.url, ledger: a.ledger, commands: { image: a.image, setup: a.setup, test: a.test } })
    console.log(`${r.result}${r.why ? `: ${r.why}` : ''} (on ${r.on})`)
  } catch (e) { console.error(e.message); process.exitCode = 1 }
}
