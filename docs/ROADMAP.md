# Roadmap

Trippy is at 2.13. A tick means it is in the code; each step's **Proved by** is checked apart. Each number is one idea finished and working on a real account, not a date. The direction: from a list you press Fix on, to software that looks after itself and only asks when a person has to decide. What similar products do, with sources, is in [RESEARCH.md](RESEARCH.md).

Each step ends with who should do it: `[opus]` engine and safety, `[sonnet]` screens, fixes and tests, `[haiku]` one-file changes, `[joshua]` needs his account, his phone or his yes.

## Now

What Trippy's own records said on 2026-12-22: 343 open issues. 139 were parked for a person, about 94 sat in a pull request, 61 fixes were written and waiting to be sent, and 45 had not been started. Half of all fixes were written in 47 seconds, nine in ten in about two minutes. **Writing is fast. Waiting and asking are slow.** That sets the order:

1. **2.5 Nothing slips past the merge check.** Auto-merge is on, and one promise is not kept on every path yet. Small, so it goes first.
2. **2.6 Red for the right reason.** Fixing what is red comes before anything new.
3. **2.7 Needs you.** The 139 parked issues become short questions with buttons. The biggest win on this page.

**Waiting on Joshua**
- [ ] For 2.10: may this Mac build code that a model wrote, inside a closed box? `[joshua]`
- [ ] For 4: may Trippy open a pull request that changes a workflow file, when you press a button for that one change? It never merges one by itself `[joshua]`
- [ ] For 5: may Trippy put a merged change live by itself on the sites you pick? `[joshua]`
- [ ] For 10: accept Anthropic's commercial terms for a product that runs Claude Code, or ask them first `[joshua]`

## Asked for on 2026-12-23
Open the phone, press one button, and everything gets done: issues, merges, App Store fixes, money, and then telling people about it.

- [x] One Start and Stop button for the whole loop, on the Mac and the iPhone `[opus]`
- [x] App Store and Money on the iPhone `[opus]`
- [ ] App Store sales on the iPhone. Apple's reports come through the `asc` tool, which only runs on a Mac `[opus]`
- [x] **Getting the word out.** The Launch page (2.11): what to do next, what there is to buy in each app, Product Hunt votes and stale names, and each project's launch words with a copy button. Product Hunt's API reads and never posts, and Reddit shows nothing to an app that is not signed in, so posting stays a button on their own pages `[opus]`
- [ ] Launch: write the Product Hunt words with the model when a project has none, as a file in its `launch` folder through a pull request. Never for Hacker News, whose rules ban it `[opus]`
- [ ] Launch: say when a page went stale because a new version is out, and read Reddit as the person who signed in, the way Stripe's dashboard is `[opus]`
- [ ] Money: what Apple and Stripe have paid out against what they owe, and Apple's own subscription report for people who do not use RevenueCat `[opus]`
- [ ] Fixes without a Mac: sign in with GitHub, subscribe through Apple, and each fix runs in a closed box on our side (`service/`). Check whether Cloudflare can run the boxes, or whether it takes a Linux server `[opus]`

## 2.5 to 2.12

### 2.5 Nothing slips past the merge check
**True for you:** what Trippy promised to leave to a person can't merge by itself, whoever wrote the pull request.

- [x] Check the refused paths again right before a merge. `Fixer.refuse` runs on fixes written on this Mac, but `Board.settle` and `Board.tend` merge whatever the reader passes. A pull request that came from `fix.yml` and touches a workflow could go through. `GitHub.review` hands back every file name, old names of moved files too, and both hold when one is refused `[opus]`
- [x] The same check inside `.github/workflows/fix.yml`, before it pushes. A refused change becomes a note on the issue `[opus]`
- [x] Refuse `.github/actions/` as well. Hold for a person, but still open, a pull request that changes `CLAUDE.md`, `AGENTS.md` or an install script in `package.json`: those steer later runs `[opus]`
- [x] `Fixer.weaker(diff)` spots a removed test, a skip, or a check told to ignore errors. Such a change is held with the line that shows it, and `Brief.review` is told to look for it `[opus]`
- [x] `Brief.clean` takes HTML comments and invisible characters out of titles, issue text and comments before a model reads them. On a stranger's issue the app says that something was hidden, because the person who reads it before pressing Fix can't see it `[opus]`
- [x] Merge all skips a pull request with a refused path. Its own Merge button says "Changes a workflow" `[sonnet]`
- [ ] `SafetyTests` gets one test for each promise in the safety paragraph of `CLAUDE.md` `[opus]`

