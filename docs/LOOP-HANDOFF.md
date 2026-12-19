# Trippy: where the issue loop stands

Updated 2026-12-18, 23:40. Goal: no open issues in any repo, fixed from inside the app, real fixes only.

## Running
- Trippy on the Dock sweeps every project: `open -a Trippy --args --sweep all`. It carries on by itself after a restart.
- Samantha (a small model on a free GitHub machine) sits out for a day after three misses, so Sonnet writes the fixes: 17 to 60 seconds each instead of 7 minutes.
- Pull requests from the app are read, merged and deployed by hand. First one merged: epiphany 351. Waiting for a read and a compile on a Mac: duke 69, 70, 71 and 72, all in `GamesView.swift`, so expect conflicts. Merge one at a time.

## Branch `auto-refresh`, pull request 3
1. Saved issue list (`issues.json`), changes only every minute, the whole list hourly or on Refresh. Written, not committed, in test and build.
2. A clickable Trippy in the page instead of the hero picture (`web/demo.js`, `web/demo.css`). Sample issues, a sweep that runs, works without a mouse, keeps the picture when scripts are off. jmux and Joshua Tree are the models for the feel.
3. Choose a model: open models from Hugging Face through Ollama (`hf.co/<owner>/<repo>`), Samantha first, then Qwen, then Sonnet when one stalls. Never load a model on the 8 GB iMac.
4. Test the iPhone app: the `app` check takes simulator pictures on every push. TestFlight needs the app added in App Store Connect by Joshua first (`com.nulljosh.tripwire`).
5. Merge, `app/release.sh`, publish v1.4.0 with `Trippy.dmg`, `npx wrangler deploy`.

## Small things
- trippy.jaybulb.com is live and tripwire.jaybulb.com forwards to it. `/api` still answers on the old name.
- Issue titles the worker files still start with `[tripwire]`. The app matches on that, so change both together.
- A fix's summary sometimes starts with the model talking to itself (duke 69). Tighten the prompt in `Brief`.
- Atlin 59 was a download limit on the runner; the job was run again. Close it when it is green.
- Plank: five finished lines still to delete from its roadmap.
- Branch `arm-test` was a speed test. Delete it.
