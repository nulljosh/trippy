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
- [ ] Price by size, and bring your own key
- [ ] Pull requests page, as in the Mac app
- [ ] Tests page: red builds, fix them all
- [ ] Progress page: what is left and when it will be done
- [ ] App Store and app income pages (they need the customer's own keys: decide first)
- [ ] The web app's front page is this site's front page
- [ ] QA until nothing is found: 320, 390, 768 and 1280 wide, light and dark
