// Takes one job at a time: gets the code, has the fix written, and opens the pull request. Any number of these can run, here or elsewhere.
import { mkdirSync, readdirSync, rmSync } from 'node:fs'
import { join, posix } from 'node:path'
import { pathToFileURL } from 'node:url'
import { MAY, git, refuse, remote } from './github.js'
import { blocked } from './money.js'
import { newId } from './db.js'
import { Plain, clean, log, random, sha256 } from './config.js'

const TRIES = 3   // a job whose worker dies three times is probably what kills them
export const trusts = assoc => ['OWNER', 'MEMBER', 'COLLABORATOR'].includes(assoc)
/** A yes is for these words. If a stranger changes them afterwards, it no longer counts. */
export const words = (title, body) => sha256(JSON.stringify([title, body ?? '']))

/**
 * The next job, if there is one. All in one transaction: two workers cannot take the same job, and two starts cannot both use the last
 * of a limit. A job whose worker stopped saying anything is taken again.
 */
export function take(ctx, me) {
  const { db, config } = ctx
  return db.tx(() => {
    const now = ctx.now(), iso = now.toISOString(), seen = new Map(), tooOld = []
    const rows = db.all(`select j.* from jobs j join projects p on p.id = j.project where (j.state = 'queued' or (j.state = 'working' and j.lease < ?)) and p.gone is null
      and (select count(*) from jobs k where k.project = j.project and k.id <> j.id and k.state = 'working' and k.lease >= ?) < ?
      order by (select count(*) from jobs w where w.team = j.team and w.state = 'working' and w.lease >= ?), j.created, j.rowid`, iso, iso, config.jobsPerProject, iso)
    for (const j of rows) {
      if (j.tries >= TRIES) { tooOld.push(j); continue }
      const key = j.state === 'working' ? j.id : j.team
      if (!seen.has(key)) seen.set(key, blocked(db, config, db.get('select * from teams where id = ?', j.team), now, { except: j.id }))
      if (seen.get(key)) continue
      db.run(`update jobs set state = 'working', step = 'clone', why = null, worker = ?, lease = ?, tries = tries + 1, started = coalesce(started, ?) where id = ?`, me, new Date(+now + config.leaseMs).toISOString(), iso, j.id)
      return db.get('select * from jobs where id = ?', j.id)
    }
    for (const j of tooOld) {
      db.run(`update jobs set state = 'failed', step = null, why = 'Trippy was interrupted three times while working on this. Press Retry to start again.', finished = ? where id = ?`, iso, j.id)
      db.event(j.team, j.id, 'failed', 'Interrupted three times.', iso)
    }
  })
}

