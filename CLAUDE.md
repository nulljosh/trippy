# Trippy

Fixes the open issues, red tests and App Store rejections of one account (Mac and iPhone apps), plus an hourly CI and API watcher. Live at trippy.jaybulb.com. The code still says `tripwire` inside; do not rename bundle IDs, the worker or the `[tripwire]` issue titles one at a time.

- Map of the code: `docs/ARCHITECTURE.md`. Watcher setup and secrets: `docs/WATCHER.md`. Where the issue loop stands: `docs/LOOP-HANDOFF.md`
- App: `cd app`, then `swift test`, `./build.sh`, and `dist/Trippy.app/Contents/MacOS/Trippy --shots <folder>` to see every screen with no window. `--idle` instead opens each page unseen and fails if one keeps the processor busy (use a copy with its own bundle id). Moving pictures for the README: `app/film.sh`. iPhone pictures come from the App workflow's `shots` artifact
- App Store: `app/Sources/TripwireStore` (came from Cyllene) and `TripwireCore/AppStore.swift`, `AppleSession.swift`, `StoreBoard.swift`. `tripwire-cli store [app]` reads the real account and changes nothing
- Launch and Money: `TripwireCore/Launch.swift`, `LaunchPage.swift`, `Money.swift`. `tripwire-cli launch` prints the Launch page from the real account and changes nothing. Nothing there may post: buttons open the other site's own page
- Release: bump `MARKETING_VERSION` in `app/project.yml` and the README badge, run `app/release.sh` (it signs with the Developer ID in `~/.appstoreconnect/devid`, or the one in the keychain), then put `Trippy.dmg` on a GitHub release
- Pictures: `release.sh` first runs `app/pictures.sh`, which redraws the site's screenshots and the README GIF and commits them. A new page also gets a `film` step in `Shots.tour` and a section in `web/index.html`.
- Site and watcher: `npm test`, then `npx wrangler deploy`
- Web version (not open): `service/`, design in `service/DESIGN.md`, checklist in `docs/WEB.md`. `cd service && npm ci && npm test` (box tests need Docker and run in CI); `npm run demo` for pretend GitHub, Stripe and mail. Email accounts are in `src/accounts.js`; mail goes through authmail. One product: its sales copy lives on the front page (`web/index.html`), not a page of its own
- The Mac app and the command line tool share `~/Library/Application Support/Tripwire`. Never sweep in both at once

The time left is one number (`Tally.eta`), never a range. Try a new formula on the real hourly history from GitHub before changing it. An answered rejection is Apple's turn (`Board.owed`), so it has no badge.

- Model: Claude unless the person picks another. Nothing switches it by itself; the local model is for offline work and tiny patches. Stripe (its own CLI), RevenueCat and Product Hunt sign in through the browser, with no key to paste.

Safety that must stay: `claude --restricted` with no Bash, the token only in git's credential helper, `Fixer.refuse` paths, strangers' issues never swept, no answer to Apple and no change to App Store Connect without a click, and nothing merges without a person unless auto-merge is on and real tests passed twice.

## The loop
The `/trippy` loop is handed off in `docs/LOOP-HANDOFF.md`: current state, next steps in order, and the restart prompt. Read it before restarting the loop.
