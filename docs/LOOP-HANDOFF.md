# Trippy: where the issue loop stands

Updated 2026-12-19, after the wrap-up. Goal: no open issues in any repo, fixed from inside the app, real fixes only. 548 at the start, 372 at the last count.

## Running
- Trippy on the Dock sweeps every project (`open -a Trippy --args --sweep all`) with auto-merge on: tests pass on two looks a minute apart, Claude reads the diff, then it merges that exact commit. A no shows as "Held for you".
- It spends the same Claude plan as everything else.
- Merging is not deploying. Most sites still need their deploy command after a merge. Owed now: Epiphany (353, 354, and 352 once merged): `npm run build && npx wrangler deploy`.
- Most of the rest cannot be settled by code: about 260 need a person and 74 are labelled blocked.

## Next, in order
1. **Release 1.4.0.** The signed and notarized file is ready at `~/.claude/store-builds/trippy-1.4.0/Trippy.dmg` (built from 92eaed1), so no rebuild unless the Mac code changes. Check the iPhone and iPad pictures from the App workflow on pull request 3, merge it (puts Apache 2.0, the short README and the tidy on main), publish v1.4.0 with `Trippy.dmg`, `npx wrangler deploy`. The landing pictures and words for 1.4.0 are in the same branch.
2. **Clickable Trippy in the landing page** instead of the flat picture, like jmux's and Joshua Tree's (`web/demo.js`, `web/demo.css`): sample issues, a sweep that runs, keyboard works, the picture stays when scripts are off. Asked for twice.
3. **Tests page in the app (1.5).** Designed, no code yet:
   - `GitHub.builds(login)`: one GraphQL query for each repo's main branch and its open pull requests, with the state of their checks and the failing run.
   - Sidebar row "Tests" with the number failing. Sections Failing, Running, Passing, No tests. Buttons Fix, Run again (`POST /actions/runs/<id>/rerun-failed-jobs`) and Fix all.
   - A red build becomes an `Issue` with two new optional fields, `run` and `branch`, so `Fixer`, the live page and the diffs are reused. Main branch red: open a pull request without "Fixes #". Pull request red: clone its head branch and push one commit on top, never by force.
   - Never for a stranger's pull request or a fork. Never auto-merge a pull request Trippy did not open. Workflow edits stay refused.
4. Choose a model: open models from Hugging Face through Ollama, Samantha first, then Qwen, then Sonnet when one stalls. Never load a model on the 8 GB iMac.
5. Vague ideas (22 of them) could move to `docs/IDEAS.md` in their repos and close as not planned. Offered, not answered, not done.
6. TestFlight needs the app added in App Store Connect by Joshua first (`com.nulljosh.tripwire`).

## Small things
- Duke's CI never compiles its Swift app, so read and compile its pull requests (69 to 73) before trusting a green check.
- The worker's issue titles still start with `[tripwire]`. The app matches on that, so change both together.
- Branches to delete: `arm-test`, `samantha-on-github`. Prune the finished sections of `roadmap.md`.
- Never look up a new hostname on the iMac before it exists: it remembers "not found" for half an hour.
