# Trippy: where the issue loop stands

**2026-12-22, mid-morning.** 1.5.2 is out. 1.5.3 is written, not released: one order for the work in hand, buttons that fit the smallest window (900 wide), a freeze recorder in `app.yml`. Before releasing it or submitting the iPhone app, find out why `--shots` hung on `macos-26-intel` (run 51100473335; branch `mac-freeze`, run 51112105769 uploads `stuck.txt`). Here it takes 29 seconds.
Joshua Tree: ten fixes are drafts because joshuatree#1478 carries them (30.32.0, worktree `~/.local/src/jt-batch`). When it merges, close them. When it is dropped, mark them ready again. #1469, #1470 and #1477 stay separate (real Pi hardware), #1466 needs its Files film made again.

Updated 2026-12-22 08:40. Goal: no open issues in any repo, fixed from inside the app, real fixes only. 548 at the start, about 415 now (new ones were filed from Joshua's notes on Dec 20).

## 1.5.1 is out
Mac release, site and /privacy are live, and it runs on the iMac with background mode on, three fixes at a time. What is in it: autopilot (nothing is "Needs you", stuck ones are Parked and tried again after 7, 14, 28, then 56 days), Sonnet picks the model, automatic plan limits (85% of 5 hours, 95% of the week), menu bar, GitHub login (OAuth app 4138352, no secret), Dock badge, glass look.

1.5.1 adds `Board.mend`: a red check or a no from the reader is corrected on the same branch, three times at most, and checks GitHub dropped are started again. `app/film.sh` makes the README GIFs.

Fixed in 1.5.0: two sweeps could start in the same moment and delete each other's work folders ("the file doesn't exist"), and a finished fix whose push failed was never sent again (`Record.unsent`).

## Next
1. Pull request #5 (`v1.5`) is not merged. It waits for the App workflow, which waits for a GitHub Mac. Push with `[skip ci]` until it has run, or it goes to the back of the line.
2. Download its `shots`, show Joshua the iPhone and iPad, fix what is off, merge.
3. App Store: "Trippy Issues", app 6850742030, version 1.5.0. Text, rating, price, privacy answers and review notes are in. Left: screenshots and a build (`testflight.yml` on main, artifact `ipa`, `asc builds upload`), then `asc validate` and submit. The Mac app cannot go there: the sandbox does not allow running `claude` and `git`.
4. `/ui` on the Mac app until a pass finds nothing.
5. When every issue is done: tell Joshua, quit Trippy, run `/save`.

## Running
- Trippy on the Dock sweeps every project with auto-merge on: tests pass on two looks a minute apart, Claude reads the diff, then it merges that exact commit. A no shows as "Held for you".
- Merging is not deploying. Most sites still need their deploy command after a merge.
- This terminal (jmux) has no Accessibility or Screen Recording permission, so clicks are tested with `--check` from inside the app.

## Later
1. **Landing: done 2026-12-19.** The first screen is Trippy's window edge to edge, like jmux, with the headline and Download in its main pane (`web/demo.js`, `web/demo.css`). Left to polish: the sections below it still use the old dark code wall.
2. **Colours and brand kit.** `web/landing.css` sets its own colours near the bottom (`--t1` to `--t6`, the band, the footer) outside `tokens.css`. Move them in, derive tints, lines, hovers and washes from a few base colours with `color-mix`, and give each a job: green open, amber working, blue links, purple merged, red failed. Same values in the Mac app's `Look.swift`. Check contrast in light and dark, then refresh `web/brand.html` (its swatch script only reads six digit hex values) and `brand/BRAND.md`.
3. **Tests page in the app (1.6).** Designed, no code yet:
   - `GitHub.builds(login)`: one GraphQL query for each repo's main branch and its open pull requests, with the state of their checks and the failing run.
   - Sidebar row "Tests" with the number failing. Sections Failing, Running, Passing, No tests. Buttons Fix, Run again (`POST /actions/runs/<id>/rerun-failed-jobs`) and Fix all.
   - A red build becomes an `Issue` with two new optional fields, `run` and `branch`, so `Fixer`, the live page and the diffs are reused. Main branch red: open a pull request without "Fixes #". Pull request red: clone its head branch and push one commit on top, never by force.
   - Never for a stranger's pull request or a fork. Never auto-merge a pull request Trippy did not open. Workflow edits stay refused.
4. Choose a model: open models from Hugging Face through Ollama, Samantha first, then Qwen, then Sonnet when one stalls. Never load a model on the 8 GB iMac.
5. Vague ideas (22 of them) could move to `docs/IDEAS.md` in their repos and close as not planned. Offered, not answered, not done.

## Small things
- Duke's CI never compiles its Swift app, so read and compile its pull requests (69 to 73) before trusting a green check.
- The worker's issue titles still start with `[tripwire]`. The app matches on that, so change both together.
- Branches to delete: `arm-test`, `samantha-on-github`. Prune the finished sections of `roadmap.md`.
- Never look up a new hostname on the iMac before it exists: it remembers "not found" for half an hour.
