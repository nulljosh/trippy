# Trippy loop handoff (2026-12-27, checkpoint)

## What the loop is

Trippy sweeps every project on one account: open issues, pull requests, red tests and App Store rejections. Claude or Codex fixes what it can, and auto-merge takes a change only after its tests pass twice on the newest main. Goal: no open issues in any repo and nothing turned down on the App Store, real fixes only. Restart with the prompt below.

## Where things stand

- Trippy 2.12.0 is out. Time left is one number, and App Store time is a fixed three days.
- Last counted at about 218 open issues on 2026-12-26. Not recounted at this checkpoint.
- Today's commits: the start of 3.0 (iPhone tabs, keys for every page, self-update), a Launch page that asks Apple about a new app right away, and new site and README pictures.
- Held for Joshua: the Talli Mac build was refused (5.1.1(ix)); the old `notes` repo still needs deleting (brain#2).
- Held on purpose: patois#145, crimecouver#163, turing#283 and #253, joshuatree#1564 and #1566, kernel#185, echo#68, epiphany#389 and #476, nulljosh.github.io#78.

## Next, in order

1. Merge what is green and read first: kernel#206 (closes #199, #200, #205), plain#71 (look at the pictures), joshuatree#1567 (closes #1532, #1540, #1541, #1542). trippy#19, eponym#47, elah#29 and turing#283 were already merged on 2026-12-27.
2. crimecouver#164 is green and held until the Steam session's Web build and CI on main finish. Then close #154, #155, #156, #158, #159.
3. Joshua's: Talli Mac refusal, and deleting the old `notes` repo.

## Restart prompt

```
/loop /trippy
```
