# Trippy

Fixes the open issues on a GitHub account (Mac and iPhone apps), plus an hourly CI and API watcher. Live at trippy.jaybulb.com. The code still says `tripwire` inside; do not rename bundle IDs, the worker or the `[tripwire]` issue titles one at a time.

- Map of the code: `docs/ARCHITECTURE.md`. Watcher setup and secrets: `docs/WATCHER.md`. Where the issue loop stands: `docs/LOOP-HANDOFF.md`
- App: `cd app`, then `swift test`, `./build.sh`, and `dist/Trippy.app/Contents/MacOS/Trippy --shots <folder>` to see every screen with no window. iPhone pictures come from the App workflow's `shots` artifact
- Release: bump `MARKETING_VERSION` in `app/project.yml` and the README badge, run `app/release.sh`, then put `Trippy.dmg` on a GitHub release
- Site and watcher: `npm test`, then `npx wrangler deploy`
- The Mac app and the command line tool share `~/Library/Application Support/Tripwire`. Never sweep in both at once

Safety that must stay: `claude --restricted` with no Bash, the token only in git's credential helper, `Fixer.refuse` paths, strangers' issues never swept, and nothing merges without a person unless auto-merge is on and real tests passed twice.
