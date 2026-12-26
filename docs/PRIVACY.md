# Privacy

*Last updated December 2026*

Trippy has no accounts of its own and no server that sees your code.

- **Your GitHub sign-in** stays in the Keychain on your device and goes only to GitHub.
- **Your Apple sign-in**, if you use the App Store page, happens on Apple's own page. Trippy never sees the password. The session stays in the Keychain on your device and goes only to Apple, and Sign Out deletes it.
- **Your issues** are kept in a file on your device, so the list is there when you open the app. Signing out deletes it.
- **Your code** goes to the model you pick. Samantha on your own Mac: it never leaves the Mac. Samantha on GitHub: it runs in your own fork's Actions, on public repos only. Claude Code or Codex: it goes to Anthropic or OpenAI, on your own account and their terms.
- **Money**: your app sales are read from Apple by the asc tool on your Mac, with your own App Store Connect key. If you sign in to Stripe, you do it on Stripe's own page inside Trippy: Trippy never sees your password, and the sign-in is kept in the Keychain on your device and goes only to Stripe. A Stripe key or a RevenueCat key, if you add one, stays in the Keychain on your Mac and goes only to the service it belongs to. Exchange rates come from open.er-api.com, which is sent nothing about you.
- **Launch**: the launch notes are read from your own projects on GitHub. A Product Hunt token, if you add one, stays in the Keychain on your device and goes only to Product Hunt, and it can only read. If you give your Hacker News name, Trippy asks Hacker News how much karma that name has. Nothing is posted anywhere by Trippy: the buttons open the other site's own page, where you post it yourself.
- **The website** counts visits with Cloudflare Web Analytics. No cookies, no tracking across sites.

No ads, and nothing is sold.

Questions: info@jaybulb.com
