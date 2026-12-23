# Hosted Trippy: how it fits together

A person connects GitHub, picks projects, sets a monthly limit. Trippy fixes their issues and opens pull requests.
They pay `$5` for a fix that merges and stays in for 14 days, and nothing otherwise.

Node 22, ES modules, `node:http`, `node:sqlite`. Dependencies: `@anthropic-ai/sdk` and `stripe`. No framework, no build step. Tests: `cd service && npm test` (`node --test`).

## Parts

| Part | Where | Holds |
|---|---|---|
| Server | `src/server.js`, `src/routes.js`, `src/hooks.js` | sessions, web app, GitHub webhooks |
| Data | `src/db.js` | one SQLite file, the tables below |
| GitHub | `src/github.js` | the App's key; mints a token for one project, one hour |
| Money | `src/money.js`, `src/stripe.js` | charges, limits, monthly bill |
| Worker | `src/worker.js` | takes one job at a time: clone, engine, push, pull request |
| Engine | `src/engine/` | the model loop, the box, the tests, the last reader, the cost of every call |
| Web app | `web/` | static, talks to `/api` |
| Pretend GitHub and Stripe | `fake/` | so all of it runs with no account |
| Measuring | `bench/` | real bugs with the maintainers' tests held back |

## Rules that hold everywhere

1. The model never gets a token, a shell on the host, or a way out of its box. Its only tools act inside the box.
2. The box has no secrets in it at any time. While the model works and tests run it has no network. Only setup (installing packages, before the model has written anything) can reach package registries, and only to read from them: a bad package must not be able to publish the customer's code to a registry it controls.
3. One box per job, thrown away after. In production the box must run under a real sandbox (`BOX_RUNTIME=runsc` or a microVM runtime). The worker refuses to start in production with plain `runc`.
4. Clone uses a read-only token for that one project. The push uses a second token, made after the engine has finished, in a clean clone that only ever receives the diff as data. git hooks, filters, `.gitattributes` drivers and submodules from the project never run on the host.
5. `refuse(files)` paths are never written: `.github/workflows/`, `.github/actions/`, `.claude/`, `.mcp.json`, `.env*`, key files, `.git*` config that runs code.
6. Issues written by strangers (author is not OWNER, MEMBER or COLLABORATOR) wait for a yes from the customer, one by one. Comments by strangers are left out of the prompt until then.
7. Auto-merge is off until a team has merged five fixes by hand, then it is their choice per project. It needs the project's real tests to have passed in two separate runs on the exact commit, up to date with the default branch, and the last reader's yes.
8. Nobody pays more than their limit. No job starts when `(charged + waiting + open fixes) x price` would pass it. A merge that would pass it is free.
9. A charge is made when a fix merges, waits 14 days, and is dropped if the fix is reverted or the customer takes it back. Stripe stays in test mode: a live key is refused unless `TRIPPY_LIVE=yes`.
10. Every try is logged with its cost and how it ended, including failures.
11. Tries that nobody pays for are limited, or one account could run up our bill by never merging. A new team may have 3 pull requests open at once, plus 1 for each fix it has merged, up to 20. Without a card on file a team gets 3 fixes in all. When a team's unpaid model cost in a month passes `$10 + what it was charged`, new jobs wait and the reason is shown.
12. A fix that is closed and then lands anyway (the same change in the default branch within 14 days, matched by `git patch-id`) counts as merged. The customer is told so before they connect, and can still take it back.
13. People are told, before they connect, that their code is sent to Anthropic's Claude to write the fix and may be kept there for up to 30 days, and that Trippy keeps the diff but deletes its copy of the code when the job ends.

## Engine

```js
import { fix } from './engine/index.js'
const result = await fix(task, opts)
```

- `task = { repo, dir, base, issue: { number, title, body, comments: [{ author, text }] }, log?, rules?, setup?, test? }`. `dir` is a checkout with no token in it; `base` is its commit, and only what is committed there is used. `setup` is a command run after the packages are installed (it has the code, but no network); `test` replaces the test command that was found.
- `opts = { driver: 'api' | 'claude', model, effort, maxUsd, maxMinutes, testMinutes, signal, onStep(step, text) }` (5 dollars, 45 minutes and 10 minutes for one test run unless said otherwise; the first two are hard limits). Steps: `setup`, `write`, `test`, `review`.
- `api` uses `@anthropic-ai/sdk` with `ANTHROPIC_API_KEY` and is what the service runs. `claude` runs the installed Claude Code (`--restricted`, no built-in tools, the same box tools over MCP) for the owner's own use and for measuring. Same prompt and tools in both.
- Result:

