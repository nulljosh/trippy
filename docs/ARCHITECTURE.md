# How it works

Two halves that share a name and a GitHub label: the apps fix issues, the watcher files them.

## The apps

| Path | What |
|---|---|
| `app/Sources/TripwireCore` | Shared by every app |
| `Board` | Everything on screen, the sweep, and merging |
| `Fixer` | Gets the code, has the fix written, opens the pull request |
| `Gate`, `Judge` | What has to hold before anything merges by itself (`Board.judge`), and taking a merge back |
| `Shelf` | One shared copy of each project's code, so a fix only downloads what changed |
| `Builds` | The newest verdict of every workflow on every main branch. A red one is filed as an issue and fixed like any other |
| `Tally` | How much was open over time, and how long the rest takes. The Progress page draws it with Swift Charts |
| `Tries` | One line for each go a model had, and one for what became of it, in `tries.jsonl` beside `state.json`. Only ever added to, and only on this Mac. `tripwire-cli tries` adds it up. A model picker that learns starts from this file |
| `Green` | The Tests page: every project with its red workflows and red pull requests. Fix all tests runs a round a minute until nothing is failing or what is left needs a person. A red pull request gets a commit on its own branch, never by force, three goes each. A failure without a log never got a machine, so it is only started again |
| `AppStore`, `StoreBoard` | App Store Connect: every app and version, what Apple said, the search words, and the issues that come out of a rejection |
| `AppleSession` | The person's own sign-in, on Apple's page in a web view. `asc` is used when there is none |
| `Ask` | The question on a stuck issue, its answers to press, and what an answer sets going |
| `StripeSession` | The same for Stripe: its sign-in page, then its dashboard, inside the Money page. Only stripe.com fills the view. Used on the iPhone, and on a Mac without Stripe's own tool |
| `CatSignIn`, `CatPass` | RevenueCat in the browser: a page that listens on this Mac only for the one answer, and the pass it gets, renewed before it runs out |
| `Money`, `MoneyPage` | Apple's sales reports through `asc`, Stripe through its own `stripe` tool (or a pasted key), RevenueCat, and the page that adds them up. `Monthly` keeps Stripe from being counted twice when RevenueCat counts it too |
| `Launch`, `LaunchPage` | The Launch page. `Kit` reads a project's `launch` folder (`producthunt.md`, `reddit.md` or a `reddit` folder, `Post:` lines), `ProductHunt` reads the maker's pages with a token, `Plan` is what App Store Connect sells inside an app, and `Launch.steps` turns all of it into what to do next. It only reads: posting is a button on the other site's own page |
| `Engine`, `Ollama`, `Local` | The models: Claude Code and Codex, Samantha, and installing her |
| `GitHub`, `SignIn` | The GitHub API and the sign-in |
| `app/Sources/TripwireMac` | The Mac app. `Background` owns everything that runs with the window closed, and the menu bar item |
| `app/Sources/TripwireStore` | The App Store page and its tabs, moved in from Cyllene. Mac only. Every write asks first |
| `app/Phone` | The iPhone and iPad app. It has no git, so it hands issues to `fix.yml`. On a narrow screen its pages are tabs along the bottom: Issues, Tests, Progress, Money, and More for the sidebar |
| `TripwireCore/Update.swift`, `TripwireMac/UpdateRow.swift` | The Mac app looks for a newer release every 6 hours and offers it in Settings |
| `TripwireMac/App.swift` | The menus and keys. Command 1 to 7 open Issues, Pull requests, Tests, App Store, Progress, Money and Launch |
| `app/Sources/tripwire` | The command line tool |

A sweep sorts the issues first: easy ones go first, and each gets a level that picks its model. `Usage` reads the plan's limits from Claude Code's own output, and `Board.allowed` slows or rests the sweep. `Load` does the same for the Mac: it measures the app, its helpers and everything else every 15 seconds, and fewer fixes start when the Mac is busy, hot or short of memory. Helpers run at low priority. Each fix starts from a fresh clone. The model gets no shell and no token, and `Fixer.refuse` turns down changes to CI and keys. A pull request closes its issue when it is merged, by you or, if you turned that on, by the app.

## Merging by itself

`Board.judge` is the only way there, for one fix, for several sent together and for one that takes a fix back. All of this has to hold for the commit that is merged:

1. It touches nothing in `GitHub.refuse` and takes nothing away from the tests (`Gate.weaker`).
2. It has everything the main branch has. If not, the main branch is brought in and the tests start over, five times at most.
3. The last reader says MERGE. It has the checkout open, with no shell and no way to write. A FIX is corrected, three times at most; a HOLD stays for a person.
4. The project's own tests passed twice on it, in two separate runs. A test is a step whose command runs tests (`Gate.steps`), not a job with a green tick. After one pass the run is started again. A project where that can't be done is left for a person.

After that the main branch's own tests are followed for a day. When one that passed right before fails right after, Trippy opens a pull request that takes the merge back and opens the issue again.

## The watcher

`worker.js` runs on Cloudflare every hour. It compares each vendor's OpenAPI spec with the copy from last time, finds the calls in your repos, and opens an issue. `ci.js` opens one issue per red workflow and starts `.github/workflows/fix.yml`. State lives in Cloudflare KV. `web/` is the landing page and `tui/` a terminal view of the last report.

## Landing page

`web/index.html` is static. `web/demo.js` turns its first section into a working sample of the app: made-up issues, a sweep that runs, diffs and Merge. It sends nothing anywhere. Without scripts the headline and a picture stay. Colours and sizes come from `web/tokens.css`, shown at `/brand`.