**Proved by:** the new tests fail on the 2.4 code and pass on this one. On a practice project with auto-merge on, a pull request that changes a workflow is still open an hour after its tests passed.
**Needs:** nothing. **Size:** small.
**Risk and rule:** holding too much, since 139 are parked already. Only the paths above are added, and the number held is compared before and after.
**Learned from:** Copilot takes hidden text out; the attack on Cline; GitInject; the METR study.

### 2.6 Red for the right reason
**True for you:** a red pull request is moved, run again or fixed depending on what is wrong with it, and one that was closed gets another go instead of lying there.

- [ ] A red pull request that is only behind the main branch is brought up to date first, with GitHub's own button. No model is used `[sonnet]`
- [ ] One that conflicts gets the main branch merged into it: `Fixer.mend` gets a conflict mode, the model settles the lines, and it goes out as one more commit. Never by force. `Shelf` keeps one commit of history now and has to fetch back to where the two split `[opus]`
- [ ] Failed, then passed, on the same commit is **unsteady**, not broken. Read it from the attempts GitHub keeps for each run, store it per project and job, and show the word on the Tests page (`Build`, `Project.what`, `Board.standing`) `[opus]`
- [ ] A test known to be unsteady is started again once before anything is filed. Three times within two weeks files one issue to make the test steady. Both numbers are a first guess. A test is never skipped or put aside `[opus]`
- [ ] Closed pull requests: about 24 issues only say "Its pull request is closed and the issue is still open", and nothing wakes them. `Board.load` finds out who closed it and why. Closed by Trippy, or by joining it into another one: back in line, with the reason in `Brief.fix`. Closed by a person who said why: one more go, told those words. Closed without a word: that is a no, and it becomes a question in 2.7 `[opus]`
- [ ] One pass over the ones parked today for that reason `[sonnet]`
- [ ] When GitHub no longer has the log of a red run, run it again and read that one. `Fixer.work` parks it now `[sonnet]`

**Proved by:** a conflict, an unsteady test and a closed pull request made on purpose in a practice project, each settled without a press. On the real account, the closed ones left are only those a person closed without a word.
**Needs:** 2.5, because more will merge by itself. **Size:** medium.
**Risk and rule:** calling a broken test unsteady hides a bug, so one that never passes on the same commit is always broken. Branches of others get a commit, never a rewrite, and only as today: inside the project, by someone who may push.
**Learned from:** Trunk's same-commit rule; Renovate updates the branch before it merges; Claude's auto-fix can't react to conflicts by itself.

### 2.7 Needs you
**True for you:** everything that waits for you is on one page, one short question at a time, answered with a press or one line, and the fix goes on from your answer.

- [ ] `Ask` in `TripwireCore`: pick one, yes or no, a line of text, put a key somewhere, make a recording, do this yourself. Under 20 words, with the choices, what each one leads to, and the issue behind it. `Record` keeps the question and the answer, and an old `state.json` still opens `[opus]`
- [ ] Writers may end with `RESULT: ask - question | choice | choice`. `Brief.read` turns that into an `Ask`. Stuck stays for what nothing can move `[opus]`
- [ ] The parked ones are turned into questions once, 40 at a time like `Board.sort`, from the issue and the note. One that turns out to be work for code goes back in line `[opus]`
- [ ] The same question is asked once. One answer moves every issue that waits for it `[sonnet]`
- [ ] The answer goes into the next `Brief.fix` as the owner's words, above the issue's own `[opus]`
- [ ] Keys: Trippy opens the exact page where the key belongs, then asks GitHub whether a secret by that name is there. It never reads, keeps or passes on the key itself `[opus]`
- [ ] Decide whether you may paste a key into Trippy, which hands it straight to `gh secret set` and forgets it `[joshua]`
- [ ] The ones "Held for you" are in the same line: the reader's reason, the change, and Merge, Send Back or Close `[sonnet]`
- [ ] The page: "Needs you" on top of the sidebar with its number, one card at a time, keys 1 to 9, Later, and "Won't do", which closes the issue on GitHub. The menu bar shows the number `[sonnet]`

