# Trippy: where the issue loop stands

Updated 2026-12-22 13:20. Goal: no open issues in any repo, fixed from inside the app, real fixes only. 548 at the start, 407 this morning, about 390 now.

## 2.0.0
- **Tests page** (`Builds.swift`): Fix files `[tripwire] CI failing: <workflow> #<run>` and starts a sweep of only that issue (`Plan.only`). The worker looks for the same words first, so nothing is filed twice.
- **Working on now** in the sidebar (`Board.hands`, `BusyPie`).
- **`Shelf`**: one shallow bare repo per project in `~/Library/Caches/Tripwire/repos`. Each fix has its own `.git` that borrows the shared objects. If the shared copy is bad it falls back to a plain clone.
- The landing page is the app window, one section, four questions and the footer. Keep it that short.

## Next
1. App Store, iPhone and iPad: "Trippy Issues", app 6850742030, version entry 1.5.3. Pictures and text are in. Left: the build. `testflight.yml` run 51153682691 on main, artifact `ipa`, then `asc builds upload`, `asc validate`, submit. The Mac app cannot go there: the sandbox does not allow it.
2. `/ui` on the Mac app until a pass finds nothing.
3. When every issue is done: tell Joshua, quit Trippy, run `/save`.

## How the loop goes
- Trippy sweeps every project with auto-merge on: tests pass on two looks a minute apart, Claude reads the diff, then it merges that exact commit. A no shows as "Held for you". It corrects a red or held one three times.
- GitHub's Macs are the bottleneck (about 70 jobs in line at noon). Several small fixes to one project go in one pull request, branch `trippy-batch-apps`; the originals become drafts that point to it. Close them when it merges, mark them ready again if it is dropped.
- Merging is not deploying. Most sites still need their deploy command after a merge.
- "Unable to find a device matching" on a GitHub Mac is a cold start: run it again.

## Small things
- Duke's, Stormy's and Cyllene's checks never build their apps, so the reader holds every Swift change there. Build those before merging.
- The worker's issue titles start with `[tripwire]`. The app matches on that, so change both together.
- Never look up a new hostname on the iMac before it exists: it remembers "not found" for half an hour.
