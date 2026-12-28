# Trippy loop handoff (2026-12-27, evening)

## What the loop is

Trippy runs `/trippy` in a loop. Each pass reads one board (issues, pull requests, red tests, the machine queue, App Store rejections), merges what was read and passed, fixes what is red, answers what Apple turned down, and gets every app charging and listed. The goal is no open issues in any repo, nothing turned down on the App Store, and every app earning and on Product Hunt, X and Reddit. Fixes must be real. Claude is the default model everywhere.

## Where things stand

- Evening pass stopped by /save: 217 issues, 52 pull requests, 2 red main tests (Trippy's iPhone build, since fixed and running again; an old Epiphany dependency run with no open alert), 1 refusal.
- Merged: epiphany#511, blackcomb#45, turing#292, keyrate#82, kernel#205. Closed kernel#211.
- Trippy 2.13.0 is out. It has an App Store page with every app's icon, store words and screenshots, and a Money page that reads Stripe, RevenueCat and downloads. Product Hunt, RevenueCat and Stripe sign in through the browser. It runs in the background. The landing page is being refreshed for 2.13.0 by the main session.
- A bug that could silently move Trippy off Claude onto the small local model is fixed. Fixes had stopped because of it.
- The `/trippy` skill now counts money and launch posts as part of getting to zero.
- Pith: thirteen small features are merged as one (pull request 63). Six more are in pull request 64. Tests pass locally, waiting on GitHub.
- Joshua's: the Talli Mac build was refused (5.1.1(ix)). The old `notes` repo is still to delete (brain#2).
- Held on purpose: patois#145, crimecouver#163, turing#283 and #253, joshuatree#1564 and #1566, kernel#185, echo#68, epiphany#389 and #476, nulljosh.github.io#78.

## Next, in order

1. epiphany#518: when green, read, merge, close 512, 513 and 515 with "Merged as part of #518." If `testTheLocationButtonFindsYou` fails a third time, fix the test.
2. Trippy's App run on main, then trippy#27 (change its body to "Part of #21"; the tab was never pressed) and trippy#25. kernel#206 (then close 199 and 200). plain#71 (look at its pictures first).
- Not merged, not yet checked: patois#157 and comfrey#76 (change not in any screenshot), sighting#23 (new screens), kernel#207 (voice never heard), epiphany#519 (its test was never compiled), tocks#18 and joshuatree#1575 (red), bcgd#5.
- Pith belongs to the Pith session.
3. Trippy 2.14: use any Hugging Face model, switch models easily, and assign a model per kind of task, per issue and per repo. Not started. Claude stays the default everywhere.
4. Then 3.0, per `docs/ROADMAP.md`.
5. Money and launch: about 13 apps are not on Product Hunt. One a day, and Joshua presses Schedule. 18 subscriptions are not sent to Apple. Each needs a yes from Joshua, about one a week.

## Restart prompt

```
/loop /trippy
```

Keep going until the Trippy app is back on `/trippy`: fixing tests, merging PRs, closing issues, and getting every app monetized and on Product Hunt, and then X and Reddit too.