**Proved by:** pictures of every kind of card. On the real account each parked issue has a question or a plain reason why there is none. Joshua answers ten in a row, and the time that took is written down here with how many of the ten led to a fix.
**Needs:** 2.6 for the closed ones. **Size:** large.
**Risk and rule:** a bad question is noise. Each card has "Bad question", and more than one in ten of those means the wording is fixed before anything else. Trippy lists choices about money, names, legal words and people's data, and never picks one. Strangers' issues get no question made by a model.
**Learned from:** Claude's auto-fix asks when a comment could mean two things; more than half of CodeRabbit's comments were turned down.

### 2.8 Apple's questions answered
**True for you:** when Apple turns a version down, you see which answers are ready, which only you can give, and the answer can't say something that is not true.

- [ ] Split Apple's message into single requests (`Rejection.asks`). For each one: a draft with the file it came from, a change to the code, or "only you": a recording from a real phone, a demo account, a contract `[opus]`
- [ ] When Apple only asks for information, no issue is filed for the code. It goes to Needs you as a checklist (`Board.report`, `ResolveView`) `[sonnet]`
- [ ] Send stays off until every "only you" item is there. Words like "attached", "tested on" and "recorded" are checked against what is really attached or ticked `[opus]`
- [x] A row for 2.1 "information needed" in `Fixes.swift` `[haiku]`
- [ ] The same list before sending: demo account, notes, contact, a recording when hardware is involved. It sits next to `asc validate` in `Checklist.swift` `[sonnet]`
- [ ] Tell me when an app changes state. `Board.news` sees it already and only has to tell the Mac app, which has `Notes` for this. Then take out `Watch.poll`, which never starts `[sonnet]`
- [ ] Refresh is quick: the on-sale question goes out for six apps at a time, after the list is on screen (`StoreBoard.loadApps` asks one by one) `[sonnet]`
- [ ] Nothing out of reach: the agreements banner on the App Store page, the account menu and settings file in Settings. `TwoFactor.watch` is never called and its sign-in texts a code, so it goes, with whatever only served it `[sonnet]`

**Proved by:** Trippy's own rejection of 2026-12-22 is answered from this page and the version is approved. A test writes "recording attached" with no file and Send stays off.
**Needs:** 2.7 for the cards. **Size:** medium.
**Risk and rule:** no answer to Apple and no change in App Store Connect without a click. A false claim to App Review can cost the account.
**Learned from:** Apple says most open problems are 2.1; fastlane's precheck; Helm's launch checklist.

### 2.9 The phone
**True for you:** you answer the questions, see every project's tests and start a fix from your phone, and your Mac does the work on your Claude plan.

- [ ] Move the cards of 2.7 and the Tests list (`Project`, not only `Build`) into `TripwireCore`, and use them in `PhoneApp.swift` `[sonnet]`
- [ ] Phone and Mac share questions, answers and requests through the person's own private iCloud. Nothing about it is written on a public issue. Without iCloud, each works alone as today `[opus]`
- [ ] Fix and Fix all tests become a request the Mac takes up on its next look. When no Mac has been seen for ten minutes, the phone offers GitHub Actions and says that Gemma or Kimi writes there, not Claude `[opus]`
- [ ] A stranger's issue still has to be opened and read on the device where Fix is pressed `[opus]`
- [ ] At most one notification a day about questions, off until turned on `[sonnet]`
- [ ] New App Store pictures from the `shots` artifact `[sonnet]`
- [ ] Send it to Apple `[joshua]`

**Proved by:** an answer given on the phone while the Mac is asleep, and the fix goes on by itself once the Mac wakes. Pictures from GitHub's Macs, iPhone and iPad, light and dark.
**Needs:** 2.7, and the iPhone app approved. **Size:** medium.
**Risk and rule:** a request from the phone is a press by the person, nothing more. It can't turn on auto-merge or get round the refused paths.
**Learned from:** OpenHands starts from one label; Helm keeps the phone for quick answers.

### 2.10 Built here first
**True for you:** a Swift fix that does not build never waits in line for one of GitHub's five Macs.

