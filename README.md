<img src="brand/icon.svg" width="80" alt="Trippy">

![version](https://img.shields.io/badge/version-v1.5.0-1f883d) ![license](https://img.shields.io/badge/license-Apache%202.0-1f883d)

Trippy fixes your open GitHub issues. It tries every one, easy ones first, writes each fix, and opens a pull request.

<img src="web/live-dark.jpg" width="800" alt="Trippy working through four issues at once, with the code as it is written">

## How it goes

1. Open it and sign in with GitHub. If `gh` is signed in already, there is nothing to do.
2. Press **Sweep**. Watch the steps and the code, or don't.
3. Merge the green ones, or let Trippy merge a fix by itself once its tests pass.

Turn on **Keep running in the background** in Settings and it stays in the menu bar, opens at login and takes up new issues by itself.

It makes the small decisions itself and takes big issues a part at a time. What code cannot do (an account, a store, a device) is parked with the reason and tried again a week later. An issue that is already done is shown with the proof, and closed if you let Trippy merge by itself.

## Who writes the fixes

Claude, through Claude Code on the plan you already pay for. Sonnet reads each issue and sends it to Haiku, Sonnet or Opus 5.6, and Opus takes over when a smaller one is stuck. Trippy watches your 5-hour and weekly limits, slows down near them and rests until they reset.

Settings can fix the model or move the limits, and has Codex and Samantha, a free coding model that runs on your own Mac (16 GB of memory) or on a free GitHub machine (fork this repo; public repos only). A bigger model fixes more, and a Claude model can proofread Samantha or take over when she is stuck.

The model has no shell and never sees your GitHub token. Fixes that touch CI or keys are refused, and issues from strangers are never swept.

## Also in here

- **An iPhone and iPad app**, with the same list and the same pull requests.
- **A watcher** that runs every hour and files an issue when your CI goes red or an API you call changes. [Set it up](docs/WATCHER.md).

```sh
cd app && ./build.sh && open dist/Trippy.app     # build it yourself
swift run tripwire-cli sweep you/repo --hold       # the same thing in a terminal
```

[How it works](docs/ARCHITECTURE.md) · [Privacy](docs/PRIVACY.md) · [Contributing](.github/CONTRIBUTING.md)
