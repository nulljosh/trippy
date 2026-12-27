# Trippy: where the issue loop stands

Updated 2026-12-24 13:45. Goal: no open issues in any repo and nothing turned down on the App Store, fixed from inside the app, real fixes only. 548 at the start.

## START HERE (2026-12-26 23:07, stopped by Joshua's /save)
About 218 issues open. 16 pull requests merged by hand. Restart with `/loop /trippy`.

1. Merge when green, diff read first: trippy#19 (then release 2.11.1), kernel#206 (close #199, #200, #205), eponym#47, elah#29, plain#71 (look at the pictures), joshuatree#1567 (close #1532, #1540, #1541, #1542).
2. crimecouver#164 is green, held until the Steam session's Web build and CI on main finish green (then close #154, #155, #156, #158, #159).
3. Joshua's: Talli Mac was refused (5.1.1(ix)); deleting the old `notes` repo (brain#2).
4. Held on purpose: patois#145, crimecouver#163, turing#283 and #253, joshuatree#1564 and #1566, kernel#185, echo#68, epiphany#389 and #476, nulljosh.github.io#78.

## Earlier (2026-12-24 17:00)
239 issues open, from 265 in the morning. Start with `/trippy`.

1. Merge joshuatree#1526 (30.38.0) when green, then close #1520 to #1525 with "Merged as part of #1526."
2. Waiting for a GitHub Mac: blackcomb#37, keyrate#52 and #66, patois#140 to #142, plank#73, plain#69 to #71, epiphany#478 and #480, ergot#108.
3. About 95 issues wait on an answer from Joshua, as questions with buttons in the app.
4. Held on purpose: elah#33, nimble#134, #158, #159, epiphany#476, ergot#107, kernel#185, #186, #196, nulljosh.github.io#78, #87, echo#67, #72, melete#154, #158, duke#83.
5. Deploys fail with Cloudflare error 10000 for davey, eponym, kernel, temida: the key needs Pages: Edit.
6. Stripe sign-in in Money has not been tried with a real account. The iPhone still does not see the Mac's questions.

## 2.13.0 (2026-12-27): the App Store page, and money that says what to do

- **Product Hunt signs in through the browser** (`HuntSignIn` in `CatSignIn.swift`), public app, no secret. It only returns to a secure address, so `web/oauth/producthunt.html` hands the answer to the Mac. RevenueCat reads `web/oauth/client.json`. Both files are live. Until someone presses Allow on each, neither has been tried with a real account.
- App Store opens on every app's icon. An app's page is its real listing: words, pictures by device, drop from the Finder, drag into order, one Save. `Listing.swift`, `ListingPage.swift`.
- Money compares the weeks and says how to make more (`Income.swift`).
- Stripe reads through Stripe's own tool when it is signed in on this Mac, so there is no key to paste. RevenueCat signs in through the browser (`CatSignIn.swift`, `CatPass.swift`), read only.
- `build.sh` signs with the Developer ID when there is one. Ad hoc builds looked like a new app to the Keychain every time.

## Model settings (2026-12-27, part of 2.13.0)
- Settings, Model has the models down the side and the picked one on the right: status, version, account, plan, options, plan usage (`ModelPage.swift`). Looking at a model does not switch to it; Use does. The facts come from `claude auth status` and `codex login status` (`About.swift`), and none are saved.

## 2.12.0 (2026-12-27): one estimate, not a range
- Time left is one number. The pace is the last eight days, where a day counts half as much as one two days later, and never less than three tenths of what gets finished. Tried on 11 days of hourly counts from GitHub against other formulas. It is still typically off by a factor of two, because the work comes in bursts, so do not promise more. A better one would need to know when a sweep runs.
- App Store time is a fixed three days for what is with Apple. Nothing measures how long Apple takes yet.
- A rejection you answered has no badge and counts as Apple's turn (`Board.owed`).
- A sign-in that fails no longer erases the saved issues and the Progress history. Signing out still does.