- [ ] Yes or no to building here, with the box below as the condition `[joshua]`
- [ ] `Builder` in `TripwireCore` builds a checkout and runs nothing from it: no network, writes only in its own folder, no reading of the home folder. Packages are fetched beforehand from the main branch's own list `[opus]`
- [ ] It does not build when the fix touches `Package.swift`, the project file, `project.yml`, a macro or a build script. Those run commands, so GitHub builds them `[opus]`
- [ ] One build at a time, at low priority, only with enough free memory, like `LocalModel.noRoom`, and never while another build or a release runs. Measure first how much a build takes on the 8 GB iMac `[opus]`
- [ ] It says so when the project needs a newer Xcode than this Mac has. The iMac has Xcode 15.2, so code for the newest systems still goes to GitHub `[sonnet]`
- [ ] A build error goes back to the writer before anything is sent, twice at most (`Fixer.work`) `[opus]`
- [ ] The reader hears "it builds on this Mac". That answers the hold for "no passed check builds the app". It never counts as a passed test in `PullStatus.tested` `[opus]`

**Proved by:** `SafetyTests` with a package that tries to write outside its folder, read the home folder or call the network, all stopped. The share of first pull requests that come back red, two weeks before and after.
**Needs:** 2.5. **Size:** medium.
**Risk and rule:** code from a model can do harm while it is being built, and `sandbox-exec`, which would make the box, is something Apple calls deprecated. If the box can't be shown to hold, this step is dropped, and the quick Linux step of 4 catches what it can. The model itself still gets no shell.
**Learned from:** Aider hands errors straight back; Mergify runs a quick check before the long one; mini-swe-agent lists several kinds of closed box.

### 2.11 Every language, once
**True for you:** you write what is new once, and every platform and language gets it. Trippy speaks yours too.

- [ ] Draft What's New from the pull requests merged since the last version, in plain words, short, only what a user would notice `[opus]`
- [ ] One field in `MetadataView`, translated into each language the version has, for iPhone, iPad and Mac. All of them are on screen with their length before one press sends them `[opus]`
- [ ] Trippy's own words in the eleven languages: `Stage.words`, `Live.Step.words` and the notes in `Board` are plain text today. Check that `build.sh` puts the language files in the app `[sonnet]`
- [ ] `--shots` in every language, looked at for cut-off words. English stays when a word is missing `[sonnet]`

**Proved by:** one real version sent with its notes in all its languages. Pictures in the longest language with nothing cut off.
**Needs:** 2.8. **Size:** medium.
**Risk and rule:** a wrong translation is public, so each is shown next to the English and the send is a click.
**Learned from:** Helm translates listings, and does not say it writes the notes for all platforms at once.

### 2.12 How far it has come
**True for you:** you see open issues going down over time, and where the time goes.

- [ ] `Board.history`: open issues per day, worked out from GitHub's own opened and closed dates, so the past is there from the first launch `[sonnet]`
- [ ] A small graph above the list, with the number now and the number a month ago `[sonnet]`
- [ ] For each fix, when it was written, sent, tested and merged (`Record`). The page splits the time into writing, waiting for a machine and waiting for you `[opus]`
- [ ] A card for the week to share: fixed, turned green, approved by Apple. Numbers only. A project's name is added by hand, and a private one never can be `[sonnet]`

**Proved by:** the graph matches the count on GitHub on three days picked at random. A picture of the card.
**Needs:** nothing. **Size:** small.
**Risk and rule:** a card is made on the device and leaves only through the Share button.
**Learned from:** our own records changed this page more than any product did.

## 3 to 10

### 3 Nothing is red
**True for you: every project on the account has been green for seven days, no pull request is older than a week, and the only presses were ones only a person may make.**

- [x] When a main branch turns red right after a merge, find that merge (`Board.blame`), open a pull request that takes it back, and open the issue again with the log. It passes the same tests and the same reader `[opus]`
- [ ] A pull request older than seven days is moved, corrected, asked about, or closed with its reason. None is just left (`Board.stale`) `[opus]`
- [ ] A fix for a workflow file is not thrown away. `Fixer.collect` drops it today; keep the change so Needs you can show it to copy `[sonnet]`
- [x] The Tests page counts the days in a row that everything was green, and says what ended the last run `[sonnet]`
- [ ] Trippy updates itself: it looks at the newest release, checks that the download is signed by the same team and approved by Apple, and asks. An old copy keeps old safety rules `[opus]`

**Proved by:** the seven-day count on Joshua's account, with `tripwire-cli tests` saved once a day.
**Needs:** 2.5 to 2.10. **Size:** medium, then a week of waiting.
**Risk and rule:** two changes that take each other back in a loop. One merge is taken back once; after that a person looks. Red that needs a workflow change counts as yours until 4.
**Learned from:** Runway stops a bad release first; Renovate merges one at a time so blame is clear.

### 4 Every project tests what it ships
**True for you: no project is left where a change can merge without anything having built it.**

