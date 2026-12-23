// Writes a fix for an issue that is still open, keeps it private and publishes only its SHA-256 and the time.
//   node bench/seal.js --repo owner/name --commit <sha> --issue issue.json [--url <git url>] [--tag v1.2.3]
//                      [--engine path] [--model m] [--driver claude|api] [--effort e] [--usd-each 3] [--minutes 30]
// issue.json: { number, title, body, comments: [{ author, text }] }. Nothing is sent to the project.
// The time is only as good as where the list is published: commit it to a public place soon after.
import fs from 'node:fs'
import path from 'node:path'
import { pathToFileURL } from 'node:url'
import { randomBytes } from 'node:crypto'
import { DATA, HERE, args, git, hash, readJson, writeJson, repoDir } from './lib.js'
import { askEngine } from './run.js'

export const LEDGER = path.join(HERE, 'results/sealed.json')
export const sealedFile = sha => path.join(DATA, 'sealed', `${sha}.json`)

export async function seal({ repo, commit, issue, url = `https://github.com/${repo}`, tag, engine, ledger = LEDGER, ...opts }) {
  const t = { repo, parent: commit, title: issue.title, issue: issue.body, commands: { tag } }
  const dir = repoDir(t)
  if (!fs.existsSync(dir)) { fs.mkdirSync(dir, { recursive: true }); await git(dir, ['init', '-q']) }
  await git(dir, ['fetch', '-q', '--no-tags', '--depth=1', url, commit], { seconds: 600 })
  t.parent = (await git(dir, ['rev-parse', `${commit}^{commit}`])).out.trim()
  const { fix } = await import(pathToFileURL(path.resolve(engine || path.join(HERE, '../src/engine/index.js'))))
  const answer = await askEngine(task => fix({ ...task, issue }, opts.pass || opts), t, { maxUsd: 3, maxMinutes: 30, ...opts })
  if (answer.outcome !== 'ready' || !answer.diff?.trim()) return { sealed: false, why: answer.why || answer.outcome, usd: answer.cost?.usd }
  // The random part keeps anyone from guessing a short fix from its hash.
  const time = new Date().toISOString()
  const text = JSON.stringify({ repo, commit: t.parent, issue, diff: answer.diff, summary: answer.summary, verdict: answer.review?.verdict, model: opts.model || answer.cost?.calls?.[0]?.model || null, usd: answer.cost?.usd ?? null, tag, time, nonce: randomBytes(32).toString('hex') }, null, 1) + '\n'
  const sha256 = hash(text)
  fs.mkdirSync(path.dirname(sealedFile(sha256)), { recursive: true, mode: 0o700 })
  fs.writeFileSync(sealedFile(sha256), text, { mode: 0o600, flag: 'wx' })
  const list = readJson(ledger, { sealed: [] })
  list.sealed.push({ sha256, time })
  writeJson(ledger, list)
  return { sealed: true, sha256, time, usd: answer.cost?.usd }
}

if (process.argv[1] === import.meta.filename) {
  const a = args()
  try {
    if (!a.repo || !a.commit || !a.issue) throw new Error('needs --repo, --commit and --issue')
    const r = await seal({ repo: a.repo, commit: a.commit, url: a.url, tag: a.tag, engine: a.engine, ledger: a.ledger, issue: JSON.parse(fs.readFileSync(a.issue, 'utf8')), model: a.model, driver: a.driver || 'claude', effort: a.effort, maxUsd: Number(a['usd-each'] || 3), maxMinutes: Number(a.minutes || 30) })
    console.log(r.sealed ? `sealed ${r.sha256} at ${r.time}` : `not sealed: ${r.why}`)
    if (!r.sealed) process.exitCode = 1
  } catch (e) { console.error(e.message); process.exitCode = 1 }
}