## 2.11.1 (2026-12-26): every go is written down
- `tries.jsonl` beside `state.json` gets one line for each go a model had (model, job, how it ended, time, cost, files, lines) and one for what became of it (merged, closed, held, taken back). `tripwire-cli tries` adds it up. Before, a go that Haiku gave up on and Opus finished left no trace of Haiku.
- A pull request merged by hand no longer counts as closed.
- Why: the 1 to 3 rating barely picks (471 of 525 rated issues got a 2). Next is a small picker that learns from this file and from about 800 finished pull requests on GitHub that name their model. It runs beside the rating first and changes nothing until it is shown to be better.

## 2.11.0 (2026-12-25): the Launch page, and RevenueCat on Money
- **Launch page** (`Launch.swift`, `LaunchPage.swift`), Mac and iPhone: four tiles, three lines on what the numbers add up to, Do next, every app with what there is to buy and its Product Hunt votes, and its launch words with a copy button each. It reads each project's `launch` folder through GitHub, 25 projects to a question (`GitHub.kits`), each app's subscriptions from App Store Connect once a day (`AppleLine.plans`), Product Hunt with a developer token, and Hacker News karma by name. It posts nothing: Product Hunt's API only reads, and Reddit shows nothing to an app that is not signed in.
- **Do next** (`Launch.steps`): a subscription Apple turned down, one that is ready and not sent, one that is unfinished, launch words that still promise one payment, an old name on Product Hunt, an app people get with nothing to buy, an app with no Product Hunt page. One of each kind comes before a second of any. The switch "Free on purpose" in an app's row keeps it out.
- **Money**: RevenueCat with a version 2 secret key (`RevenueCat`, `CatMoney`): what comes in every month, subscribers and trials for each project. `Monthly` adds Stripe unless RevenueCat counts it already. Stripe counts trials too.
- `tripwire-cli launch` prints the page from the real account. On 2026-12-25: 1,030 downloads in 30 days, 10 of them to an app with something to buy, and 21 apps whose subscription is ready and not sent.
- **Not tried with a real account**: a Product Hunt token and a RevenueCat key. Joshua has neither yet, so both were built from their documents and tests. The iPhone page has only been seen as the Mac's narrow picture, until the App workflow's `shots` come back.
- Next: write the Product Hunt words with the model when a project has none, read Reddit as the person who signed in, payouts, and Apple's own subscription report. That report answered "Invalid vendor number" on 2026-12-25, which is what Apple says while there is nothing to report.

## Earlier (2026-12-24 13:45)
260 issues open and about 23 pull requests, from 265 and 63 in the morning. Start with `/trippy`.

1. **2.10.0 is out** (Mac, GitHub, site) and runs on the iMac. It was cut from the branch `stripe-sign-in`; merge #14 when its two Mac checks are green.
2. **Stripe sign-in** has not been tried with a real account. Joshua: Money, Sign In to Stripe.
3. **2.10.1** (branch `answers-that-close`): an answer that ends in "close the issue" closes it (`Ask.ends`). Still open: the iPhone does not see the Mac's questions, because they live in the Mac's `state.json`.
4. **Waiting for a GitHub Mac**: echo#73, eponym#42, keyrate#52, mailbag#33, #37, #38, stormy#16. Talli's click test has a fix on the branch `mac-shots/first-start`.
5. **Deploys that fail with Cloudflare error 10000**: davey, eponym, kernel, temida need a key with Pages: Edit.

## Before that (2026-12-23 23:50)
262 issues and 60 pull requests open, from 290 and 88 at 20:40. Start with `/trippy`.

