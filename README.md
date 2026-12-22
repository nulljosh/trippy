<img src="brand/icon.svg" width="80" alt="Trippy">

# Trippy

![version](https://img.shields.io/badge/version-v2.1.2-1f883d) ![license](https://img.shields.io/badge/license-Apache%202.0-1f883d) [![tests](https://img.shields.io/github/actions/workflow/status/nulljosh/trippy/test.yml?branch=main&label=tests)](https://github.com/nulljosh/trippy/actions/workflows/test.yml)

Your open GitHub issues, fixed. Trippy tries every one, writes the fix, and opens a pull request.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="web/sweep-dark.gif">
  <img src="web/sweep-light.gif" width="800" alt="Trippy fixing an issue: it reads the code, the change grows line by line, the pull request opens, its checks pass and it merges">
</picture>

## How it goes

1. Sign in with GitHub.
2. Press **Sweep**. Easy issues go first, and big ones are done a part at a time.
3. Merge the green ones, or let Trippy merge a fix once its tests pass.

If a check comes back red, Trippy reads the log and corrects the same pull request, three times at most. If GitHub dropped the check, it starts it again.

The **Tests** page shows every project whose main branch is red. Press **Fix** and it goes the same way.

## The App Store too

The **App Store** page lists every app on your App Store Connect account, with the rejected ones on top and Apple's own words beside them. **Fix** turns a rejection into an issue and starts on it. **Answer Apple** drafts the reply, and you send it.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="web/store-dark.gif">
  <img src="web/store-light.gif" width="800" alt="Trippy's Tests page with two red projects, then the App Store page: an app Apple turned down, the fix being written, and its search words getting better">
</picture>

**Search Words** checks the words people type to find an app and suggests better ones. Nothing is saved to App Store Connect until you say so.

Sign in with your Apple account on Apple's own page. The free `asc` tool works too, and the pages for builds, TestFlight, reviews and sales need it.

What code cannot do (an account, a store, a device) is parked with the reason and tried again later. An issue that turns out to be done already is shown with the proof.

## Leave it running

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="web/menu-dark.gif">
  <img src="web/menu-light.gif" width="340" alt="Trippy's menu bar panel during a sweep: progress, the issues in hand with their clocks, and how much of the Claude plan is used">
</picture>

Turn on **Keep running in the background** in Settings. Trippy sits in the menu bar, opens at login and takes up new issues by itself.

It watches your 5-hour and weekly Claude limits, slows down near them, and rests until they reset.

## Who writes the fixes

Claude, on the Claude Code plan you already have. Sonnet reads each issue and sends it to Haiku, Sonnet or Opus 5.6. If a smaller model gets stuck, Opus takes over.

Or pick your own in Settings: one Claude model, Codex, or Samantha, a free model that runs on your Mac (16 GB of memory) or on a free GitHub machine (public repos only).

## What it will not do

- The model has no shell and never sees your GitHub token.
- Fixes that touch CI or keys are refused.
- Issues from strangers are never swept.
- Nothing merges by itself unless you turn that on.

## Also in here

- **An iPhone and iPad app**: the same list, with the code to read before you merge.
- **A watcher** that files an issue when your CI goes red or an API you use changes. [Set it up](docs/WATCHER.md).

## Build it

```sh
cd app && ./build.sh && open dist/Trippy.app
swift run tripwire-cli sweep you/repo --hold    # the same thing in a terminal
```

[How it works](docs/ARCHITECTURE.md) · [Privacy](docs/PRIVACY.md) · [Contributing](.github/CONTRIBUTING.md) · Apache 2.0
