import assert from 'node:assert/strict';
import { diff } from './worker.js';
const a = { paths: { '/v1/charges': { get: { parameters: [{ name: 'limit' }] }, post: { requestBody: { content: { 'application/json': { schema: { required: ['amount'] } } } } } }, '/v1/old': { delete: {} } } };
const b = { paths: { '/v1/charges': { get: {}, post: { requestBody: { content: { 'application/json': { schema: { required: ['amount', 'currency'] } } } } } }, '/v1/new': { get: {} } } };
const d = diff(a, b);
assert.deepEqual(d.removed, ['DELETE /v1/old']);
assert.deepEqual(d.added, ['GET /v1/new']);
assert.deepEqual(d.changed, [
  { op: 'GET /v1/charges', lostParams: ['limit'], newRequired: [] },
  { op: 'POST /v1/charges', lostParams: [], newRequired: ['currency'] }
]);
assert.deepEqual(diff(a, a), { removed: [], added: [], changed: [] });
console.log('ok');
const { ciPlan } = await import('./ci.js');
const run = (workflow_id, id, conclusion) => ({ workflow_id, id, conclusion });
// newest first: wf 1 red twice (one issue only), wf 2 red with an open issue (skip), wf 3 green with an open issue (close), wf 4 cancelled (ignore)
const plan = ciPlan([run(1, 9, 'failure'), run(1, 8, 'failure'), run(2, 7, 'failure'), run(3, 6, 'success'), run(4, 5, 'cancelled')], { 2: { issue: 20 }, 3: { issue: 30 } });
assert.deepEqual(plan.open.map(r => r.id), [9]);
assert.deepEqual(plan.close, [{ wf: 3, issue: 30 }]);
const { parseModelJSON, fromB64, toB64 } = await import('./github.js');
assert.deepEqual(parseModelJSON('```json\n{"a.js":"x"}\n```'), { 'a.js': 'x' });
assert.deepEqual(parseModelJSON({ 'a.js': 'x' }), { 'a.js': 'x' });
assert.equal(parseModelJSON('sorry, here is'), null);
assert.deepEqual(ciPlan([run(5, 2, 'cancelled'), run(5, 1, 'failure')], {}).open.map(r => r.id), [1]); // cancelled newer run doesn't hide the red one
// a red run started by hand files nothing and leaves the older verdict standing; a green one can still close an issue
const byHand = (wf, id, c) => ({ ...run(wf, id, c), event: 'workflow_dispatch' });
assert.deepEqual(ciPlan([byHand(7, 2, 'failure'), byHand(8, 4, 'failure'), run(8, 3, 'failure'), byHand(9, 5, 'success')], { 9: { issue: 90 } }),
  { open: [run(8, 3, 'failure')], close: [{ wf: 9, issue: 90 }] });
assert.equal(fromB64(toB64('Beyonc\u00e9 \u2014 ok')), 'Beyonc\u00e9 \u2014 ok');
assert.equal(fromB64(Buffer.from('caf\u00e9').toString('base64')), 'caf\u00e9');
// a rerun under way means no verdict yet, in either direction
assert.deepEqual(ciPlan([{ ...run(6, 2, null), status: 'queued', run_attempt: 2 }, run(6, 1, 'failure')], {}), { open: [], close: [] });
const { noRunner, ciCheck } = await import('./ci.js');
assert.equal(noRunner({ run_attempt: 1 }, [{ conclusion: 'success' }, { conclusion: 'cancelled' }]), true);
assert.equal(noRunner({ run_attempt: 3 }, [{ conclusion: 'cancelled' }]), false); // three tries, then say so
assert.equal(noRunner({ run_attempt: 1 }, [{ conclusion: 'cancelled' }, { conclusion: 'failure' }]), false);
// ciCheck end to end: 70 is a deleted workflow (close), 71 went green on an old rerun (close), 72 is still red (leave), 73 never got a runner (rerun, no issue)
const kv = { 'repos:list': [{ full_name: 'me/r', default_branch: 'main' }], 'ci2:me/r': { 70: { issue: 1 }, 71: { issue: 2 }, 72: { issue: 3 } } };
const wrote = [];
const realFetch = globalThis.fetch;
globalThis.fetch = async (url, init = {}) => {
  const path = url.replace('https://api.github.com/repos/me/r', '');
  if (init.method) { wrote.push(`${init.method} ${path}`); return Response.json({}); }
  if (path.startsWith('/actions/runs?')) return Response.json({ workflow_runs: [run(73, 9, 'failure')] });
  if (path.startsWith('/actions/runs/9/jobs')) return Response.json({ jobs: [{ conclusion: 'cancelled' }] });
  if (path === '/actions/workflows/70') return Response.json({ state: 'deleted' });
  if (/^\/actions\/workflows\/\d+$/.test(path)) return Response.json({ state: 'active' });
  return Response.json({ workflow_runs: [path.includes('/71/') ? run(71, 5, 'success') : run(72, 4, 'failure')] });
};
const flagged = await ciCheck({ KV: { get: async k => structuredClone(kv[k]), put: async (k, v) => { kv[k] = JSON.parse(v); } } });
globalThis.fetch = realFetch;
assert.deepEqual(flagged, []);
assert.deepEqual(wrote.sort(), ['PATCH /issues/1', 'PATCH /issues/2', 'POST /actions/runs/9/rerun-failed-jobs']);
assert.deepEqual(kv['ci2:me/r'], { 72: { issue: 3 } });
// the app filed this one already: it is adopted, not filed twice
const kv2 = { 'repos:list': [{ full_name: 'me/r', default_branch: 'main' }] }, posts = [];
globalThis.fetch = async (url, init = {}) => {
  const path = url.replace('https://api.github.com/repos/me/r', '');
  if (init.method) { posts.push(`${init.method} ${path}`); return Response.json({}); }
  if (path.startsWith('/actions/runs?')) return Response.json({ workflow_runs: [{ ...run(74, 9, 'failure'), name: 'Tests', run_number: 41 }] });
  if (path.startsWith('/issues?')) return Response.json([{ number: 12, title: '[tripwire] CI failing: Tests #40' }]);
  return Response.json({ jobs: [{ conclusion: 'failure' }] });
};
await ciCheck({ KV: { get: async k => structuredClone(kv2[k]), put: async (k, v) => { kv2[k] = JSON.parse(v); } } });
globalThis.fetch = realFetch;
assert.deepEqual([posts, kv2['ci2:me/r']], [[], { 74: { run: 9, issue: 12 } }]);
console.log('ci ok');
