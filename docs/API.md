# API

The web version (`service/`, not open yet) already answers over HTTP. These are the main routes in `service/src/routes.js`. All of them take and return JSON.

Today you must be signed in with GitHub in a browser: the routes read the session cookie. There are no API keys yet, so nothing outside the web page can call them.

| Route | What it does |
| --- | --- |
| `GET /health` | Says the service and its database are up |
| `GET /api/me` | Who is signed in, and their team |
| `POST /api/team/switch` | Change team |
| `GET /api/projects` | The team's projects |
| `POST /api/projects/:id` | Change one project's settings |
| `GET /api/issues` | The open issues |
| `POST /api/issues/:id/fix` | Queue a fix for one issue |
| `POST /api/fix-all` | Queue a fix for every issue, or every issue in one project |
| `GET /api/jobs`, `GET /api/jobs/:id` | Fixes in the queue, running and done |
| `POST /api/jobs/:id/stop`, `/retry`, `/merge`, `/close`, `/takeback` | Act on one fix |
| `GET /api/money` | What was charged, and for which fix |
| `POST /api/money/limit`, `/api/money/card` | The monthly limit and the card |
| `GET /api/team`, `POST /api/team/invite`, `/api/team/remove` | Team members |
| `GET /api/stream` | Live updates as server-sent events |
| `POST /api/signout` | Sign out |

## Next, in order

1. API keys: made on the account page, kept only as a hash, sent as `Authorization: Bearer`. Read keys and write keys are separate, and a key never reaches the card or team routes.
2. An MCP server over the same routes, so Claude can list issues, queue a fix and read a job. Merging stays a person's click unless auto-merge is on and real tests passed twice.
3. This page becomes the public reference, with one example per route.

`service/src/engine/drivers/mcp.js` is not that server. It is the pipe that gives the fixer its own tools.
