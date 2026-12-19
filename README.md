<img src="brand/icon.svg" width="80" alt="Trippy">

![version](https://img.shields.io/badge/version-v1.4.0-1f883d) ![license](https://img.shields.io/badge/license-Apache%202.0-1f883d)

Trippy fixes your open GitHub issues. It sorts the ones code can settle from the ones that need you, writes each fix, and opens a pull request.

<img src="web/live-dark.jpg" width="800" alt="Trippy working through four issues at once, with the code as it is written">

**[Download for Mac](https://github.com/nulljosh/trippy/releases/latest/download/Trippy.dmg)** (macOS 13 or later) or see it at [trippy.jaybulb.com](https://trippy.jaybulb.com).

## How it goes

1. Open it. Your issues are there, on the sign-in `gh` already has.
2. Press **Sweep**. Watch the steps and the code, or don't.
3. Merge the green ones, or let Trippy merge a fix by itself once its tests pass.

Anything that needs an account, a screenshot or a decision waits under Needs you, with the reason.

## Who writes the fixes

Samantha, a free coding model, on your own Mac (16 GB of memory) or on a free GitHub machine (fork this repo; public repos only). Or Claude Code or Codex, on the plan you already pay for. A bigger model fixes more, and a Claude model can proofread Samantha or take over when she is stuck.

The model has no shell and never sees your GitHub token. Fixes that touch CI or keys are refused, and issues from strangers are never swept.

## Also in here

- **An iPhone and iPad app**, with the same list and the same pull requests.
- **A watcher** that runs every hour and files an issue when your CI goes red or an API you call changes. [Set it up](docs/WATCHER.md).

```sh
cd app && ./build.sh && open dist/Trippy.app     # build it yourself
swift run tripwire-cli sweep you/repo --hold       # the same thing in a terminal
```

[How it works](docs/ARCHITECTURE.md) · [Privacy](docs/PRIVACY.md) · [Contributing](.github/CONTRIBUTING.md)