1. **iPhone app 2.8.0 (6850742030) is Waiting for Review** since 2026-12-23 20:35, with the simulator film, which says it is one. To send again after a rejection: attach the file, `asc review items update --id ITEM --resolved true`, then `asc review submissions-submit`. Without the middle step Apple only says "try again later".
2. **iPhone pages**: pictures of the fixed Progress, Money, App Store and Tests pages come from `app.yml` run 51505289897 (branch `phone-pages`, `phone` input). Look at them (`gh run download`), fix what is off, then release the iPhone app once Apple has approved 2.8.0.
3. **Epiphany is merged but not live** (`cf95d73`, tests green, price unchanged, page looks the same with the new icon). `npm run build && npx wrangler deploy`. The first try was blocked by auto mode.
4. **Not live yet either**: Mailbag's worker (after mailbag#33 merges). Ergot test 2 is written up on the branch `test-2-result`, not merged: run `sh scripts/check.sh`, merge, then `./deploy.sh`.
5. **Nimble**: deploy its worker just before nimble#141 merges, and that waits for #151.
6. Davey's landing leaves out the Pro line until 55.7.0 is in the App Store (note in Davey's own handoff).
7. After Apple approves: a subscription with a monthly allowance, and fixes that run on our side (`service/`, not live). Then Product Hunt, in `docs/ROADMAP.md`.

**The film, graded 2026-12-23 (Joshua: "you decide"): B+.** It shows what Apple asked to see and stays in the submission; pulling it would lose the place in line. The next one (after a rejection, or for 2.9) must fix: the test runner's icon next to Trippy on the Home Screen, a white screen and then "No open issues" before the sign-in page (the second is a bug in the app), Safari's Start Page card where GitHub's page should be, sign-in cancelled instead of finished, no Progress page, and no closing picture.

Waiting for Joshua: kernel#185 and #186 (Pro offer), melete#154, nimble#134, echo#67 and #72 (free or Pro), plain#37, duke#74. The Cloudflare key on GitHub for eponym, kernel, temida and davey needs "Pages: Edit", or their sites only go live from this Mac. brain#4 needs two commands on the Mac Mini. Melete's Apple listing still says Thinkpond.

## 2.10.0 and 2.10.1 (Mac)
- **Stripe sign-in** (`StripeSession.swift`): the Money page no longer opens with a key field. "Sign In to Stripe" shows Stripe's own page inside Trippy, and after that the dashboard. Cookies live in the Keychain (`stripe-web`). Stripe's API does not take a dashboard sign-in, so the totals and price buttons on the Money page still need a restricted key, now behind a small link. Doing that without a key means Stripe Connect or a Stripe App, with our own server holding the secret.
- **Questions instead of "needs you"** (`Ask.swift`): the Parked pile is gone and stuck issues sit in To do. Each one has a question with two or three answers to press, or a box for your own. The answer goes on the issue as a comment ("Answer from the owner"), the issue goes to the front of the line, and the page moves on to the next question. The model writes the question when it gets stuck (`OPTION:` lines), and `writeQuestions` does the older ones, thirty at a time, when a sweep starts.
- **A part merged by hand goes on** (`Board.landed`, `nextPart`): 2.9 only went on to the next part when Trippy had merged the pull request itself, so 111 of 260 open issues were parked for good. A pull request closed with "Merged as part of #N." counts as merged when #N is. The old ones are looked at again, twenty each time the list loads.

## 2.9.0 (released on GitHub 2026-12-23, Mac)
- **Progress page**: one time for everything, and a time and a day for each part (`Tally.flow`, `Left.time`, `Board.outlook`). A part that is growing shows how long it takes if nothing new comes in. The App Store time, 1 to 7 days, is a guess at Apple's review time.
- **Start and Stop**: one button for the whole loop on Issues, Pull requests, Tests, App Store and the menu bar (`Keeper.startLoop`, `RunButton`). It replaces Sweep and Merge all; its options are in Settings, Fixing. Merging still follows the auto-merge setting. On the iPhone it puts the label `trippy-start` or `trippy-stop` on one of your own issues and the Mac takes it off (`Board.askLoop`, `takeSwitch`).
- **iPhone**: App Store and Money pages (`Phone/StorePages.swift`, `MoneyPage.swift` now in Core). Apple sales are only read on the Mac.
- **Settings**: Automatic, Light or Dark, on the Mac and the iPhone (`Appearance.swift`). Not looked at on a real iPhone yet.

