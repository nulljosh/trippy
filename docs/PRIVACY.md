# Privacy

*Last updated December 2026*

Trippy has no accounts of its own and no server that sees your code.

- **Your GitHub sign-in** stays in the Keychain on your device and goes only to GitHub.
- **Your Apple sign-in**, if you use the App Store page, happens on Apple's own page. Trippy never sees the password. The session stays in the Keychain on your device and goes only to Apple, and Sign Out deletes it.
- **Your issues** are kept in a file on your device, so the list is there when you open the app. Signing out deletes it.
- **Your code** goes to the model you pick. Samantha on your own Mac: it never leaves the Mac. Samantha on GitHub: it runs in your own fork's Actions, on public repos only. Claude Code or Codex: it goes to Anthropic or OpenAI, on your own account and their terms.
- **Money**: your app sales are read from Apple by the asc tool on your Mac, with your own App Store Connect key. On a Mac with Stripe's own command line tool signed in, Trippy reads your sales, subscriptions and prices through it, and never sees its key. Without the tool you sign in on Stripe's own page inside Trippy: Trippy never sees your password, and the sign-in is kept in the Keychain on your device and goes only to Stripe. RevenueCat signs in through your browser and lets Trippy read your projects and their numbers, nothing else. What it gives Trippy, and a Stripe key if you add one, stays in the Keychain on your Mac and goes only to the service it belongs to. Press Disconnect on the Money page to end either one. Exchange rates come from open.er-api.com, which is sent nothing about you.
- **Launch**: the launch notes are read from your own projects on GitHub. On the Mac you sign in to Product Hunt in your browser, and a page on trippy.jaybulb.com sends you back to the app and keeps nothing. What Product Hunt gives Trippy stays in the Keychain on your device and goes only to Product Hunt, and it can only read. If you give your Hacker News name, Trippy asks Hacker News how much karma that name has. Nothing is posted anywhere by Trippy: the buttons open the other site's own page, where you post it yourself.
- **The website** counts visits with Cloudflare Web Analytics. No cookies, no tracking across sites.

No ads, and nothing is sold.

Questions: info@jaybulb.com
