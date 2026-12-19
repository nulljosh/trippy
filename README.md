<img src="icon.svg" width="80" style="border-radius:18px">

![version](https://img.shields.io/badge/version-v1.4.0-1f883d) ![license](https://img.shields.io/badge/license-Apache%202.0-1f883d)

You have forty repos and five hundred open issues. Half are ten-minute fixes nobody gets to.

Trippy reads every open issue on your GitHub account, sorts the ones code can settle from the ones that need you, and works through the first pile. Each fix is a pull request. Nothing merges until you press Merge.

## The app

Open it and your issues are there, on the sign-in `gh` already has. Press **Sweep** on one project or on all of them.

1. It sorts first. An issue that needs an account, a screenshot or a decision goes under Needs you, with the reason. It costs you nothing more.
2. It clones the repo fresh, writes the fix, and shows you the diff or opens the pull request. Not right? Say what to change and it tries again.
   Every issue in hand shows its step and a clock. Pick a Claude model under Proofread by and it checks each of Samantha's fixes, and writes the fix itself when she is slow or stuck.
3. It watches the checks. Green gets a Merge button, and merging closes the issue.

**Free by default.** Samantha is a coding model that runs on your own Mac through Ollama, and Settings installs it. It needs 16 GB of memory. On a smaller Mac, set Runs on to GitHub and a free GitHub machine does the thinking (fork this repo first; public repos only), point Trippy at another machine running Ollama, or use Claude Code or Codex on the plan you already pay for. A bigger model fixes more.

**It stays in its lane.** With Claude Code and Ollama, the model has no shell, cannot leave the checkout and never sees your GitHub token. Codex runs in its own sandbox. A fix that touches CI workflows or keys is refused. Issues written by strangers are never swept.

The iPhone app shows the same list and merges the same pull requests. A phone has no git, so it sends fixes to [fix.yml](.github/workflows/fix.yml) in GitHub Actions.

```sh
cd app && ./build.sh && open dist/Trippy.app   # Mac, macOS 13 or later
swift run tripwire-cli sweep you/repo --hold     # the same thing in a terminal, diffs only
```

## The watcher

A Cloudflare Worker runs every hour, with no Mac involved.

- **Your CI.** One issue per red workflow on every repo, closed when it goes green. It also tries a fix with Kimi or Gemma. Mac-only builds and outages get a note instead of a guess.
- **Other people's APIs.** It diffs each vendor's OpenAPI spec and opens an issue that says `/v1/charges` is gone, you call it in these three files.

Setup, secrets and adding a watch: [DOCS.md](DOCS.md). Live at [trippy.jaybulb.com](https://trippy.jaybulb.com).

## Architecture

<img src="architecture.svg" width="600">