## 2.7.0
- **Money page** (Mac): downloads and App Store proceeds per app from the daily sales reports (`asc`, cached), Stripe income, monthly total and prices with a restricted key kept in the Keychain. Every price change asks first. `Core/Money.swift`, `Mac/MoneyPage.swift`.
- **Progress page**, one screen: a row per pile with its change since the start of the window, a forecast as a range, and one chart of everything to do against what got finished.
- Next, asked for: build the app and make its screenshots and listing text from inside Trippy. After that, Money: what Apple and Stripe have actually paid out against what they owe.
- Faster backlog, from research (not built): wait to bundle more fixes per pull request on Mac projects; no fixing run for a hold only a person can clear; drop just the broken fix from a failed bundle; strip log timestamps.

## Earlier (2026-12-22 21:30)
1. **Processor use** shipped in 2.6.1: the App Store page no longer redraws itself without end, a sweep nobody clicked runs at low priority, and fixes slow down when the Mac is busy, hot or short of memory (`Load.swift`, Settings, Limits). The endless redraw was never reproduced, so watch that page.
2. **iPhone app, 6850742030.** 2.2.3 was turned down (2.1, Information Needed). Apple wants a recording from a real iPhone; we send one from the simulator and say so. The six written answers are in `app/store/review-notes.txt`. Never say a recording is attached when it is not, or that a simulator film is from a phone.
3. `docs/ROADMAP.md` says what comes next (2.6 in it is red pull requests; the version number 2.6 went to the iPhone layout instead).

## 2.6.0
- The iPhone has the Mac's sidebar (Issues, Pull requests, Tests, Progress, Projects, Settings).
- Fix on the iPhone puts the label `trippy-fix` on the issue (`Board.askMac`). Trippy on the Mac takes it off and fixes it with its own Claude or Codex sign-in (`Board.takeAsked`, at launch and every minute). Settings, Who fixes, switches back to GitHub Actions. Not tried with a real issue from a real phone yet.
- The iPhone app did not compile from 2.4.0 to 2.5.0 (`StoreBoard.gather` called a Mac-only function). Build it for the simulator before a release: nothing on a push caught it in time.

- **Progress page** (`Tally.swift`, `ProgressPage.swift`): open issues and pull requests over the last 24 hours or 8 days, what was finished, and how long the rest takes at the pace of the last 24 hours (`Tally.days`, `Board.outlook`). History is in `progress.json`; hours the app was closed are asked from GitHub. Failing projects and apps have no history before this version.
- Every pull request Trippy merges by itself goes through `GitHub.refuse` when it is read (`GitHub.review`). Before, one written by `fix.yml` skipped that check.

## 2.4.0
- **Tests page** (`Green.swift`): lists every repo. **Fix all tests** goes on until nothing is failing (`Board.goGreen`, `round`, `verdict`), also after a restart. It takes red main branches and red pull requests, whoever wrote them, as long as the branch is in the project itself and has no `claude-pr-steward` label.
- A red main branch stays under Failing while a newer run waits for a machine (`Build.again`). Before, a queued run hid it.
- Fixes to `.github/workflows` are still for a person (`Fixer.refuse`).
- `tripwire-cli tests` prints the same page.

## 2.1.0
- **Cyllene is in Trippy.** `TripwireStore` is its code in Trippy's look; `AppStore`, `AppleSession` and `StoreBoard` in the core are new. Mac only so far.
- Reads go through the person's own Apple sign-in, or `asc`. Never pass `ASC_BYPASS_KEYCHAIN`: the key is in the keychain.
- A sweep of everything files red tests and rejections first (`Board.gather`). A rejection gets one issue; it is filed again only when Apple says no again.
- Parked issues that wait on the store come back by themselves when an app's state changes (`Board.news`).
- `asc web` cannot sign in without texting Joshua a code. Never run `asc-login`.
- Cyllene stays on the App Store until Joshua says yes to removing it.

