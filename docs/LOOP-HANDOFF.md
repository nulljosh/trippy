# Trippy: where the issue loop stands

Updated 2026-12-22 14:00. Goal: no open issues in any repo and nothing turned down on the App Store, fixed from inside the app, real fixes only. 548 at the start, 387 at 13:20.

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

## Next
1. iPhone and iPad: "Trippy Issues", app 6850742030. Pictures and film come from the App workflow, the build from `testflight.yml` on main (artifact `ipa`), then `asc builds upload`, `asc validate`, `asc review submit`.
2. The app in 11 languages.
3. GitHub gives this account very few Macs and about 100 jobs wait for them. Several fixes to one project should go in one pull request.
4. `/ui` on the Mac app until a pass finds nothing.
5. When every issue is done: tell Joshua, refresh the landing page, retire Cyllene (ask first), quit Trippy, run `/save`.

## How the loop goes
- Trippy sweeps every project with auto-merge on: tests pass on two looks a minute apart, Claude reads the diff, then it merges that exact commit. A no shows as "Held for you". It corrects a red or held one three times.
- GitHub's Macs are the bottleneck (about 70 jobs in line at noon). Several small fixes to one project go in one pull request, branch `trippy-batch-apps`; the originals become drafts that point to it. Close them when it merges, mark them ready again if it is dropped.
- Merging is not deploying. Most sites still need their deploy command after a merge.
- "Unable to find a device matching" on a GitHub Mac is a cold start: run it again.

## Small things
- Duke's, Stormy's and Cyllene's checks never build their apps, so the reader holds every Swift change there. Build those before merging.
- The worker's issue titles start with `[tripwire]`. The app matches on that, so change both together.
- Never look up a new hostname on the iMac before it exists: it remembers "not found" for half an hour.