- [ ] Yes or no to pull requests for workflow files, one press for each change `[joshua]`
- [ ] A change to `.github/workflows` becomes a card in Needs you with the whole file. The press opens the pull request with `needs-human` on it. The merge check of 2.5 never lets one through by itself, also with auto-merge on `[opus]`
- [ ] `Board.uncovered`: projects where nothing builds the app, or nothing runs at all, read from the workflows the way `Board.needsMac` does `[opus]`
- [ ] A handful of ready-made workflows, written and read by hand: Swift package, iPhone app, Mac app, Node, Python, plain site. Read-only rights, no secrets, outside actions pinned to one commit, old runs cancelled, the cheapest machine that works. A model only fills in names `[opus]`
- [ ] Where a Mac is needed, a quick Linux step goes before it, so a typing mistake never takes a Mac `[opus]`
- [ ] When such a test is merged, fixes held for "no check builds it" are tested and read again by themselves `[opus]`
- [ ] The Tests page offers it on every project under No tests `[sonnet]`

**Proved by:** the list of projects without a build is empty, or each one left has your "not needed". The number of holds for that reason, before and after.
**Needs:** 2.7, 3. **Size:** large.
**Risk and rule:** this loosens what `Fixer.refuse` stops, so it waits for the yes. A workflow can reach secrets, which is why the ready-made ones have none and a person reads every one.
**Learned from:** GitInject found settings files to be the worst way in; Copilot's workflows wait for a press; Mergify's two steps.

### 5 Merged is live
**True for you: a merged fix is on the site minutes later, and if the page broke it is taken back before you notice.**

- [ ] First only show it: a pile "Merged, not live" for each project, from the commit that is live against the main branch `[sonnet]`
- [ ] Yes or no, per site. Off for every site until turned on `[joshua]`
- [ ] Use the project's own deploy workflow on GitHub when it has one. Trippy only starts it, so nothing new runs on this Mac `[opus]`
- [ ] Otherwise a command the owner typed in Settings, run on a fresh copy of the merged commit. Never one that a model or a file in the project suggests, and only with that site's key `[opus]`
- [ ] Look at the live page after: it answers, the title and main words are there, no new errors, and a picture before and after `[opus]`
- [ ] Take it back when that fails: `wrangler rollback` for Cloudflare, the host's own way elsewhere. Then the issue opens again with what was wrong `[opus]`
- [ ] A change to stored data, sign-in or payments is never put live by itself. Taking back the code does not take back the data `[opus]`

**Proved by:** a practice site broken on purpose and back within minutes with nobody pressing. Then trippy.jaybulb.com for two weeks. Then the rest, one at a time.
**Needs:** 3 and 4. **Size:** large.
**Risk and rule:** a deploy command runs code a model wrote, with a real key. That is the largest step on this page, so it goes site by site, GitHub's machines first. App Store versions are never sent this way.
**Learned from:** Runway; Cloudflare's rollback leaves data alone; Jules repairs failed deploys on Render.

### 6 A fix proves itself
**True for you: for a bug, the pull request shows a test that failed before the fix and passes after it.**

- [ ] For a project that tests on Linux, the writer adds the test first, as its own commit. It has to fail for the reason in the issue before the fix is added `[opus]`
- [ ] `Patch.proof` keeps both runs. The pull request, the app and `Brief.review` show them `[opus]`
- [ ] A test that passes without the fix proves nothing. It is written once more, or the pull request says "no proof" `[opus]`
- [ ] No proof is asked for words, looks and settings. The sorter says which kind an issue is `[sonnet]`
- [ ] Decide whether tests may also run on this Mac, in the box of 2.10 `[joshua]`
- [ ] Compare holds, corrections and take-backs, with and without proof, over the first 50 `[sonnet]`

**Proved by:** 50 real bugs with both runs linked. Ten of them read by hand to see that the test tests the bug.
**Needs:** 4, for the Linux step. **Size:** large.
**Risk and rule:** twice the runs. Mac projects stay out until the line is short enough. Old tests are never changed to make a new one pass.
**Learned from:** METR: half of what passes the tests would still be turned down.

### 7 See the change
**True for you: every change to a screen comes with a picture before and after.**

