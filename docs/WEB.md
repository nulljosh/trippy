# Trippy on the web

One product. The Mac app is free and runs on your Mac with your own Claude Code or Codex plan. The web
version runs on our machines, under one account, and you pay for what gets fixed.

## How it charges (proposed, not decided)

- Metered by the size of each fix you merge. Nothing for a fix you close or take back within 14 days.
- Our models, or your own Anthropic or OpenAI API key at a lower rate. API keys only: a customer's Claude
  or ChatGPT subscription never runs on our machines.
- A monthly limit, one bill a month, the first few fixes without a card.
- Before the first real charge: measure the cost of a merged fix, check the model makers' terms, and have
  a server with a real sandbox, a GitHub App, Stripe and model keys.

## Order of work

- [x] Accounts: sign up, log in, forgot password, themed mail through authmail (needs `AUTHMAIL_SECRET` on the server)
- [x] Price by size (reserved at $20 until the fix is written)
- [ ] Bring your own key, and the first 3 fixes free
- [ ] Pull requests page, as in the Mac app
- [ ] Tests page: red builds, fix them all
- [ ] Progress page: what is left and when it will be done
- [ ] App Store and app income pages (they need the customer's own keys: decide first)
- [ ] The web app's front page is this site's front page
- [ ] QA until nothing is found: 320, 390, 768 and 1280 wide, light and dark

## Price (decided 2026-12-23, sizes are in the code, their-key rates are not, not published)

Charged per merged fix, by changed lines outside tests. Issues, red tests, pull requests and App Review fixes alike.

| Size | Our model | Their API key |
|---|---|---|
| Small, up to 30 lines | $3 | $1.50 |
| Medium, up to 200 lines | $8 | $4 |
| Large | $20 | $10 |

First 3 fixes free, nothing for a fix closed or taken back within 14 days, monthly limit set by the customer. API keys only, never a Claude or ChatGPT subscription on our servers.

What others do: [Claude Code Review is reported at $15 to $25 a review](https://blog.codacy.com/ai-code-review-cost-per-pull-request-what-engineering-teams-actually-pay-in-2026) (secondhand), and [Sourcegraph charges only for merged changes](https://sourcegraph.com/blog/agentic-batch-changes-pricing) without a public rate. No common price per fixed issue was found. Before the first real charge: measure what a merged fix costs us, failed tries included.

## Sign-in

GitHub and email work. Next: Google and Apple, built against pretend providers first. Real ones need a Google OAuth client and an Apple Services ID with its key.
