# Trippy loop handoff (2026-12-31, early morning)

## What the loop is

Trippy runs `/trippy` in a loop. Each pass reads one board (issues, pull requests, red tests, the machine queue, App Store rejections), merges what was read and passed, fixes what is red, answers what Apple turned down, and gets every app charging and listed. The goal is no open issues in any repo, nothing turned down on the App Store, and every app earning and on Product Hunt, X and Reddit. Fixes must be real. Claude is the default model everywhere.

## Where things stand

- 255 issues and 40 pull requests open (2026-12-31, 3:40 am). 37 pull requests were merged and 35 issues closed that night, each one read or checked first.
- GitHub's machines were the holdup: 5 Crimecouver films and 14 Turing coding tests held 19 of the 20, with 70 runs in line. The films hit the 6 hour limit around 4 am. Do not cancel other sessions' runs.
- Fixed and waiting for a test: keyrate#88, plain#71 (a real iPhone editor crash, `ea13a7a`), epiphany#540 (location test), tocks#21 and #22, echo#80 and #81, flamingo#35, flint#184 and #203, gastown#54, jmux#16, pith#112, nulljosh.github.io#93. All read. Merge each when green.
- Long-range roadmap goals no longer live as issues: 22 were closed in Pith, Nimble and Ergot on Joshua's word and stay open in the roadmaps. Check the line is in the roadmap before closing another.

## Next, in order

1. Refresh the board and merge what turned green from the list above.
2. After pith#112 merges, close #93, #103, #104 and #107 with "Merged as part of #112." After flint#203, close #183 and #188 with "Merged as part of #203.", then `npm run deploy` and check the live sign-in. Merge flint#203 before #184.
3. Red mains: bcgd, epiphany, flint, nimble, pith (ios), studio, trippy and turing. Most have a fix merged and a run in line, so read the newest run first.
4. Conflicts: gastown#53, and joshuatree#1568, #1575, #1582 and #1594 (join them, and merge them last).
5. Then the issues, smallest repo first.

Held for Joshua: flint#189 (store name Flint Ideas), flint#191 (store text), kernel#185 and #249 (what is free and what is Pro).
Other sessions' work, leave alone: echo#82, elah#47, crimecouver#172, #173, #175 and #202, mailbag#48 and #50, labs#116, joshuatree#1597 and #1598. flint#195 is a draft of 4.0.

## Restart prompt

```
/loop /trippy
```

Keep going until the Trippy app is back on `/trippy`: fixing tests, merging PRs, closing issues, and getting every app monetized and on Product Hunt, and then X and Reddit too.
