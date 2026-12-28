<img src="brand/icon.svg" width="80" alt="Trippy">

# Trippy

![version](https://img.shields.io/badge/version-v2.13.0-1f883d) ![license](https://img.shields.io/badge/license-Apache%202.0-1f883d) [![tests](https://img.shields.io/github/actions/workflow/status/nulljosh/trippy/test.yml?branch=main&label=tests)](https://github.com/nulljosh/trippy/actions/workflows/test.yml)

Fixes your open GitHub issues, failing tests and App Store rejections. A Mac app that runs on the Claude plan you already have.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="web/trippy-dark.gif">
  <img src="web/trippy-light.gif" width="800" alt="Trippy fixing an issue, then its pull requests, failing tests, the Progress page, the Money page, the Launch page, an App Store rejection being fixed, better search words, and the menu bar panel">
</picture>

## What it does

- **Issues:** takes the open ones, easy first, and opens a pull request for each. Big ones go a part at a time. What code cannot do is set aside with the reason.
- **Red tests:** one page lists every project that is failing. One button keeps fixing until none are.
- **App Store:** every app as its icon, sorted by where it stands with Apple. Open one to change its words, drop in new screenshots, and drag them into order.
- **App Review:** shows Apple's own words when an app is rejected, fixes it, drafts your answer, and keeps what you said beside it.
- **Money:** downloads, App Store sales, Stripe and RevenueCat on one page, and what would bring in more, with each app listed by how it makes money. Stripe and RevenueCat connect in your browser, with no key to copy.
- **Progress:** how much is left and one estimate of when it will all be done, from the pace of your own last eight days.
- **Launch:** what to do next to get each app seen and paid for, with the words for Product Hunt and Reddit one press from the clipboard.

Claude does the fixing unless you pick Codex or a free local model in Settings.

You read the diff and press Merge, or turn on auto-merge for fixes whose tests pass.

## Get it

[Download Trippy for Mac](https://github.com/nulljosh/trippy/releases/latest/download/Trippy.dmg) (macOS 13 or later). It uses the Claude Code or Codex plan you already have. Without one, Settings has Samantha, a free model that needs a Mac with 16 GB of memory or runs on GitHub.

## What it will not do

The model sees a copy of one repo and never your GitHub token. It does not touch CI files or keys, does not work on a stranger's issue without your yes, and sends nothing to Apple without your click.

## Web version

The same thing in a browser: make an account, connect GitHub, and pay for what gets fixed. It is in `service/`, and it is not open yet. See [the design](service/DESIGN.md) and [what is left](docs/WEB.md).

[How it works](docs/ARCHITECTURE.md) · [Privacy](docs/PRIVACY.md) · [Contributing](.github/CONTRIBUTING.md)