```js
{ outcome: 'ready' | 'part' | 'done' | 'stuck' | 'failed',
  summary, why,            // plain words; why is set when not ready
  files: [], diff,         // text diff against base (git diff --binary)
  tests: { command, before: { ok, passed, failed }, after: [{ ok, passed, failed, seconds }], proof },
                           // proof: true when a test added by the fix fails on the old code and passes on the new
  review: { verdict: 'merge' | 'hold', why },
  cost: { usd, calls: [{ step, model, input, cacheRead, cacheWrite, output, usd, ms }] },
  seconds }
```

- `ready` and `part` have a `diff`; the others have none, so it cannot be sent by mistake. `ready` with `review.verdict: 'hold'` may be opened, but a person has to read it and it never merges by itself: the last reader was not happy, or tests were removed, skipped or loosened. `review` and `tests.before` can be null.
- `stuck`: nothing in the project can move it along, it needs a refused path, its packages are not public, or the language is not supported. `failed`: a limit, a stop, a crash, a model that declined, or tests that broke and stayed broken. `fix` never throws.
- `late: true` on a test run means it did not finish in time. Failures that were there before are not held against the fix.
- Code and network are never in the box together. The registries are read through a pipe to a GET-only mirror on our side while the box holds only manifests and lockfiles; then the way out is shut, the code goes in, and install scripts and builds run. The box has no network interface at any time.
- `BOX_*`: `BOX_RUNTIME`, `BOX_IMAGE` (built from `box/` when unset), `BOX_MEMORY` 6g, `BOX_DISK` 4g (memory too), `BOX_CPUS`, `BOX_PIDS`, `BOX_PROXY` and `BOX_CA` for a company proxy in front of the mirror (they default to `HTTPS_PROXY` and `NODE_EXTRA_CA_CERTS`).
- By hand: `node src/engine/cli.js --dir <checkout> --issue <file.md> --driver claude`.

## Data

Ids are text (`crypto.randomUUID()`), times are ISO strings, money is whole cents.

- `users(id, github_id, login, name, avatar, created)`
- `teams(id, name, creator, limit_cents, price_cents, stripe_customer, stripe_ready, paused, created)`: `limit_cents` 0 means nothing starts. `paused` is the reason when a payment failed
- `members(team, user, role)`: `owner` or `member`
- `invites(token_hash, team, role, by_user, created, used)`
- `sessions(id_hash, user, team, csrf, token, synced, created, expires)`: `token` is the person's GitHub sign-in, encrypted with a key made from `SESSION_SECRET`, and goes when the session does
- `installs(id, team, account, account_id, account_type, created, gone)`: GitHub's installation id. One team each, connected only by someone GitHub says administers it. `account_id` is what rule 11 counts by, so a new team or a new installation starts no new allowance
- `access(user, project)`: who can push to what, read from GitHub with their own sign-in every ten minutes. A project a person cannot push to is not shown to them, whatever team they are in
- `projects(id, team, install, github_id, repo, private, default_branch, on_, auto_merge, rules, setup, test, open_hint, gone, created)`
- `issues(id, project, number, title, body, author, trusted, approved, approved_hash, assoc, url, state, updated)`: a yes covers the words as they were. Changed afterwards, it needs a new one
- `jobs(id, team, project, issue, state, step, why, summary, diff, files, tests, review, branch, base, head, pr, pr_url, merge_sha, by_hand, cost_usd, seconds, tries, lease, worker, account, cents, part, pushed, ours, merging, updates, revert_pr, created, started, finished, merged, closed)`: `cents` is the price when it was queued, `pushed` the commit Trippy made, `ours` the newest commit on the branch that is still only Trippy's
- `calls(id, job, step, model, input, cache_read, cache_write, output, usd, ms, created)`
- `charges(id, team, job, cents, state, waived, created, due, invoiced, dropped, reason, stripe_item, bill)`: state `waiting`, `due`, `billed`, `dropped`. One per job at most. A free one is `dropped` with `waived` 1
- `bills(id, team, month, cents, state, invoice, url, tries, created, paid)`: one invoice per team and month, with a line per fix. State `new`, `sent`, `paid`, `failed`
- `feed(seq, team, job)`: written by triggers, read by `/api/stream`, so a worker in another process shows up too
- `events(id, team, job, kind, text, created)`: what the web app shows as history
- `deliveries(id, created)`: GitHub and Stripe webhook ids already handled

Job states: `queued`, `working`, `open` (pull request is up), `merged`, `closed`, `done` (nothing to change), `person` (needs a person, see `why`), `failed`, `stopped`, `reverted`. Steps while working: `clone`, `setup`, `write`, `test`, `review`, `push`.

The limit is per calendar month (UTC): charged is what became due this month, waiting is everything inside its 14 days, open is every job queued, working or up as a pull request. A charge is billed in the month it becomes due, so no bill can pass the limit. Pressing Fix is refused when the money limit has no room. For every other reason (rule 11, a failed payment, a limit lowered since) the job stays `queued` with the reason in `why`, and starts by itself when the reason goes.

