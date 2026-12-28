# Trippy loop handoff (2026-12-28, night)

## What the loop is

Trippy runs `/trippy` in a loop. Each pass reads one board (issues, pull requests, red tests, the machine queue, App Store rejections), merges what was read and passed, fixes what is red, answers what Apple turned down, and gets every app charging and listed. The goal is no open issues in any repo, nothing turned down on the App Store, and every app earning and on Product Hunt, X and Reddit. Fixes must be real. Claude is the default model everywhere.

## Where things stand

- Night pass, still running: 233 issues, about 50 pull requests, 0 red main tests, 2 refusals. Trippy keeps opening pull requests, so that pile moves both ways.
- Refusals: Pith iPhone 15.0.0 (2.1, more information, 2026-12-28). The Pith session is answering it, leave it there. Talli Mac (5.1.1(ix)) is answered and needs an organisation account, which is Joshua's.
- Merged: kernel#241 (Pro from an app reaches the web through RevenueCat, and a Pro subscription on the web through Stripe, both off until their keys are set) and trippy#25 (Post Everywhere, looked at in the run's `mac` pictures).
- Kernel's roadmap lines were each filed as two issues in the same minute (03:25 UTC), and each copy got its own pull request. Closed the copies: issues 228, 225, 221, 218, 216, 220 and pull requests 232, 234, 238. One pair is left: 223 and 224.
- The Trippy app runs and merges, on 2.12.0. 2.13.0 is out; the restart is Joshua's.
- Another session is also working in this repo (pull request 31) and in the `/trippy` skill. Pull before editing either.
- Held on purpose: patois#145, crimecouver#163, turing#283 and #253, joshuatree#1564 and #1566, kernel#185, echo#68, epiphany#389 and #476, nulljosh.github.io#78. Also sighting#23 (a new version and a location permission) and doorstock#2 (a new name and icon): both are another session's work.

## Next, in order

1. epiphany#521 makes the two UI tests wait out GitHub's slow simulator (the `ios` check was red on 7 of its last 14 runs). When green: merge it, merge main into 518 and 520, and let them run. When 518 is green, merge it and close 512, 513 and 515 with "Merged as part of #518."
2. patois#157 has a new UI test, `testAnswerBannerStaysClearOfContinue`. When green, look at `lesson-answer` in the run's `shots`, then merge.
3. kernel#230 (free is three books): its build error is fixed. kernel#229 is the other attempt at the same job. Read both, keep one, close the other and its issue (223 or 224) as a copy. The limit has no UI test yet; add a walk before merging.
4. plain#71: its picture job was cancelled and is running again. Look at the pictures first.
5. Not merged, not yet checked: comfrey#76 (the Mac face scan was never seen), epiphany#519 (its test was never compiled, CI only builds the Mac app), tocks#18 (two UI tests fail: the stopped alarm, and a screenshot that timed out), gastown#53, bcgd#5, kernel#207 (voice never heard), joshuatree#1575.
6. Kernel's site deploys itself after Tests passes on main. Check that `profile.html` on the live site has `managePro`.
- Pith belongs to the Pith session.
7. Trippy 2.14: use any Hugging Face model, switch models easily, and assign a model per kind of task, per issue and per repo. Not started. Claude stays the default everywhere.
8. Then 3.0, per `docs/ROADMAP.md`.
9. Money and launch: about 13 apps are not on Product Hunt. One a day, and Joshua presses Schedule. 18 subscriptions are not sent to Apple. Each needs a yes from Joshua, about one a week.

## Restart prompt

```
/loop /trippy
```

Keep going until the Trippy app is back on `/trippy`: fixing tests, merging PRs, closing issues, and getting every app monetized and on Product Hunt, and then X and Reddit too.
