// CI watch: one issue per red workflow, closed on green, and a Claude Code fix run per issue.
import { gh, listRepos } from './github.js';

// The fix runs in GitHub Actions (.github/workflows/fix.yml): Claude Code in a
// throwaway checkout reproduces the failure, fixes the root cause, re-runs the step and opens the
// PR. A Worker can't run a test suite, so it only hands the job off.
const FIXER = 'nulljosh/trippy';
const dispatchFix = (env, repo, run, issue) => gh(env, `/repos/${FIXER}/actions/workflows/fix.yml/dispatches`, {
  method: 'POST',
  body: JSON.stringify({ ref: 'main', inputs: { repo, run_id: String(run.id), issue: String(issue) } })
});

// Latest completed run per workflow decides. Red with no open issue: file one. Green with an
// open issue: close it. One issue per failing workflow, not per failing run, so a workflow that
// stays red (a 30 minute cron) can't file a new copy every tick.
const verdict = ['success', 'failure', 'timed_out']; // a cancelled run (superseded push) says nothing
// A run someone started (the app asking Samantha, a manual release) is not CI. Red, it went to whoever pressed the button; green, it still counts.
const says = r => verdict.includes(r.conclusion) && !(r.event === 'workflow_dispatch' && r.conclusion !== 'success');
export function ciPlan(runs, state) {
  const latest = new Map();
  const rerunning = new Set(runs.filter(r => r.status !== 'completed' && r.run_attempt > 1).map(r => r.workflow_id)); // wait for the answer
  for (const r of runs) if (says(r) && !latest.has(r.workflow_id) && !rerunning.has(r.workflow_id)) latest.set(r.workflow_id, r);
  const open = [], close = [];
  for (const [wf, r] of latest) {
    const had = state[wf]?.issue;
    if (r.conclusion === 'success') { if (had) close.push({ wf, issue: had }); }
    else if (!had) open.push(r);
  }
  return { open, close };
}

// A red run where no job failed never got a runner (GitHub cancels the job after about 20 minutes).
// That is capacity, not code: rerun it, and only file an issue once three tries have gone nowhere.
export const failed = jobs => jobs.filter(j => ['failure', 'timed_out'].includes(j.conclusion));
export const noRunner = (run, jobs) => jobs.length > 0 && !failed(jobs).length && (run.run_attempt || 1) < 3;

// The newest runs can miss a workflow with an open issue: an old run was rerun, or the workflow is
// rarely run. Ask for that workflow by id. A deleted one can never go green, so its issue closes.
async function settle(env, repo, branch, runs, state) {
  const gone = [];
  for (const wf of Object.keys(state)) {
    if (!state[wf]?.issue || runs.some(r => String(r.workflow_id) === wf && says(r))) continue;
    const info = await gh(env, `/repos/${repo}/actions/workflows/${wf}`).catch(e => { if (String(e).includes('-> 404')) return { state: 'deleted' }; throw e; });
    if (info.state === 'deleted') { gone.push({ wf, issue: state[wf].issue }); continue; }
    const { workflow_runs: more = [] } = await gh(env, `/repos/${repo}/actions/workflows/${wf}/runs?branch=${branch}&per_page=10`);
    runs.push(...more);
  }
  return gone;
}

// Flag red CI on every repo's default branch: one issue per newly-red workflow (state in KV,
// one key per repo), naming the failed jobs/steps and linking the run, then dispatches the fixer.
// If the dispatch fails, `why` says so in the report.
export async function ciCheck(env) {
  const repos = await listRepos(env);
  const flagged = [];
  for (const { full_name: repo, default_branch: branch } of repos) {
    try {
      const { workflow_runs: runs = [] } = await gh(env, `/repos/${repo}/actions/runs?branch=${branch}&per_page=50`);
      const key = `ci2:${repo}`;
      const state = (await env.KV.get(key, 'json').catch(() => null)) || {};
      const gone = await settle(env, repo, branch, runs, state);
      const { open, close } = ciPlan(runs, state);
      for (const { wf, issue } of [...close, ...gone]) {
        await gh(env, `/repos/${repo}/issues/${issue}`, { method: 'PATCH', body: JSON.stringify({ state: 'closed', state_reason: 'completed' }) }).catch(e => { if (!/-> (404|410)/.test(String(e))) throw e; }); // keep the state unless the issue itself is gone
        delete state[wf];
        await env.KV.put(key, JSON.stringify(state));
      }
      for (const run of open) {
        const { jobs = [] } = await gh(env, `/repos/${repo}/actions/runs/${run.id}/jobs?per_page=100`);
        if (noRunner(run, jobs)) {
          await gh(env, `/repos/${repo}/actions/runs/${run.id}/rerun-failed-jobs`, { method: 'POST' }).catch(e => console.log('rerun', repo, String(e.message || e).slice(0, 200)));
          continue;
        }
        const failedJobs = failed(jobs);
        const title = `[tripwire] CI failing: ${run.name || 'workflow'} #${run.run_number}`;
        const lines = [
          `CI is red on \`${branch}\`: [${run.name || 'workflow'} #${run.run_number}](${run.html_url}), conclusion \`${run.conclusion}\`.`,
          '',
          ...failedJobs.map(j => `- **${j.name}**: ${(j.steps || []).filter(s => s.conclusion === 'failure').map(s => s.name).join(', ') || 'failed'}`),
          '',
          '---',
          'tripwire is on it: a fix PR or an explanation lands here shortly.',
        ];
        // The app files the same issue when someone presses Fix on its Tests page, and has the fix in hand already.
        const same = `[tripwire] CI failing: ${run.name || 'workflow'} #`;
        const there = [await gh(env, `/repos/${repo}/issues?state=open&per_page=100`)].flat().find(i => i.title?.startsWith(same));
        if (there) { state[run.workflow_id] = { run: run.id, issue: there.number }; await env.KV.put(key, JSON.stringify(state)); continue; }
        const opened = await gh(env, `/repos/${repo}/issues`, {
          method: 'POST',
          body: JSON.stringify({ title, body: lines.join('\n'), labels: ['tripwire'] })
        }).catch(async e => { // label may not exist
          if (!String(e).includes('422')) throw e;
          return gh(env, `/repos/${repo}/issues`, { method: 'POST', body: JSON.stringify({ title, body: lines.join('\n') }) });
        });
        state[run.workflow_id] = { run: run.id, issue: opened.number };
        await env.KV.put(key, JSON.stringify(state));
        let why;
        try { await dispatchFix(env, repo, run, opened.number); } catch (e) { why = `fixer dispatch failed: ${String(e.message || e).slice(0, 200)}`; }
        flagged.push({ repo, run: run.html_url, issue: opened.html_url, fix: why ? undefined : 'dispatched', why });
      }
    } catch (e) { console.log('ci', repo, String(e.message || e).slice(0, 200)); } // no Actions on the repo, or API hiccup
  }
  return flagged;
}