export function createWorker(ctx, { engine, id = random(9), poll = 1000 } = {}) {
  const { db, config, github } = ctx
  if (config.production && ['', 'runc'].includes(config.boxRuntime)) throw new Error('Trippy cannot start a worker: set BOX_RUNTIME=runsc (or another real sandbox). Plain runc is not enough to run strangers\' code.')
  const fix = engine ?? (async (task, opts) => (await import('./engine/index.js')).fix(task, opts))
  const room = join(config.dataDir, 'work'), iso = () => ctx.now().toISOString()
  const mine = `id = ? and worker = ? and state = 'working'`
  let going = null, running = false, loop

  /** Copies of code that a worker left behind when it died. One that is being worked on right now is not touched. */
  function sweep() {
    mkdirSync(room, { recursive: true, mode: 0o700 })
    for (const name of readdirSync(room)) {
      const live = db.get(`select 1 from jobs where id = ? and state = 'working' and lease >= ?`, name.slice(0, 36), iso())
      if (!live) rmSync(join(room, name), { recursive: true, force: true })
    }
  }

  async function run(job) {
    const stop = new AbortController(), dir = join(room, `${job.id}-${random(6)}`)
    /** Writes only while the job is still ours, and says so when it is not. */
    const set = row => {
      const k = Object.keys(row)
      if (!db.run(`update jobs set ${k.map(x => x + ' = ?')} where ${mine}`, ...Object.values(row), job.id, id)) { stop.abort(); throw new Lost() }
    }
    const say = (kind, text) => db.event(job.team, job.id, kind, clean(text), iso())
    const end = (state, why, more = {}) => db.tx(() => { set({ state, why, step: null, lease: null, finished: iso(), ...more }); say(state, why || 'Done.') })
    let beat = 0
    const heart = setInterval(() => {
      try {
        if (++beat * 500 < config.leaseMs / 4) { if (!db.get(`select 1 from jobs where ${mine}`, job.id, id)) stop.abort(); return }
        beat = 0
        if (!db.run(`update jobs set lease = ? where ${mine}`, new Date(+ctx.now() + config.leaseMs).toISOString(), job.id, id)) stop.abort()
      } catch (e) { log('heartbeat', e.message) }   // a busy file is no reason to give the job up; the lease decides
    }, 500)
    going = { stop, job }
    try {
      mkdirSync(dir, { recursive: true, mode: 0o700 })
      const p = db.get('select * from projects where id = ?', job.project)
      try {
        const r = await github.repo(p)
        p.repo = r.full_name; p.default_branch = r.default_branch
        db.run('update projects set repo = ?, default_branch = ? where id = ?', p.repo, p.default_branch, p.id)
      } catch (e) { throw plain(e, 'GitHub does not let Trippy into this project any more.') }
      let j = job
      if (!job.diff) {
        const done = await write(p)
        if (!done) return
        j = db.get('select * from jobs where id = ?', job.id)
      }
      await deliver(p, j)
    } catch (e) {
      if (e instanceof Lost || stop.signal.aborted) return log('job', job.id, 'was stopped or taken over')
      log('job', job.id, 'failed', e)
      try { end('failed', e instanceof Plain ? e.message : 'Something went wrong on our side. Press Retry to try again.') } catch (x) { if (!(x instanceof Lost)) throw x }
    } finally {
      clearInterval(heart); going = null
      rmSync(dir, { recursive: true, force: true })   // the diff is kept, the code is not
    }

    async function write(p) {
      const issue = db.get('select * from issues where id = ?', job.issue), n = issue.number
      const now = await github.issue(p, n), yes = issue.approved_hash
      if (now.state !== 'open') return void end('stopped', 'The issue is closed.')
      const trusted = trusts(now.author_association)
      if (!trusted && yes !== words(now.title, now.body)) return void end('person', yes ? 'The issue was changed after you said yes to it. Read it again and press Fix.' : 'Someone outside the project wrote this issue, so it needs your yes first.')
      db.run('update issues set title = ?, body = ?, assoc = ?, trusted = ? where id = ?', now.title, now.body ?? '', now.author_association, trusted, issue.id)
      // Strangers' words only reach the model after a yes, and only those that were there when it was given.
      const comments = (await github.comments(p, n)).filter(c => trusts(c.author_association) || (issue.approved && new Date(c.updated_at).toISOString() <= issue.approved))
        .map(c => ({ author: c.user?.login ?? 'someone', text: c.body ?? '' }))

      say('step', 'Getting the code')
      const code = join(dir, 'code'), base = await checkout(p, code, stop.signal)
      set({ base })
      const opts = {
        ...config.engine, signal: stop.signal,
        onStep: (step, text) => { try { set({ step }); if (text) say('step', text) } catch (e) { if (!(e instanceof Lost)) log(e) } },
      }
      const task = { repo: p.repo, dir: code, base, issue: { number: n, title: now.title, body: now.body ?? '', comments }, rules: p.rules || undefined, setup: p.setup || undefined, test: p.test || undefined }
      // The engine keeps its own time. This is for when it does not.
      const late = setTimeout(() => stop.abort(new Error('late')), (config.engine.maxMinutes + 5) * 60_000)
      let r
      try { r = await fix(task, opts) }
      catch (e) {
        if (e?.cost) spent(e.cost, e.seconds)
        if (stop.signal.reason?.message === 'late') return void end('failed', 'It took too long, so Trippy stopped.')
        throw e
      } finally { clearTimeout(late) }
      spent(r.cost, r.seconds)   // also for a job that was stopped meanwhile: the money is gone either way
      if (stop.signal.aborted) {
        if (stop.signal.reason?.message === 'late') return void end('failed', 'It took too long, so Trippy stopped.')
        throw new Lost()
      }
      const kept = { summary: clean(r.summary).slice(0, 8000), files: JSON.stringify(r.files ?? []), tests: JSON.stringify(r.tests ?? null), review: JSON.stringify(r.review ?? null) }
      if (r.outcome === 'done') return void end('done', clean(r.why || r.summary || 'There is nothing to change.'), kept)
      if (r.outcome === 'stuck') return void end('person', clean(r.why || 'Trippy could not work this one out.'), kept)
      if (!['ready', 'part'].includes(r.outcome)) return void end('failed', clean(r.why || 'The fix could not be written.'), kept)
      if (!r.diff?.trim()) return void end('person', 'The fix came back empty.', kept)
      // Written down before anything leaves, so a worker that dies while sending does not have to write the fix again.
      set({ ...kept, diff: r.diff, part: r.outcome === 'part', step: 'push' })
      return true
    }

    function spent(cost, seconds) {
      db.tx(() => {
        for (const c of cost?.calls ?? []) db.insert('calls', { id: newId(), job: job.id, step: c.step, model: c.model, input: c.input, cache_read: c.cacheRead, cache_write: c.cacheWrite, output: c.output, usd: c.usd, ms: c.ms, created: iso() })
        db.run('update jobs set cost_usd = cost_usd + ?, seconds = coalesce(seconds, 0) + ? where id = ?', Number(cost?.usd) || 0, Number(seconds) || 0, job.id)
      })
    }

    async function deliver(p, j) {
      set({ step: 'push' }); say('step', 'Opening the pull request')
      const issue = db.get('select * from issues where id = ?', j.issue)
      const opened = pr => db.tx(() => {
        set({ state: 'open', step: null, why: null, lease: null, pr: pr.number, pr_url: pr.html_url, head: pr.head.sha, finished: iso() })
        say('open', `Opened pull request #${pr.number}.`)
      })
      if (j.branch) {   // another worker got this far. Its pull request is the one, if there is one
        const pr = await github.pullFor(p, j.branch)
        if (pr) return opened(pr)
        await github.dropBranch(p, j.branch)
      }
      const branch = `trippy/issue-${issue.number}-${Date.now().toString(36)}${random(2).replace(/[^\w]|_/g, 'x')}`
      const title = `${j.part ? 'Part of' : 'Fix'}: ${tame(issue.title).slice(0, 90)}`
      const sent = await push(ctx, p, join(dir, 'send'), {
        branch, signal: stop.signal, message: `${title} (#${issue.number})`,
        // Only the diff comes across, as data. Nothing is checked out, so nothing from the project can run here.
        tree: async (g, cwd) => {
          try { await g(['fetch', '--quiet', '--no-tags', '--depth=1', remote(config, p.repo), j.base], { cwd }); await g(['read-tree', j.base], { cwd }); await g(['apply', '--cached', '--whitespace=nowarn', '-'], { cwd, input: j.diff }) }
          catch (e) { throw stop.signal.aborted ? new Lost() : plain(e, 'The fix does not fit the code it was written for.') }
          return { tree: String(await g(['write-tree'], { cwd })).trim(), parent: j.base }
        },
        before: (commit, files) => set({ branch, pushed: commit, ours: commit, files: JSON.stringify(files) }),
      })
      if (sent.no) return end('person', sent.no)
      let pr
      try { pr = await github.openPull(p, { title, head: branch, base: p.default_branch, body: letter(ctx, issue, j) }) }
      catch (e) { await github.dropBranch(p, branch); throw plain(e, 'GitHub did not take the pull request.') }
      try { opened(pr) } catch (e) {   // stopped in the very last moment
        const now = db.get('select state, pr from jobs where id = ?', job.id)
        if (e instanceof Lost && now.state === 'stopped') { await github.closePull(p, pr.number).catch(() => {}); await github.dropBranch(p, branch) }
        throw e
      }
      ctx.afterOpen?.(job.id)
    }
  }

  /** The project at its newest commit, with a token that can only read, and nothing of the token left behind. */
  async function checkout(p, dir, signal) {
    const t = await github.mint(p, MAY.clone).catch(e => { throw plain(e, 'GitHub does not let Trippy read this project.') })
    try {
      mkdirSync(dir, { recursive: true })
      const g = a => git(config, a, { cwd: dir, token: t.token, signal })
      await g(['init', '--quiet', '--template='])
      await g(['fetch', '--quiet', '--no-tags', '--depth=1', remote(config, p.repo), `refs/heads/${p.default_branch}`])
      await g(['checkout', '--quiet', '-B', p.default_branch, 'FETCH_HEAD'])
      return String(await g(['rev-parse', 'HEAD'])).trim()
    } catch (e) { throw signal.aborted ? new Lost() : plain(e, 'Could not get the code from GitHub.') }
    finally { github.drop(t.token) }
  }

  const once = async () => {
    const job = take(ctx, id)
    if (job) await run(job)
    return Boolean(job)
  }
  return {
    id, once, sweep,
    start() {
      sweep(); running = true
      loop = (async () => { while (running) { let did = false; try { did = await once() } catch (e) { log('worker', e) } if (!did && running) await new Promise(r => setTimeout(r, poll)) } })()
      return this
    },
    /** Hands the job in hand back, so another worker can start on it at once. */
    async stop() {
      running = false
      if (going) {
        db.run(`update jobs set state = 'queued', step = null, lease = null, worker = null, tries = tries - 1 where ${mine}`, going.job.id, id)
        going.stop.abort()
      }
      await loop
    },
  }
}