## HTTP

JSON in and out. Session is an `HttpOnly; Secure; SameSite=Lax` cookie. Every write needs the `x-csrf` header with the value from `/api/me`. Errors are `{ error: "plain words" }` with a fitting status. Every row is looked up through the session's team and the person's own access on GitHub; anything else is a 404. A 401 means sign in again.

| Route | Gives or does |
|---|---|
| `GET /auth/github`, `GET /auth/github/callback` | sign in through the GitHub App (state, PKCE) |
| `GET /install` | to GitHub, to pick projects; comes back to `/app`, where the server checks with GitHub and goes on to `/app/projects` |
| `POST /api/signout` | |
| `GET /api/me` | `{ user: {login,name,avatar}, team: {id,name,role}, teams: [{id,name}], csrf, price, limit, used: {charged, waiting, open, left}, card: bool, canAutoMerge, mergedByHand, installed, blocked, demo }` (`blocked` is null, or why nothing new can start, in plain words) money in cents |
| `POST /api/team/switch {id}` | |
| `GET /api/projects` | `[{ id, repo, private, on, autoMerge, rules, setup, test, openIssues }]` |
| `POST /api/projects/:id` | any of `{ on, autoMerge, rules, setup, test }` |
| `GET /api/issues?project=` | `[{ id, project, repo, number, title, body, url, author, trusted, approved, job: { id, state } or null }]` |
| `POST /api/issues/:id/fix` | queues it and gives the job; `{ yes: true }` is needed for a stranger's issue |
| `POST /api/fix-all {project?}` | queues every trusted issue that fits the limit; `{ queued, skipped, why }` |
| `GET /api/jobs?state=` | newest first `[{ id, repo, number, title, state, step, why, summary, files, tests, review, prUrl, seconds, created, merged, charge }]`. `charge` is null or `{ cents, state, due, waived, reason }`; `files`, `tests` and `review` as the engine gives them |
| `GET /api/jobs/:id` | the same plus `diff`, `events: [{ kind, text, created }]` |
| `POST /api/jobs/:id/stop`, `/retry`, `/merge`, `/close`, `/takeback` | each gives the job. Retry makes a new job and gives that one. Take back works for 14 days after the merge and drops the charge |
| `GET /api/money` | `{ price, limit, month: { charged, waiting, dropped, waived }, charges: [{ id, repo, number, title, prUrl, cents, state, waived, reason, created, due }], bills: [{ id, month, cents, state, url, created }] }` |
| `POST /api/money/limit {cents}` | owners only |
| `POST /api/money/card` | `{ url }` to Stripe's page, owners only |
| `GET /api/team`, `POST /api/team/invite {role}`, `POST /api/team/remove {login}`, `GET /join/:token` | team: `{ id, name, role, members: [{ login, name, avatar, role }], invites: [{ role, created }] }`. Invite gives `{ url }`, works once and for 7 days. The join page asks first: a plain form that posts to the same address |
| `GET /api/stream` | server-sent events: `job` with the changed job, `me` when money changes |
| `GET /api/score` | public, no sign-in: the scoreboard, `bench/results/score.json` as it is (`{ runs: [] }` until there is one) |
| `POST /hooks/github`, `POST /hooks/stripe` | signed webhooks |
| `GET /health` | |

Pages: `/` (what it is and the price), `/app` (work), `/app/projects`, `/app/money`, `/app/team`, `/score`.

## Running it

`npm run demo` starts the service with the pretend GitHub, the pretend Stripe and a sample project, on one port, with no account. Everything else comes from the environment, read once in `src/config.js`: `PUBLIC_URL`, `DATA_DIR`, `SESSION_SECRET`, `GITHUB_APP_ID`, `GITHUB_APP_SLUG`, `GITHUB_CLIENT_ID`, `GITHUB_CLIENT_SECRET`, `GITHUB_PRIVATE_KEY`, `GITHUB_WEBHOOK_SECRET`, `GITHUB_API` and `GITHUB_WEB` (for the pretend one), `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`, `STRIPE_API` (for the pretend one), `TRIPPY_LIVE`, `PORT`, `HOST`, `TRUST_PROXY`, `JOB_MAX_USD`, `JOB_MAX_MINUTES`, `JOBS_PER_PROJECT`, `FREE_OPEN`, `MAX_OPEN`, `NO_CARD_FIXES`, `FREE_COST_USD` (rule 11), `ANTHROPIC_API_KEY`, `ENGINE_DRIVER`, `ENGINE_MODEL`, `ENGINE_EFFORT`, `BOX_RUNTIME`, `BOX_IMAGE`.
