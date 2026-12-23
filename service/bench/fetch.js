// Rebuilds everything the runner needs from the commits named in tasks.json: `node bench/fetch.js [id...] [--images]`
// Held-back tests and the maintainers' diffs go to BENCH_DATA and never into the repository.
import fs from 'node:fs'
import path from 'node:path'
import { DATA, args, readTasks, git, isTest, checkout, repoDir, heldDir, writeJson, buildImage, hasImage, pool } from './lib.js'

// One fetch at a time per project: git locks the clone.
const turn = new Map()
export function getCommits(t, url) {
  const next = (turn.get(t.repo) || Promise.resolve()).catch(() => {}).then(() => getNow(t, url))
  turn.set(t.repo, next)
  return next
}

async function getNow(t, url = process.env.BENCH_CLONES ? path.join(process.env.BENCH_CLONES, t.repo.replace('/', '__')) : `https://github.com/${t.repo}`) {
  const dir = repoDir(t)
  if (!fs.existsSync(dir)) { fs.mkdirSync(dir, { recursive: true }); await git(dir, ['init', '-q']) }
  const have = async c => (await git(dir, ['cat-file', '-e', `${c}^{tree}`], { ok: true })).code === 0
  if (!await have(t.fix) || !await have(t.parent)) {
    await git(dir, ['fetch', '-q', '--no-tags', '--depth=2', url, t.fix], { seconds: 600 })
    if (!await have(t.parent)) await git(dir, ['fetch', '-q', '--no-tags', '--depth=1', url, t.parent], { seconds: 600 })
  }
  return dir
}

// Splits the maintainers' change in two: the tests, held back, and the rest, which only the pretend engine and the checks use.
export async function holdBack(t) {
  const dir = repoDir(t), held = heldDir(t)
  fs.rmSync(held, { recursive: true, force: true })
  fs.mkdirSync(path.join(held, 'files'), { recursive: true })
  const changed = (await git(dir, ['diff', '--name-status', '--no-renames', '-z', t.parent, t.fix])).out.split('\0').filter(Boolean)
  const tests = [], rest = [], gone = []
  for (let i = 0; i < changed.length; i += 2) {
    const [state, file] = [changed[i], changed[i + 1]]
    if (!isTest(file)) { rest.push(file); continue }
    if (state === 'D') { gone.push(file); continue }
    tests.push(file)
  }
  if (!tests.length) throw new Error(`${t.id}: the fix changes no test`)
  const all = path.join(held, 'all')
  await checkout(dir, t.fix, all)
  for (const f of tests) { fs.mkdirSync(path.dirname(path.join(held, 'files', f)), { recursive: true }); fs.cpSync(path.join(all, f), path.join(held, 'files', f), { verbatimSymlinks: true }) }
  fs.rmSync(all, { recursive: true, force: true })
  writeJson(path.join(held, 'gone.json'), gone)
  const lines = rest.length ? (await git(dir, ['diff', '--binary', '--no-renames', t.parent, t.fix, '--', ...rest.map(f => `:(literal)${f}`)])).out : ''
  fs.writeFileSync(path.join(held, 'fix.diff'), lines)
  return { tests, rest, gone }
}

export async function prepare(t, { images = true, again = false, url } = {}) {
  await getCommits(t, url)
  await holdBack(t)
  if (images && (again || !await hasImage(t))) {
    const dir = path.join(DATA, 'base', t.id)
    await checkout(repoDir(t), t.parent, dir, t.commands.tag)
    await buildImage(t, dir)
    fs.rmSync(dir, { recursive: true, force: true })
  }
}

if (process.argv[1] === import.meta.filename) {
  const a = args()
  const tasks = readTasks(a.tasks).filter(t => !a._.length || a._.includes(t.id))
  let bad = 0
  await pool(tasks, Number(a.jobs || 3), async t => {
    try { await prepare(t, { images: !!a.images, again: !!a.again }); console.log('ok  ', t.id) }
    catch (e) { bad++; console.log('FAIL', t.id, e.message) }
  })
  process.exitCode = bad ? 1 : 0
}
