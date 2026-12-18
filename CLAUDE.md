# tripwire

Issue tracker and fixer for every repo on a GitHub account (Mac and iPhone apps), plus an API drift watcher and CI red-flagger. Live at tripwire.jaybulb.com. Came out of a YC RFS pick via sparkjar.

- `worker.js` is the Worker (hourly cron), `web/` the landing page, `tui/` the SwiftPM terminal client (thin fetch against the live API)
- The README is the house writing reference. Do not loosen it
- Deploy with `npx wrangler deploy` from this folder. The CI fixer is `.github/workflows/fix.yml` in this repo (aider writes the fix: Kimi on secret `MOONSHOT_API_KEY` when the account has balance, else free Gemma on `GEMINI_API_KEY`; Claude reviews the PRs by hand in Joshua's sessions); the report's `why` field says when a dispatch failed
- `app/` is the app. `Sources/TripwireCore` is shared: `Board` (state and the sweep loop), `Fixer` (clone, fix, pull request), `Engine` (Claude Code, Codex), `Ollama` (the default: its own file picking and edit blocks), `Local` (the Samantha models and the Ollama installer), `GitHub` (REST). `Sources/TripwireMac` is the Mac app, `Phone/` the iPhone app (xcodegen), `Sources/tripwire` the command line tool. Mac and tool share `~/Library/Application Support/Tripwire/state.json`, so never run a sweep in both at once
- Safety that must stay: `claude --restricted` with no Bash, the token only in git's credential helper, `Fixer.refuse` paths, strangers' issues never swept, no merge without a person
- Build `app/build.sh`, test `swift test`, look at every screen with `Tripwire --shots <folder>` (no window). iPhone screenshots come from the App workflow's `shots` artifact