- [ ] Sites: the page before and after, phone and desktop width, light and dark, drawn off screen `[opus]`
- [ ] Swift apps: pictures from the project's own test run, the way Trippy's `shots` artifact works. A project without them gets that step through 4 `[opus]`
- [ ] Before and after next to each other in the app, with what moved marked `[sonnet]`
- [ ] The last reader gets the pictures with the change and the owner's rules `[opus]`
- [ ] A page that changed and is not in the issue holds the merge `[opus]`
- [ ] Pictures stay on this Mac. One goes into a public pull request only with sample data on it, or by a press `[opus]`

**Proved by:** ten merged changes to screens, each with pictures. One made to break another page is held.
**Needs:** 5 for sites, 4 for apps. **Size:** large.
**Risk and rule:** a picture can show private data. `Brief.review` holds those already, and the default is not to publish.
**Learned from:** Jules sends pictures back.

### 8 It remembers
**True for you: you never have to tell Trippy the same thing twice.**

- [ ] A memory per project on this Mac: what broke and what fixed it, what was turned down and in which words, your answers from Needs you `[opus]`
- [ ] The few entries that fit the issue go into `Brief.fix`, as a small part of `Engine.room` `[opus]`
- [ ] Every entry can be read, changed and deleted in the app, and shows where it came from `[sonnet]`
- [ ] Only words from people who can push get in. Nothing from strangers, logs or web pages `[opus]`
- [ ] An answer that sounds like a rule for everything is offered for Your rules, with a press `[sonnet]`
- [ ] Try 30 finished issues again with and without memory. If the first try is not better, leave it out `[opus]`

**Proved by:** those 30. The number of questions asked twice is zero for a month.
**Needs:** 2.7. **Size:** medium.
**Risk and rule:** a wrong memory repeats a mistake quietly, so an entry goes when a later fix contradicts it. Never keys, never private data.
**Learned from:** Jules keeps corrections per project; CodeRabbit learns from replies.

### 9 One look in the morning
**True for you: one page says what was fixed, what was taken back, what it used, and what needs you.**

- [ ] The page: fixed, taken back, green or red, at Apple, and the number of questions. If nothing happened, it says so in one line `[sonnet]`
- [ ] What each fix used: the count in Claude Code's answer, and the share of the plan. Money only with an API key (`Usage`, `Record`) `[opus]`
- [ ] What people say: App Store reviews and crashes from testers, grouped by cause, each one a suggested issue. A press files it `[opus]`
- [ ] An issue filed from a review stays a stranger's words. Trippy files it under your name, so `Issue.trusted` would let a sweep take it. It gets a label that keeps it out until you have read it `[opus]`
- [ ] Suggest an issue only when code can likely fix it, and only after more than one report `[opus]`
- [ ] App Store Connect tells the watcher when a state changes, and the watcher tells your devices. Asking every 15 minutes stays as the spare `[opus]`
- [ ] One notification at the time you pick, off until turned on `[sonnet]`

**Proved by:** two weeks of mornings on the real account, checked against GitHub and App Store Connect. A review with an order for the model hidden in it goes nowhere.
**Needs:** 2.9, 2.12, 5. **Size:** medium.
**Risk and rule:** replies to customers are never sent without a click. Strangers' words never reach a model that writes code before a person has read them.
**Learned from:** Sentry waits for ten events and a good score; Helm turns feedback into issues; Dependabot shows what too many messages do.

### 10 Other people's accounts
**True for you: someone who has never met Joshua installs it, signs in, and has a real fix merged within ten minutes.**

- [ ] Claude's terms. A person may use their own plan with the unchanged Claude Code, also when another product runs it. The product has to accept the commercial terms, and may not offer the Claude sign-in or keep it. Accept them, or ask Anthropic, before inviting anyone `[joshua]`
- [ ] The whole way with a new GitHub account, a new Mac user and one small project. Write down every place it stops `[opus]`
- [ ] A copy of `fix.yml` under another name works from start to end. Until 2.4 it only took `nulljosh/` projects `[opus]`
- [ ] Look for everything else that assumes one owner: `FIXER` in `ci.js`, and the wording of errors and pull requests `[sonnet]`
- [ ] Rights for picked projects only, through a GitHub App, in place of one sign-in that can write everywhere `[opus]`
- [ ] Register that GitHub App `[joshua]`
- [ ] The first fix is chosen, not swept: one easy issue of your own, with tests that need no Mac. Every step shows how long it takes `[opus]`
- [ ] Auto-merge stays off, and can't be turned on before five fixes were merged by hand `[opus]`
- [ ] Every `Trouble` says what to do next, in one line, with a button when there is one `[sonnet]`
- [ ] No Claude plan: an API key works as well as the plan, tested from start to end. Samantha is offered where the Mac has room `[opus]`
- [ ] Privacy page, help page and a way to remove everything `[sonnet]`
- [ ] Ask five people who don't know the project to try it, and watch `[joshua]`
- [ ] Decide what it costs `[joshua]`

