# How it works

Two halves that share a name and a GitHub label: the apps fix issues, the watcher files them.

## The apps

| Path | What |
|---|---|
| `app/Sources/TripwireCore` | Shared by every app |
| `Board` | Everything on screen, the sweep, and merging |
| `Fixer` | Gets the code, has the fix written, opens the pull request |
| `Shelf` | One shared copy of each project's code, so a fix only downloads what changed |
| `Builds` | The newest verdict of every workflow on every main branch. A red one is filed as an issue and fixed like any other |
| `Tally` | How much was open over time, and how long the rest takes. The Progress page draws it with Swift Charts |
| `Green` | The Tests page: every project with its red workflows and red pull requests. Fix all tests runs a round a minute until nothing is failing or what is left needs a person. A red pull request gets a commit on its own branch, never by force, three goes each. A failure without a log never got a machine, so it is only started again |
| `AppStore`, `StoreBoard` | App Store Connect: every app and version, what Apple said, the search words, and the issues that come out of a rejection |
| `AppleSession` | The person's own sign-in, on Apple's page in a web view. `asc` is used when there is none |
| `Engine`, `Ollama`, `Local` | The models: Claude Code and Codex, Samantha, and installing her |
| `GitHub`, `SignIn` | The GitHub API and the sign-in |
| `app/Sources/TripwireMac` | The Mac app. `Background` owns everything that runs with the window closed, and the menu bar item |
| `app/Sources/TripwireStore` | The App Store page and its tabs, moved in from Cyllene. Mac only. Every write asks first |
| `app/Phone` | The iPhone and iPad app. It has no git, so it hands issues to `fix.yml` |
| `app/Sources/tripwire` | The command line tool |

A sweep sorts the issues first: easy ones go first, and each gets a level that picks its model. `Usage` reads the plan's limits from Claude Code's own output, and `Board.allowed` slows or rests the sweep. `Load` does the same for the Mac: it measures the app, its helpers and everything else every 15 seconds, and fewer fixes start when the Mac is busy, hot or short of memory. Helpers run at low priority. Each fix starts from a fresh clone. The model gets no shell and no token, and `Fixer.refuse` turns down changes to CI and keys. A pull request closes its issue when it is merged, by you or, if you turned that on, by the app once every test has passed.

## The watcher

`worker.js` runs on Cloudflare every hour. It compares each vendor's OpenAPI spec with the copy from last time, finds the calls in your repos, and opens an issue. `ci.js` opens one issue per red workflow and starts `.github/workflows/fix.yml`. State lives in Cloudflare KV. `web/` is the landing page and `tui/` a terminal view of the last report.

## Landing page

`web/index.html` is static. `web/demo.js` turns its first section into a working sample of the app: made-up issues, a sweep that runs, diffs and Merge. It sends nothing anywhere. Without scripts the headline and a picture stay. Colours and sizes come from `web/tokens.css`, shown at `/brand`.