class Lost extends Error {}   // the job was stopped, or another worker has it now
const plain = (e, text) => e instanceof Plain ? e : (log(text, e.message), new Plain(502, text))

/**
 * Makes one commit in a new empty clone and pushes it to a new branch. What goes in is read back from git and checked again: the
 * list of files the engine gave is not believed. Returns { commit }, or { no } with the reason when it may not go out.
 */
export async function push(ctx, p, dir, { branch, message, tree, before, signal }) {
  const { config, github } = ctx, t = await github.mint(p, MAY.write).catch(e => { throw plain(e, 'GitHub does not let Trippy write to this project.') })
  try {
    mkdirSync(dir, { recursive: true, mode: 0o700 })
    const g = (a, o) => git(config, a, { cwd: dir, token: t.token, signal, ...o })
    await g(['init', '--quiet', '--bare', '--template='])
    const made = await tree(g, dir)
    const raw = String(await g(['diff-tree', '-r', '-z', '--raw', '--no-renames', made.parent, made.tree])).split('\0').filter(Boolean), files = []
    for (let i = 0; i < raw.length; i += 2) {
      const [from, to, , blob] = raw[i].slice(1).split(' '), name = raw[i + 1]
      if (to === '120000') {
        const link = String(await g(['cat-file', 'blob', blob]))
        if (posix.isAbsolute(link) || posix.join(posix.dirname(name), link).startsWith('..')) return { no: `The fix adds a link that points out of the project (${name}).` }
      }
      if (from === '160000' || to === '160000') return { no: `The fix adds another project inside this one (${name}), so a person should make it.` }
      files.push(raw[i + 1])
    }
    if (!files.length) return { no: 'The fix changes nothing.' }
    const no = refuse(files)
    if (no) return { no }
    const who = `${config.github.slug}[bot]`, mail = `${config.github.appId}+${who}@users.noreply.github.com`
    const commit = String(await g(['-c', `user.name=${who}`, '-c', `user.email=${mail}`, 'commit-tree', made.tree, '-p', made.parent, '-F', '-'], { input: message })).trim()
    before?.(commit, files)
    // Never by force: if the name is taken, git says no and nothing is lost.
    try { await g(['push', '--quiet', '--no-verify', remote(config, p.repo), `${commit}:refs/heads/${branch}`]) }
    catch (e) { throw signal?.aborted ? new Lost() : plain(e, 'GitHub did not take the fix.') }
    return { commit }
  } finally { github.drop(t.token) }
}