**Proved by:** those five, with the time to the first merged fix for each. Where one stopped is written here.
**Needs:** 3 to 6. 7 to 9 make it better but do not hold it up. **Size:** large.
**Risk and rule:** other people's code and keys. Every safety rule holds without a setting to turn it off, and a stranger's issue on a stranger's project is still a stranger's.
**Learned from:** Anthropic's rules changed and changed back within a year; Copilot lets only people with write access start it.

## 15 to 100

Less certain. Each says what has to be true first. It gets its own steps, like the ones above, when the number before it is done.

### 15 Old packages and security notices, quietly
**True for you:** packages stay current and holes get closed without a flood of pull requests.
- [ ] Read GitHub's own notices, and only speak up when the project uses the broken part. Where that can't be told, say so `[opus]`
- [ ] One pull request per project for small updates, large ones alone, and none for a release that is only days old unless it closes a hole `[opus]`
- [ ] A project that already has Dependabot or Renovate keeps it. Trippy repairs their red pull requests instead `[sonnet]`

**First:** 4, because an update without a real test is a guess. **Proved by:** a month on the real account, with fewer pull requests than Dependabot would open and no known hole left that the code can reach. **Risk and rule:** a poisoned package. Install scripts are held since 2.5. **Learned from:** Turn Dependabot Off, Renovate, Snyk. **Size:** large.

### 20 Windows and Linux
**True for you:** the same list and buttons on any computer.
- [ ] The engine without the Mac parts: `TripwireCore` and the command line tool build and pass their tests on Linux `[opus]`
- [ ] One web version of the iPhone app that talks to it on the same computer `[opus]`
- [ ] Sign-ins kept in each system's own safe place `[opus]`

**First:** people from 10 who ask for it, and a Claude Code with the same `--restricted` there. App Store pages stay on the Mac. **Proved by:** the ten-minute test of 10 on a clean Windows and a clean Linux computer. **Risk and rule:** a local web page other sites can reach; it answers only to its own window. **Learned from:** mini-swe-agent stays small. **Size:** large.

### 25 Google Play next to the App Store
**True for you:** both stores in one list, with what each asks for.
- [ ] Versions, listings and reviews of Android apps in `StoreBoard`, with the same rule: read freely, change with a click `[opus]`
- [ ] Find out whether Google gives the reason for a no through its API. If not, the reason is pasted in and handled like Apple's `[opus]`
- [ ] The key for the Play account `[joshua]`

**First:** an Android app on the account that is updated regularly. **Proved by:** one real update sent from Trippy. **Risk and rule:** nothing sent without a click. **Learned from:** Runway shows both stores as one release. **Size:** medium.

### 30 Teams, and wherever their code lives
**True for you:** a fix goes to the person who knows that code, and only people you picked can say yes.
- [ ] Who may approve what, taken from the project's own owners file, not a new list `[opus]`
- [ ] Questions go to the person they are about `[opus]`
- [ ] GitLab and Forgejo behind the same `GitHub` calls, one at a time, starting with the one a real team asks for `[opus]`

**First:** 10, and one team that uses it every week. **Proved by:** that team, for a month. **Risk and rule:** the one who asked for a fix can't be the only one to approve it where the project asks for a review. **Learned from:** Copilot has that rule; Graphite and Claude are ahead with teams, so this only makes sense if whole accounts are the reason to pick Trippy. **Size:** large.

### 40 Any model
**True for you:** each kind of issue goes to the cheapest model with a record of getting it right.
- [ ] Keep score per model and kind of issue: merged, corrected, held, taken back `[opus]`
- [ ] `Engine` takes other makers' tools with the same box: no shell, only the checkout `[opus]`
- [ ] The last reader is never the model that wrote the fix `[opus]`

**First:** enough finished fixes with proof (6) for the score to mean something. **Proved by:** the same share merged for less of the plan. **Risk and rule:** a tool without a closed box is not used, however good it is. **Learned from:** the Claude plan rules moved twice in 2026. **Size:** large.

