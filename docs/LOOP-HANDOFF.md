# Trippy: where the issue loop stands

Updated 2026-12-19, after the wrap-up. Goal: no open issues in any repo, fixed from inside the app, real fixes only. 548 at the start, 372 at the last count.

## Running
- Trippy on the Dock sweeps every project (`open -a Trippy --args --sweep all`) with auto-merge on: tests pass on two looks a minute apart, Claude reads the diff, then it merges that exact commit. A no shows as "Held for you".
- It spends the same Claude plan as everything else.
- Merging is not deploying. Most sites still need their deploy command after a merge.
- Most of the rest cannot be settled by code: about 260 need a person and 74 are labelled blocked.

## Next, in order
1.4.0 is released, main is Apache 2.0, the local folder is now `~/Documents/Josh/Code/trippy`, Epiphany was deployed.

1. **Landing: the app window is the whole page, like jmux's landing.** Joshua on 2026-12-19: "look at jmux landing page, the window is the whole thing. the app is the whole demo". What is live now is wrong: marketing text on top, a wall of code behind, and a small clickable app inside. Do this:
   - Open the jmux landing and its source first and copy that structure.
   - Trippy's window fills the screen from the top. No headline block above it and no background art behind it.
   - The pitch, Download, features, watcher and FAQ live inside the window, as things you open in the sidebar and list.
   - `web/demo.js` and `web/demo.css` already have the working list, sweep, diff and merge. Grow those. It should start sweeping by itself.
   - Show him a picture before calling it done.
2. **Colours and brand kit.** `web/landing.css` sets its own colours near the bottom (`--t1` to `--t6`, the band, the footer) outside `tokens.css`. Move them in, derive tints, lines, hovers and washes from a few base colours with `color-mix`, and give each a job: green open, amber working, blue links, purple merged, red failed. Same values in the Mac app's `Look.swift`. Check contrast in light and dark, then refresh `web/brand.html` (its swatch script only reads six digit hex values) and `brand/BRAND.md`.
3. **Tests page in the app (1.5).** Designed, no code yet:
   - `GitHub.builds(login)`: one GraphQL query for each repo's main branch and its open pull requests, with the state of their checks and the failing run.
   - Sidebar row "Tests" with the number failing. Sections Failing, Running, Passing, No tests. Buttons Fix, Run again (`POST /actions/runs/<id>/rerun-failed-jobs`) and Fix all.
   - A red build becomes an `Issue` with two new optional fields, `run` and `branch`, so `Fixer`, the live page and the diffs are reused. Main branch red: open a pull request without "Fixes #". Pull request red: clone its head branch and push one commit on top, never by force.
   - Never for a stranger's pull request or a fork. Never auto-merge a pull request Trippy did not open. Workflow edits stay refused.
4. iPhone and iPad: look at the pictures from App run 50457131906 and fix until A+.
5. Choose a model: open models from Hugging Face through Ollama, Samantha first, then Qwen, then Sonnet when one stalls. Never load a model on the 8 GB iMac.
6. Vague ideas (22 of them) could move to `docs/IDEAS.md` in their repos and close as not planned. Offered, not answered, not done.
7. TestFlight needs the app added in App Store Connect by Joshua first (`com.nulljosh.tripwire`).

## Small things
- Duke's CI never compiles its Swift app, so read and compile its pull requests (69 to 73) before trusting a green check.
- The worker's issue titles still start with `[tripwire]`. The app matches on that, so change both together.
- Branches to delete: `arm-test`, `samantha-on-github`. Prune the finished sections of `roadmap.md`.
- Never look up a new hostname on the iMac before it exists: it remembers "not found" for half an hour.