## 2.0.0
- **Tests page** (`Builds.swift`): Fix files `[tripwire] CI failing: <workflow> #<run>` and starts a sweep of only that issue (`Plan.only`). The worker looks for the same words first, so nothing is filed twice.
- **Working on now** in the sidebar (`Board.hands`, `BusyPie`).
- **`Shelf`**: one shallow bare repo per project in `~/Library/Caches/Tripwire/repos`. Each fix has its own `.git` that borrows the shared objects. If the shared copy is bad it falls back to a plain clone.
- The landing page is the app window, one section, four questions and the footer. Keep it that short.

## 2.1.2 (running on the iMac since 14:26)
- At most 20 fixes wait for GitHub's machines over every project (`Board.mostInLine`), and 3 in one project (`Board.mostWaiting`). Red tests, App Store rejections and issues picked by hand still go ahead.
- **Your rules** in Settings (`houseRules`, `Brief.house`) go into every fix and to the last reader, who also holds a new look for a whole page. Joshua's are filled in. Reason: a fix nearly turned the portfolio beige (nulljosh.github.io#78, held as a draft).
- Apps find their project by name (`Board.named`).

## Next
1. Bring the pull requests down: compile the held Swift ones here (GitHub's checks never build them), join them per project, merge, deploy, close.
2. iPhone and iPad, "Trippy Issues", app 6850742030, version entry is 2.1.1 and lacks only its build. On main and in line since 14:00: App run 51168598659 (artifact `shots`: pictures, `film-light.mp4`, `film-dark.mp4`) and TestFlight run 51168599367 (artifact `ipa`). Look at every picture, turn one 12.5 second round of the film into `web/phone-light.gif` and `phone-dark.gif`, put it in the README and on the landing page, then `asc builds upload`, `asc validate`, `asc review submit`. Joshua asked for all of this.
3. Rejected: Airwell 1.6 (airwell run 51160288225, artifact `store`, then `scripts/appstore.sh` on branch `release-1.6`; no need to ask), Stormy (Apple wants a recording from a real phone and review notes), Scrounger (4.2.2, needs more that a browser cannot do).
4. The app in 11 languages.
5. Combined pull requests `trippy-batch-apps` in 14 projects: merge when green, deploy the site, close what they fix. Joshua Tree #1484 needs its Files film taken again, and `jtboot` fails on `--image-base`.
6. Look at every visual change before it is merged. `/ui` on the Mac app until a pass finds nothing.
7. When every issue is done: tell Joshua, refresh the landing page, retire Cyllene (ask first), quit Trippy, run `/save`.

## How the loop goes
- Trippy sweeps every project with auto-merge on: Claude reads the change in its checkout, the tests have to pass in two separate runs on the newest main branch, then it merges that exact commit (`docs/ARCHITECTURE.md`, Merging by itself). A no shows as "Held for you". It corrects a red one, or one with a mistake in it, three times. What only Joshua can settle stays held.
- GitHub's Macs are the bottleneck (about 70 jobs in line at noon). Several small fixes to one project go in one pull request, branch `trippy-batch-apps`; the originals become drafts that point to it. Close them when it merges, mark them ready again if it is dropped.
- Merging is not deploying. Most sites still need their deploy command after a merge.
- "Unable to find a device matching" on a GitHub Mac is a cold start: run it again.

## Small things
- Duke's, Stormy's and Cyllene's checks never build their apps, so the reader holds every Swift change there. Build those before merging.
- The worker's issue titles start with `[tripwire]`. The app matches on that, so change both together.
- Never look up a new hostname on the iMac before it exists: it remembers "not found" for half an hour.