### 50 It finds things first
**True for you: a crash, a slow page or a broken link has a fix waiting before anyone reports it.**
- [ ] Crashes from released apps through App Store Connect, slow and broken pages by visiting them, failed API calls from the watcher `[opus]`
- [ ] Each finding is scored: how many people, how sure, can code fix it. Low ones wait on the morning page and are never filed `[opus]`
- [ ] What was turned down teaches the score `[opus]`

**First:** 8 and 9 work and the morning page is still being read. **Proved by:** over three months, more findings accepted than turned down. If not, it stays off. **Risk and rule:** noise, and strangers' words inside crash notes. **Learned from:** Sentry's score, CodeRabbit's 56% turned down. **Size:** large.

### 75 Several projects at once
**True for you:** a change that touches five projects lands in the right order, or not at all.
- [ ] Know which projects use which, from their packages and addresses `[opus]`
- [ ] One plan with a pull request in each. All have to pass before the first one merges `[opus]`
- [ ] When the same fix has gone out many times, turn it into a recipe that does it the same way everywhere, without a model `[opus]`

**First:** 5, since landing together means being live together, and taking back works everywhere. **Proved by:** a renamed API field, changed in the server and every app that reads it, with nothing broken in between. **Risk and rule:** half done is worse than not started, so the way back is tested first. **Learned from:** OpenRewrite and Moderne, Graphite, Mergify. **Size:** large.

### 100 Stable
**True for you: what worked in 3 still works, and every safety rule has a test that fails when the rule is broken.**
- [ ] Settings, records and commands from 3 open and run `[opus]`
- [ ] Break each safety rule on purpose, one at a time, and see its test fail `[opus]`
- [ ] Someone from outside tries to get past the rules, and what they find is fixed and published `[joshua]`
- [ ] Trippy has looked after its own project for a year `[opus]`

**First:** people who depend on it. **Proved by:** the outside report. **Risk and rule:** the rules themselves can only get stricter from here without a yes. **Learned from:** GitInject. **Size:** large.

## 200 to 1000

Directions. No steps are worth writing yet, only what has to be true first. Whoever gets there rewrites these.

- **200 Proof for every bug.** The rule of 6 for every project, with apps and screens too. First: running an app's tests is cheap, on your own Mac or someone's machines. Known by: no bug fix merges without its failing test, for a year `[opus]`
- **300 Small features from one sentence.** You describe it, click through a working preview, then say yes. First: previews (7) and going back (5) are ordinary, and half of the small features asked for are kept as they are. Studies say features nobody wanted are a main reason to turn an agent down, so it only ever starts from your sentence `[opus]`
- **500 A year by itself.** One real project gets its updates, store versions, answers, tests and pages for a year while a person only sets the direction. Clicks for Apple and money stay clicks. First: 50 and 75 `[opus]`
- **700 Proof instead of tests where it matters.** Sign-in, money and private data are checked by a prover, with Plank and Ergot. First: one real piece of such code has been proved, in a language people use, and the proof survived a year of changes. This may turn out to fit only small parts `[opus]`
- **1000 You say what the software should do.** Keeping that true is no longer anyone's job. The sentence is the source, and code, tests, pages and store entries follow it. The safety rules are still there, and a person still says yes to what can't be undone `[joshua]`

## Rules

- A number is reached when its "true for you" line is true on a real account. No number is skipped, and nothing is renumbered to look further along
- The safety rules in `CLAUDE.md` hold at every number: Claude runs restricted and without a shell, the token stays in git's credential helper, refused paths stay refused, strangers' issues are never swept, no answer to Apple and no change in App Store Connect without a click, and nothing merges without a person unless auto-merge is on and real tests passed twice. A step that loosens one waits for Joshua and is marked `[joshua]`
- Trippy never merges a change to `.github/workflows` by itself, at any number
- Fixing what is red goes before anything new
- One release per idea: tests pass, screenshots looked at, then the version, the landing page and this file change together
- Numbers in this file are measured, or called a first guess. When a proof fails, that is written here too
- Before starting a number, read what its products in `RESEARCH.md` do now. They move fast

## Models, after 2.13.0
- [ ] Any model from Hugging Face through Ollama, not only Samantha: paste or search a name, see its size and whether it fits this Mac, download, remove
- [ ] Switch model from one menu that is always in reach
- [ ] Give a model a job: by kind of work (issues, tests, reviews, App Store), by single issue, or by whole project. The narrowest choice wins