/** Opens a pull request that takes a merged fix out again. For when an auto-merge turned the default branch red. */
export async function openRevert(ctx, p, job) {
  const dir = join(ctx.config.dataDir, 'revert', job.id), branch = `trippy/revert-${job.pr}-${Date.now().toString(36)}`
  const message = `Revert pull request #${job.pr}\n\nThis reverts commit ${job.merge_sha}.`
  rmSync(dir, { recursive: true, force: true })
  try {
    const sent = await push(ctx, p, dir, {
      branch, message,
      tree: async g => {
        const get = (depth, ref) => g(['fetch', '--quiet', '--no-tags', `--depth=${depth}`, remote(ctx.config, p.repo), ref])
        await get(2, job.merge_sha)
        const before = String(await g(['rev-parse', `${job.merge_sha}^`])).trim()
        await get(1, `refs/heads/${p.default_branch}`)
        const tip = String(await g(['rev-parse', 'FETCH_HEAD'])).trim()
        // The difference from after the fix to before it, put on top of whatever is there now.
        const out = await g(['merge-tree', '--write-tree', '--no-messages', `--merge-base=${job.merge_sha}`, tip, before], { ok: [0, 1] })
        if (out.code) throw new Plain(409, 'Later changes touch the same lines, so a person has to take the fix out.')
        return { tree: String(out).trim(), parent: tip }
      },
    })
    if (sent.no) throw new Plain(409, sent.no)
    return await ctx.github.openPull(p, { title: `Revert "${tame(job.title).slice(0, 80)}"`, head: branch, base: p.default_branch, body: `The checks on ${p.default_branch} failed after Trippy merged #${job.pr}, so this takes it out again. Nothing is charged for a fix that is taken out within 14 days.\n\nReverts #${job.pr}` })
  } finally { rmSync(dir, { recursive: true, force: true }) }
}

