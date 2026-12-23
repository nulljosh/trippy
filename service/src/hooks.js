// What GitHub tells us, and what follows from it: issues, merges, reverts, and merging by itself when a team asked for that.
import { hmac, log, Plain, same, sha256 } from './config.js'
import { newId } from './db.js'
import { patchId } from './github.js'
import { HANDS, WINDOW, merged, mergedByHand, takeBack } from './money.js'
import { openRevert, trusts } from './worker.js'

const UPDATES = 5   // how often an auto-merge may bring a pull request up to date before a person has to look

/** Does this message take that fix out? By commit, as git writes it, or by number, as GitHub's Revert button does. */
export function reverts(message, job) {
  const shas = [...String(message).matchAll(/\bThis reverts commit ([0-9a-f]{7,64})\b/g)].map(m => m[1])
  if (shas.some(s => [job.merge_sha, job.pushed].some(x => x?.startsWith(s)))) return true
  return [...String(message).matchAll(/^Reverts (?:([\w.-]+\/[\w.-]+))?#(\d+)\s*$/gm)].some(m => Number(m[2]) === job.pr && (!m[1] || m[1].toLowerCase() === job.repo.toLowerCase()))
}

export function createHooks(ctx) {
  const { db, config, github } = ctx, iso = () => ctx.now().toISOString(), busy = new Set(), ids = new Map()
  const JOB = 'select j.*, p.repo, p.default_branch, p.auto_merge, p.github_id, p.install, p.gone, i.title, i.number from jobs j join projects p on p.id = j.project join issues i on i.id = j.issue'
  const jobs = (where, ...a) => db.all(`${JOB} where ${where}`, ...a), one = id => db.get(`${JOB} where j.id = ?`, id)
  const project = j => ({ id: j.project, repo: j.repo, github_id: j.github_id, install: j.install, default_branch: j.default_branch })
  /** The same words are not said twice in a row. */
  const say = (j, text) => { if (db.get(`select text from events where job = ? and kind = 'auto' order by rowid desc limit 1`, j.id)?.text !== text) db.event(j.team, j.id, 'auto', text, iso()) }
  /** One at a time per job and kind of work; a second call while the first runs is dropped, and the minute tick catches up. */
  async function alone(key, fn) {
    if (busy.has(key)) return
    busy.add(key)
    try { return await fn() } finally { busy.delete(key) }
  }

  // ---- issues ----
  function saveIssue(projectId, i) {
    const updated = new Date(i.updated_at).toISOString(), trusted = trusts(i.author_association)
    db.run(`insert into issues(id, project, number, title, body, author, assoc, url, trusted, state, updated) values (?,?,?,?,?,?,?,?,?,?,?) on conflict(project, number) do update
      set title = excluded.title, body = excluded.body, assoc = excluded.assoc, url = excluded.url, trusted = excluded.trusted, state = excluded.state, updated = excluded.updated where excluded.updated >= issues.updated`,
    newId(), projectId, i.number, String(i.title).slice(0, 500), String(i.body ?? '').slice(0, 65_536), i.user?.login ?? 'someone', i.author_association, i.html_url, trusted, i.state, updated)
  }
  const stopQueued = (where, why, ...a) => { for (const j of db.all(`select id, team from jobs where state = 'queued' and ${where}`, ...a)) { db.run(`update jobs set state = 'stopped', why = ?, finished = ? where id = ?`, why, iso(), j.id); db.event(j.team, j.id, 'stopped', why, iso()) } }
  async function syncIssues(p) {
    const list = await github.issues(p), open = new Set(list.map(i => i.number))
    db.tx(() => {
      for (const i of list) saveIssue(p.id, i)
      for (const i of db.all(`select id, number from issues where project = ? and state = 'open'`, p.id)) if (!open.has(i.number)) db.run(`update issues set state = 'closed' where id = ?`, i.id)
    })
  }

  // ---- pull requests ----
  const onMerged = (j, pr) => merged(ctx, j.id, { sha: pr.merge_commit_sha, at: pr.merged_at, byHand: j.merging !== 'auto' })
  function onClosed(j) {
    if (!db.run(`update jobs set state = 'closed', closed = ?, why = 'The pull request was closed without merging.' where id = ? and state = 'open'`, iso(), j.id)) return
    db.event(j.team, j.id, 'closed', 'The pull request was closed. You pay nothing for it.', iso())
  }
  const onHead = (j, sha) => { if (sha !== j.head) db.run(`update jobs set head = ? where id = ? and state = 'open'`, sha, j.id) }

  /** Rule 12. A closed fix whose very same change is in the default branch after all. Only an exact match counts. */
  const landed = id => alone('landed' + id, async () => {
    const j = one(id)
    if (j?.state !== 'closed' || j.gone || !j.diff || Date.parse(j.closed) + WINDOW < +ctx.now()) return
    const want = await patchId(config, j.diff), file = JSON.parse(j.files || '[]')[0]
    if (!want || !file) return
    const p = project(j)
    for (const c of await github.commits(p, { sha: p.default_branch, path: file, since: j.started })) {
      if (!ids.has(c.sha)) { if (ids.size > 5000) ids.clear(); ids.set(c.sha, await patchId(config, await github.commitDiff(p, c.sha))) }
      if (ids.get(c.sha) === want) return merged(ctx, id, { sha: c.sha, byHand: true, words: `The pull request was closed, but the same change is in ${p.default_branch} (${c.sha.slice(0, 7)}), so it counts as merged.` })
    }
  })

  /** Before a charge falls due: is there a revert we were not told about? */
  ctx.revertedInTime = async id => {
    const j = one(id), c = db.get('select due from charges where job = ?', id)
    if (!j || j.gone || j.state !== 'merged') return false
    const p = project(j), hit = (await github.commits(p, { sha: p.default_branch, since: j.merged, until: c.due })).find(x => x.sha !== j.merge_sha && reverts(x.commit.message, j))
    return hit ? takeBack(ctx, id, { reverted: true, reason: `It was reverted in ${hit.sha.slice(0, 7)}.`, inTime: true }) : false
  }

  // ---- merging ----
  /** Merges exactly the commit that was looked at. If anyone pushed since, GitHub says no. */
  async function merge(j, sha, how) {
    const p = project(j)
    const may = await github.repo(p), method = may.allow_squash_merge !== false ? 'squash' : may.allow_merge_commit !== false ? 'merge' : 'rebase'
    if (!db.run(`update jobs set merging = ? where id = ? and state = 'open' and (merging is null or merging = ?)`, how, j.id, how)) throw new Plain(409, 'This is being merged already.')
    let r
    try { r = await github.mergePull(p, j.pr, { sha, merge_method: method }) }
    catch (e) {
      db.run('update jobs set merging = null where id = ?', j.id)
      if ([405, 409, 422].includes(e.status)) throw new Plain(409, `GitHub would not merge it: ${e.message.replace(/^GitHub said \d+: /, '')}`)
      throw e
    }
    // GitHub's own message about this merge may have come first. Either way there is one charge.
    merged(ctx, j.id, { sha: r.sha, byHand: how === 'hand' })
  }

  /** The Merge button. */
  async function mergeByHand(j) {
    const pr = await github.pull(project(j), j.pr)
    if (pr.merged) return void onMerged(j, pr)
    if (pr.state !== 'open') { onClosed(j); throw new Plain(409, 'The pull request is closed.') }
    if (pr.head.sha !== j.head) { onHead(j, pr.head.sha); throw new Plain(409, 'Someone changed the pull request a moment ago. Look at it again before you merge.') }
    await merge(j, pr.head.sha, 'hand')
  }

  /**
   * Rule 7. Merges by itself only when all of it is true at the same moment: the team asked for it and has merged five by hand, the last
   * reader said yes, nobody but Trippy touched the branch, it is up to date, nothing is red, and the project's own tests passed in two
   * separate runs on exactly this commit.
   */
  const tryAuto = id => alone('auto' + id, async () => {
    const wanted = () => { const j = one(id); return j?.state === 'open' && j.auto_merge && !j.gone && !j.part && mergedByHand(db, j.team) >= HANDS ? j : null }
    const j = wanted()
    if (!j) return
    const t = JSON.parse(j.tests || 'null'), runs = t?.after ?? [], good = runs.filter(r => r.ok && r.passed > 0 && !r.failed).length
    if (JSON.parse(j.review || 'null')?.verdict !== 'merge') return say(j, 'The second reading was not sure, so this one waits for you.')
    if (good < 2 || good !== runs.length) return say(j, 'The tests did not pass twice, so this one waits for you.')
    const p = project(j), pr = await github.pull(p, j.pr)
    if (pr.merged) return void onMerged(j, pr)
    if (pr.state !== 'open') return onClosed(j)
    if (pr.draft || pr.base.ref !== p.default_branch) return say(j, 'The pull request was changed, so this one waits for you.')
    const sha = pr.head.sha, commit = await github.commit(p, sha)
    if (sha !== j.ours) {
      // The only commit that may follow ours is GitHub's own merge of the default branch, which we asked for.
      const bot = `${config.github.slug}[bot]`, ok = j.updates && commit.parents.length === 2 && commit.parents[0].sha === j.ours && commit.author?.login === bot && commit.committer?.login === 'web-flow' && commit.commit.verification?.verified
      if (!ok) { onHead(j, sha); return say(j, 'Someone else added to this pull request, so it waits for you.') }
      db.run('update jobs set ours = ?, head = ? where id = ?', sha, sha, id)
    }
    if (await github.behind(p, p.default_branch, sha)) {
      if (j.updates >= UPDATES) return say(j, `${p.default_branch} keeps moving, so this one waits for you.`)
      db.run('update jobs set updates = updates + 1 where id = ?', id)
      try { await github.updatePull(p, j.pr, sha) } catch (e) { return say(j, e.status === 422 ? `It no longer fits ${p.default_branch}, so it waits for you.` : 'GitHub could not bring it up to date.') }
      return say(j, `Bringing it up to date with ${p.default_branch}. The tests run again after that.`)
    }
    const checks = await github.checks(p, sha), main = await github.checks(p, p.default_branch)
    // On a red branch nobody could tell whether this merge broke anything.
    if (main.some(c => c.state === 'red')) return say(j, `${p.default_branch} has failing checks, so nothing merges by itself.`)
    if (checks.some(c => c.state === 'red')) return say(j, `A check failed (${checks.find(c => c.state === 'red').name}), so this one waits for you.`)
    if (checks.some(c => c.state === 'waiting')) return
    // No checks can also mean that they have not started yet.
    if (!checks.length && (main.length || +ctx.now() - Date.parse(commit.commit.committer.date) < config.quietMs)) return
    if (sha !== j.pushed) {
      // Trippy's own two runs were on the commit before this one, so GitHub's have to do it: every workflow, twice.
      const all = (await github.runs(p, sha)).filter(r => !['skipped', 'neutral'].includes(r.conclusion))
      if (!all.length) return say(j, 'It was brought up to date, and there are no checks on GitHub to test it again, so it waits for you.')
      let twice = true
      for (const r of all) {
        if (r.status !== 'completed' || r.conclusion !== 'success') return
        if (r.run_attempt > 1 && (await github.attempt(p, r.id, r.run_attempt - 1)).conclusion === 'success') continue
        twice = false
        try { await github.rerun(p, r.id) } catch { return say(j, 'Trippy may not start the checks a second time here, so this one waits for you.') }
      }
      if (!twice) return say(j, 'The checks passed. Running them once more to be sure.')
    }
    if (!wanted() || await github.behind(p, p.default_branch, sha)) return   // the last look: all of the above took a moment
    try { await merge(j, sha, 'auto') } catch (e) { if (!(e instanceof Plain)) throw e; say(j, e.message) }
  })

  /** An auto-merge that turned the default branch red gets a pull request that takes it out again. Once. */
  const checkRed = id => alone('red' + id, async () => {
    const j = one(id)
    if (j?.state !== 'merged' || j.by_hand || j.revert_pr !== null || j.gone) return
    const p = project(j)
    if (!(await github.checks(p, j.merge_sha)).some(c => c.state === 'red')) return
    if (!db.run('update jobs set revert_pr = 0 where id = ? and revert_pr is null', id)) return
    try {
      const pr = await openRevert(ctx, p, j)
      db.run('update jobs set revert_pr = ? where id = ?', pr.number, id)
      db.event(j.team, id, 'red', `The checks on ${p.default_branch} failed after this was merged. Pull request #${pr.number} takes it out again.`, iso())
    } catch (e) {
      if (!(e instanceof Plain) || e.status !== 409) db.run('update jobs set revert_pr = null where id = ?', id)   // GitHub was not there; try again later
      say(j, `The checks on ${p.default_branch} failed after this was merged. ${e instanceof Plain ? e.message : 'The pull request to take it out could not be opened yet.'}`)
    }
  })
  const quiet = p => p.catch(e => log('after a webhook', e))
  const autos = (p, sha) => { for (const j of jobs(`j.project = ? and j.state = 'open' and p.auto_merge = 1`, p.id)) if (!sha || j.head === sha) quiet(tryAuto(j.id)) }

  // ---- webhooks ----
  const handlers = {
    issues(e, p) {
      if (['deleted', 'transferred'].includes(e.action)) db.run(`update issues set state = 'closed' where project = ? and number = ?`, p.id, e.issue.number)
      else if (!e.issue.pull_request) saveIssue(p.id, e.issue)
      if (['closed', 'deleted', 'transferred'].includes(e.action)) stopQueued('issue in (select id from issues where project = ? and number = ?)', 'The issue was closed.', p.id, e.issue.number)
    },
    // Comments are read fresh when a job starts. This only keeps the issue itself current.
    issue_comment(e, p) { if (!e.issue.pull_request && ['created', 'edited', 'deleted'].includes(e.action)) saveIssue(p.id, e.issue) },
    pull_request(e, p, later) {
      const pr = e.pull_request, j = jobs('j.project = ? and j.pr = ?', p.id, pr.number)[0]   // only one that Trippy opened
      if (j) {
        if (e.action === 'closed' && pr.merged) onMerged(j, pr)
        else if (e.action === 'closed') { onClosed(j); later(() => landed(j.id)) }   // the same change may have gone in first
        else if (e.action === 'reopened' && j.state === 'closed') {
          // The limit was checked when it started. Should there be no room by the time it merges, it is free.
          try { db.run(`update jobs set state = 'open', closed = null, why = null where id = ?`, j.id); db.event(j.team, j.id, 'open', 'The pull request was opened again.', iso()) }
          catch { log('reopened, but the issue has a newer job', j.id) }
        } else if (['synchronize', 'edited', 'ready_for_review'].includes(e.action)) { onHead(j, pr.head.sha); later(() => tryAuto(j.id)) }
      } else if (e.action === 'closed' && pr.merged && pr.base.ref === p.default_branch && /^revert\b/i.test(pr.title)) takeOut(p, [{ id: pr.merge_commit_sha, message: pr.body }])
    },
    push(e, p, later) {
      if (e.ref !== `refs/heads/${e.repository.default_branch}`) return
      const commits = e.commits ?? []
      takeOut(p, commits)
      const names = new Set(commits.flatMap(c => [...c.added ?? [], ...c.modified ?? [], ...c.removed ?? []])), all = !commits.length || commits.length >= 20
      for (const j of jobs(`j.project = ? and j.state = 'closed' and j.closed >= ?`, p.id, new Date(ctx.now() - WINDOW).toISOString()))
        if (all || JSON.parse(j.files || '[]').some(f => names.has(f))) later(() => landed(j.id))
      later(() => autos(p))
    },
    check_suite(e, p, later) { checked(p, e.action, e.check_suite.head_sha, later) },
    workflow_run(e, p, later) { checked(p, e.action, e.workflow_run.head_sha, later) },
    installation(e) {
      const id = e.installation.id
      if (['deleted', 'suspend'].includes(e.action)) { db.run('update installs set gone = ? where id = ?', iso(), id); leave('install = ?', id) }
      if (e.action === 'unsuspend') db.run('update installs set gone = null where id = ?', id)
      again(id)
    },
    installation_repositories(e) {
      for (const r of e.repositories_removed ?? []) leave('install = ? and github_id = ?', e.installation.id, r.id)
      again(e.installation.id)   // new ones show up when someone who can push to them looks
    },
    github_app_authorization(e) { if (e.action === 'revoked') db.run('delete from sessions where user = (select id from users where github_id = ?)', e.sender.id) },
  }
  const again = install => db.run('update sessions set synced = null where team = (select team from installs where id = ?)', install)
  function leave(where, ...a) {
    for (const p of db.all(`select id from projects where gone is null and ${where}`, ...a)) {
      db.run('update projects set gone = ?, on_ = 0, auto_merge = 0 where id = ?', iso(), p.id)
      stopQueued('project = ?', 'Trippy was taken off this project.', p.id)
      db.run(`update jobs set state = 'stopped', step = null, why = 'Trippy was taken off this project.', finished = ? where project = ? and state = 'working'`, iso(), p.id)
    }
  }
  function takeOut(p, commits) {
    for (const j of jobs(`j.project = ? and j.state = 'merged'`, p.id)) {
      const c = commits.find(c => c.id !== j.merge_sha && reverts(c.message, j))
      if (c) takeBack(ctx, j.id, { reverted: true, reason: `It was reverted in ${String(c.id).slice(0, 7)}.` })
    }
  }
  function checked(p, action, sha, later) {
    if (action !== 'completed') return
    later(() => autos(p, sha))
    for (const j of jobs(`j.project = ? and j.state = 'merged' and j.by_hand = 0 and j.merge_sha = ?`, p.id, sha)) later(() => checkRed(j.id))
  }

  return {
    saveIssue, syncIssues, stopQueued, mergeByHand, tryAuto, checkRed, landed, onClosed, one, jobs, project,
    /** Returns [status, words]. The body is the raw bytes, because the signature is over those. */
    receive(raw, headers) {
      if (!same(headers['x-hub-signature-256'], 'sha256=' + hmac(config.github.webhookSecret, raw))) return [401, 'That signature is not right.']
      const id = headers['x-github-delivery'], kind = headers['x-github-event']
      if (!/^[\w-]{8,64}$/.test(id ?? '')) return [400, 'No delivery id.']
      let e
      try { e = JSON.parse(raw) } catch { return [400, 'Not JSON.'] }
      const work = []
      const fresh = db.tx(() => {
        // The id is not part of what is signed, so the same bytes under a new id are a repeat as well.
        for (const k of [`github:${id}`, `github:${sha256(raw)}`]) if (!db.run('insert or ignore into deliveries(id, created) values (?, ?)', k, iso())) return false
        if (!Object.hasOwn(handlers, kind)) return true
        if (!e.repository || kind === 'installation_repositories') { handlers[kind](e); return true }
        const p = db.get('select * from projects where github_id = ? and install = ? and gone is null', e.repository.id, e.installation?.id)
        if (!p) return true
        if (e.repository.full_name !== p.repo || (e.repository.default_branch && e.repository.default_branch !== p.default_branch)) {
          p.repo = e.repository.full_name; p.default_branch = e.repository.default_branch ?? p.default_branch
          db.run('update projects set repo = ?, default_branch = ? where id = ?', p.repo, p.default_branch, p.id)
        }
        handlers[kind](e, p, f => work.push(f))
        return true
      })
      for (const f of work) quiet((async () => f())())   // GitHub waits ten seconds at most, so anything slow comes after the answer
      return [200, fresh ? 'ok' : 'seen before']
    },
    /** Every minute: what a webhook may have missed for the pull requests that merge by themselves. */
    async minute() {
      for (const j of jobs(`j.state = 'open' and p.auto_merge = 1 and p.gone is null`)) await quiet(tryAuto(j.id))
      for (const j of jobs(`j.state = 'merged' and j.by_hand = 0 and j.revert_pr is null and j.merged >= ?`, new Date(ctx.now() - 864e5).toISOString())) await quiet(checkRed(j.id))
    },
    /** Every hour: everything else a lost webhook could have told us. */
    async hour() {
      for (const j of jobs(`j.state = 'open' and p.gone is null`)) await quiet((async () => {
        const pr = await github.pull(project(j), j.pr)
        if (pr.merged) onMerged(j, pr); else if (pr.state !== 'open') onClosed(j); else onHead(j, pr.head.sha)
      })())
      for (const j of jobs(`j.state = 'closed' and j.closed >= ? and p.gone is null`, new Date(ctx.now() - WINDOW).toISOString())) await quiet(landed(j.id))
      for (const p of db.all('select * from projects where on_ = 1 and gone is null')) await quiet(syncIssues(p))
    },
  }
}
