# Trippy: where the issue loop stands

Updated 2026-12-22, in the middle of 1.5.0. Goal: no open issues in any repo, fixed from inside the app, real fixes only. 548 at the start, 419 now (new ones were filed from Joshua's notes on Dec 20).

## 1.5.0, built but not released yet
Everything below is in the working copy. Release it only after the tests and `Trippy --check` pass.
- **Autopilot.** "Needs you" is gone. Every issue is tried, easy ones first. Big ones are done a part at a time ("Part of #N"). Ones that were already done are closed after a second look, with the proof on the issue. What code cannot do is Parked and tried again after 7, 14, 28, then 56 days.
- **Model picking.** Sonnet sorts and gives each issue a level: Haiku, Sonnet or Opus 5.6. A smaller model that gets stuck hands over to Opus.
- **Plan limits.** Read from Claude Code's own `rate_limit_event`. Automatic stops are 85% of the 5-hour limit and 95% of the week; one fix at a time for the last ten points; rests until the reset.
- **Background mode.** Off by default. Menu bar item, opens at login, takes up new issues by itself. `Background.swift`.
- **GitHub login.** The OAuth app is registered (github.com/settings/applications/4138352, device flow on, tokens do not expire). The client id is in `SignIn.swift`. There is no secret.
- **Dock badge.** Open pull requests, or open issues.
- iPhone shows a pull request's code before Merge.
- Big pushes no longer fail with HTTP 400 (`http.postBuffer`).

## Then
1. Install it on the iMac, turn background mode on, close the window.
2. Release: `app/release.sh`, GitHub release v1.5.0, site pictures (`menu-light.png`, `menu-dark.png`, set MENUH in `web/index.html`), `npx wrangler deploy`.
3. `/ui` on the Mac app, a pass at a time, until a pass finds nothing. Then the iPhone pictures from the App workflow.
4. Look at the pull requests Trippy holds. Merges mostly wait for GitHub's Mac machines, not for Trippy.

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
4. iPhone and iPad: look at the pictures from App run 50457131906 and fix until A+.
5. Choose a model: open models from Hugging Face through Ollama, Samantha first, then Qwen, then Sonnet when one stalls. Never load a model on the 8 GB iMac.
6. Vague ideas (22 of them) could move to `docs/IDEAS.md` in their repos and close as not planned. Offered, not answered, not done.
7. TestFlight needs the app added in App Store Connect by Joshua first (`com.nulljosh.tripwire`).

## Small things
- Duke's CI never compiles its Swift app, so read and compile its pull requests (69 to 73) before trusting a green check.
- The worker's issue titles still start with `[tripwire]`. The app matches on that, so change both together.
- Branches to delete: `arm-test`, `samantha-on-github`. Prune the finished sections of `roadmap.md`.
- Never look up a new hostname on the iMac before it exists: it remembers "not found" for half an hour.