/**
 * Text from an issue or a model, made safe to put on GitHub: it calls nobody, closes no other issue, and loads no picture (a picture's
 * address could carry private code out).
 */
export const tame = t => clean(t).replace(/@(?=\w)/g, '@\u200b').replace(/#(?=\d)/g, '#\u200b').replace(/\bGH-(?=\d)/gi, 'GH-\u200b').replace(/!(?=\[)/g, '').replace(/<(?=[a-z!/])/gi, '<\u200b')
  .replace(/\b(https?):\/\/(\S*\/(issues|pull)\/\d+)/gi, '$1:\u200b//$2').trim()

function letter({ config }, issue, j) {
  const t = JSON.parse(j.tests || 'null'), r = JSON.parse(j.review || 'null'), runs = t?.after ?? []
  const count = x => x ? `${x.passed ?? 0} passed${x.failed ? `, ${x.failed} failed` : ''}` : 'not run'
  const tests = t?.command && runs.length
    ? `\`${String(t.command).replaceAll('`', '')}\`: ${count(t.before)} before, ${count(runs.at(-1))} after${runs.length > 1 ? ` (run ${runs.length} times, ${runs.every(x => x.ok) ? 'the same each time' : 'not the same each time'})` : ''}.${t.proof ? ' A test added here fails on the old code and passes on the new.' : ' No new test proves the change.'}`
    : 'Trippy found no tests it could run here, so nothing was tested.'
  return `${tame(j.summary) || 'No description was written.'}\n\n**Tests**: ${tests}\n${r ? `**Second reading**: ${r.verdict === 'merge' ? 'fine to merge' : 'look closely'}. ${tame(r.why)}\n` : ''}\n${j.part ? 'Part of' : 'Fixes'} #${issue.number}\n\nWritten by [Trippy](${config.publicUrl}). Read it before you merge.`
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  // Not awaited here: server.js needs this very file, which is only finished once this line has been passed.
  import('./server.js').then(({ createContext }) => {
    const w = createWorker(createContext()).start()
    for (const s of ['SIGTERM', 'SIGINT']) process.once(s, async () => { await w.stop(); process.exit(0) })
    log('worker', w.id, 'is waiting for jobs')
  }).catch(e => { console.error(clean(e.message)); process.exit(1) })
}
