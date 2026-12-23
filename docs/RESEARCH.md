# What similar products do, and what Trippy should learn from them

Read on 2026-12-22, for `docs/ROADMAP.md`. Each claim has its source. **(page)** means the page itself was read. **(search)** means only a search extract of it was read, so check the page before quoting it anywhere. What a company says about its own product is marked as its own word. Prices and limits change; look again before relying on one.

## Bots that keep packages up to date

**Dependabot** opens pull requests for old packages and security notices.
- Take: grouping. One pull request for all small updates of a kind, big ones alone. [GitHub's guide](https://docs.github.com/en/code-security/tutorials/secure-your-dependencies/optimizing-pr-creation-version-updates) (search)
- Avoid: noise. A well-known Go maintainer turned it off and called it "a noise machine": one fix led to thousands of pull requests in projects that never used the broken function. He runs a check once a day that only speaks up when the project can really reach the bad code. [Turn Dependabot Off](https://words.filippo.io/dependabot/) (page)

**Renovate** does the same with far more settings.
- Take: it merges only after passing checks, only when the branch is up to date with the main branch, and one per target branch per run. Without tests it does not merge by itself unless you tell it to. [Automerge](https://docs.renovatebot.com/key-concepts/automerge/) (page). It can also wait until a new release is some days old. [Minimum release age](https://docs.renovatebot.com/key-concepts/minimum-release-age/) (search)
- Avoid: a settings file nobody can read. Trippy has one list of rules in plain words.

**Snyk** finds known holes and opens pull requests for them.
- Take: a written fix is scanned again before a person sees it. [Pull request experience](https://docs.snyk.io/scan-fix-and-prevent/prevent/pull-request-checks/pull-request-experience) (search, its own word)
- Avoid: two parts of the same product opening pull requests for the same hole, which its own page warns about. [Remediation agent](https://docs.snyk.io/scan-fix-and-prevent/fix/remediation-agent) (search)

## Agents that write the fix

**GitHub Copilot cloud agent** (it was called the coding agent) works on an issue and opens a pull request.
- Take: only people with write access can start it, other people's comments never reach it, hidden text such as HTML comments is taken out first, it can push to one branch only, and it scans its own work for secrets and bad packages. [Risks and mitigations](https://docs.github.com/en/copilot/concepts/agents/cloud-agent/risks-and-mitigations) (page)
- Avoid: tests that do not start until someone presses a button. It is safe, and it makes a person the slow part.

**Copilot Autofix** suggests fixes for security scan results.
- Take: it says plainly that it will not have a fix for every result, and that checking is up to you. [Responsible use](https://docs.github.com/en/enterprise-cloud@latest/code-security/responsible-use/responsible-use-autofix-code-scanning) (search)
- Avoid: nothing here for Trippy beyond that. It only covers scan results.

**Google Jules** works in the cloud and shows a plan first.
- Take: a second reader that also reads plans, screenshots of front-end work, a memory per project you can switch off, and fixing the failing checks on its own pull requests. [Changelog](https://jules.google/docs/changelog) (page)
- Avoid: stopping at its own work. Its suggested tasks cover [five repositories at most](https://jules.google/docs/suggested-tasks/) (search).

**Devin** is sold as a software engineer.
- Take: the company says it does best on clear tasks with a result you can check, and badly when the task is vague or changes on the way. It also says 67% of its pull requests were merged in 2025, up from 34%. [Performance review](https://cognition.com/blog/devin-annual-performance-review-2025) (page, its own word, no count given)
- Avoid: not knowing when it will fail. An outside team tried 20 tasks in January 2025: 14 failed, 3 worked, 3 were unclear, and they could not tell beforehand which was which. [A month with Devin](https://www.answer.ai/posts/2025-01-08-devin) (search; an old version, a small test)

**Claude Code auto-fix** watches a pull request in the cloud, fixes failing checks and answers review comments. This is the closest thing to Trippy's Tests page and it comes from the company whose plan Trippy uses.
- Take: when a comment could mean two things, it asks before it acts.
- What it leaves open: it needs Anthropic's GitHub App on each project, you turn it on per pull request, and it cannot react by itself when the main branch moves and causes a conflict. [Auto-fix pull requests](https://code.claude.com/docs/en/claude-code-on-the-web#auto-fix-pull-requests) (page)

**OpenHands** is open source and starts from a label on an issue.
- Take: the label `fix-me` as the button. [Its resolver](https://pypi.org/project/openhands-resolver/0.2.7) (page, an older version)
- Avoid: pushing a branch and a comment for every failed try, which that version did. A failed try belongs in the app, not on GitHub.

**SWE-agent** came out of research. Its makers now tell people to use the much smaller [mini-swe-agent](https://github.com/SWE-agent/mini-swe-agent) (search).
- Take: a small, plain engine kept pace with a big one. Trippy's `Engine` and `Fixer` should stay small.

**Sweep** turned issues into pull requests in 2023, then moved to an assistant inside an editor. Its founders wrote that the junior developer they set out to build was many years away. [Their launch note](https://ycombinator.com/launches/N2H-sweep-jetbrains-ai-coding-assistant) (search)
- Take: the same idea can be too early. What changed is the models, so every version has to be proved on real issues and not on hope.

**Aider** is a command line tool, and what `fix.yml` uses today.
- Take: after each edit it runs the linter, and the tests if you ask, and hands the errors back to the model. [Linting and testing](https://aider.chat/docs/usage/lint-test.html) (search)
- Avoid: asking the person to keep a list of files.

## Readers

**CodeRabbit** comments on pull requests.
- Take: it learns from the replies it gets.
- Avoid: talking too much. In a study of 31,073 comments with an answer, developers accepted 36.4% and rejected 56.3%, mostly because the comment was wrong, doubled, off the subject or against what they wanted. [Study](https://arxiv.org/abs/2607.03316) (page)

**Graphite** is for pull requests that build on each other. Cursor announced it was buying it in December 2025. [Report](https://tessl.io/blog/cursor-acquires-graphite-to-bridge-code-creation-and-review/) (page)
- Take: changes that depend on each other land in order.
- Avoid: making people learn a new way to work. It is made for teams.

## Merge lines and unsteady tests

**Mergify** tests several pull requests at once and merges them together.
- Take: when a group fails it is split until the one at fault is found, the rest still merge, and there is a limit on the rounds. Groups only pay when most pull requests pass. [Batches](https://docs.mergify.com/merge-queue/batches) (page). `Together.swift` already works this way.
- It also sells a quick check before the full one, so a cheap mistake never reaches the long run. [Product page](https://mergify.com/products) (search, its own word)
- GitHub's own merge line is offered for repositories that belong to [an organization](https://docs.github.com/en/pull-requests/how-tos/merge-and-close-pull-requests/merging-a-pull-request-with-a-merge-queue) (search), so a personal account needs Trippy's.

**Trunk** and **BuildPulse** find tests that fail for no reason.
- Take: Trunk's plainest rule. Failed, then passed, on the same commit, means unsteady. Failing all the time means broken, and broken is a different word. [Detection](https://docs.trunk.io/flaky-tests/detection) (page). BuildPulse also compares results on the same code. [Comparison by Harness](https://www.harness.io/blog/flaky-test-tooling-landscape-2026) (search)
- Avoid: putting a test aside and forgetting it. Trunk's quarantine never takes [a broken test](https://docs.trunk.io/flaky-tests/quarantining) (search). Trippy should not put any test aside; it should fix it.

## Finding problems

**Sentry Seer** goes from a crash to a pull request.
- Take: it scores how likely code can fix a problem, and only goes on by itself with a good score and ten or more events. [Autofix](https://docs.sentry.io/product/ai-in-sentry/seer/autofix) (search). From January 2027 it stops early and says why when it is not sure. [Notice](https://sentry.io/changelog/seer-autofix-webhook-api-changes) (search)
- Avoid: needing its code inside every app. Apple already collects crashes.

## The same change in many projects

**OpenRewrite** and **Moderne** change code by recipe, not by model.
- Take: one tested recipe gives the same result in every project, and it understands the code instead of the text. [Lossless semantic trees](https://docs.moderne.io/user-documentation/recipes/authoring-recipes/concepts/lossless-semantic-trees) (search, its own word)
- Avoid: writing the recipe first for something you do twice. Useful once the same fix has gone to many projects.

## App stores

**fastlane** has `precheck`, which reads a listing for things Apple is known to turn down before it is sent. [precheck](https://docs.fastlane.tools/actions/precheck/) (search)
- Take: check before, not after.
- Avoid: warnings nobody reads. `deliver` [only warns by default](https://docs.fastlane.tools/actions/deliver/) (page).

**Runway** runs releases for teams and can [pause a rollout](https://runway.team/automations/halt-unstable-phased-rollouts) by itself when crashes go up (search, its own word). Its site says it is joining Guardsquare.
- Take: stopping a bad release matters as much as sending a good one.

**Helm** is a Mac and iPhone app for App Store Connect: listings, pictures, TestFlight, reviews, purchases, a launch checklist, a command line tool. Its Pro plan translates listings with your own key, and it can turn tester feedback into GitHub issues. [Features](https://helm-app.com/features/) (page)
- Take: feedback becomes an issue with one press.
- What it leaves open: it does not claim to fix the code behind a rejection. That is where Trippy starts.

## Studies and rules that matter here

- **Passing tests is not the same as good.** Four maintainers read 296 patches written by AI that had passed the test suite, and would have turned down about half. [METR](https://metr.org/notes/2026-03-10-many-swe-bench-passing-prs-would-not-be-merged-into-main/) (search)
- **Why agents' pull requests fail.** In 33,000 of them, the ones not merged were larger, touched more files and often failed the project's checks. Reading 600 by hand found no reviewer, doubles and features nobody wanted. [Where agents fail](https://arxiv.org/abs/2601.15195) (page). For fixes, failing tests and "someone else fixed it already" came out on top. [Fix pull requests](https://arxiv.org/abs/2602.00164) (page)
- **Issue text can be an attack.** In February 2026 a researcher showed that one issue title could take over the Cline project's release line, because the agent that read it had a shell. [Snyk's account](https://snyk.io/blog/cline-supply-chain-attack-prompt-injection-github-actions) (search). A later test found every AI provider open to at least one serious attack, and the worst came from settings files in changes nobody had merged. [GitInject](https://arxiv.org/abs/2606.09935) (page)
- **Five Macs.** GitHub runs at most five Mac jobs at a time on the Free, Pro and Team plans. Support can raise it on request. [Limits](https://docs.github.com/en/actions/reference/limits) (page)
- **Two virtual Macs.** Apple allows two at once on one Mac. [Explained here](https://eclecticlight.co/2026/04/29/virtualisation-on-apple-silicon-macs-is-different/) (search). Apple's staff call the simpler `sandbox-exec` [deprecated](https://developer.apple.com/forums/thread/661939), though it still works (search).
- **Claude plans.** Today `claude -p` counts against the normal plan limits. A change that would have moved it to a separate monthly credit was announced for June 2026 and paused. [Support page](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan) (page)
- **Claude inside other products.** Anthropic lets a person sign in to the unchanged Claude Code with their own plan, also where another product runs it. A product that runs it has to accept the commercial terms, and may not offer the Claude sign-in itself, keep the sign-in, or pay for its users' Claude. [Legal and compliance](https://code.claude.com/docs/en/legal-and-compliance) (page)
- **Apple's most common no.** Apple says over 40% of unresolved problems are guideline 2.1: crashes, placeholders, missing information. [App Review](https://developer.apple.com/distribute/app-review) (search). An app with accounts needs a working demo account or demo mode. [Before submitting](https://developer.apple.com/help/app-review/before-submitting-for-review/complete-review) (search)
- **Apple can tell you.** App Store Connect sends a message to an address of yours when a version changes state. [Webhook events](https://developer.apple.com/documentation/appstoreconnectapi/webhook-events) (search). It also lists [crashes that testers send in](https://developer.apple.com/documentation/appstoreconnectapi/beta-feedback-crash-submissions) (search).
- **Taking a site back.** Cloudflare can put back any of the last 100 versions of a Worker, but not the data it wrote. [Rollbacks](https://developers.cloudflare.com/workers/configuration/versions-and-deployments/rollbacks/) (page)

## The lessons that shape the roadmap

1. **Writing is not the slow part.** In Trippy's own records on 2026-12-22 the median fix took 47 seconds. Of 343 open issues, 139 were parked for a person and 61 fixes were written and waiting to be sent. So asking well and waiting less come before writing more. (2.7, 2.10)
2. **Passing tests is not enough.** Half of what passes would still be turned down. Keep the last reader, watch for weakened tests, and ask a fix to prove itself. (2.5, 6, 200)
3. **Noise is what makes people switch a tool off.** Ask once, group what belongs together, and stay quiet when there is nothing to decide. (2.7, 9, 15)
4. **Say when you are not sure, and stop.** People forgive "I need to know this" and not a confident wrong answer. (2.7, 2.8)
5. **Everything a stranger can write is a possible attack.** Issue text, reviews, logs, settings files. No shell, no hidden text, and Trippy filing something under your name does not make a stranger's words yours. (2.5, 9, 10)
6. **Small, single and wanted.** Big changes and doubles are what gets closed. One issue, the smallest fix, and look first whether someone is on it. (kept at every number)
7. **Undo is half of doing.** If main goes red or a page breaks after a merge, taking it back comes first and the better fix second. (3, 5)
8. **Macs are scarce for everyone on a personal account.** Test together, catch cheap mistakes before the line, and never spend a Mac on what cannot pass. (2.10, 4, 6)
9. **Do not hang on one company's rules.** What a Claude plan covers was changed and changed back within one year. The API key has to work just as well, and other models later. (10, 40)
10. **The big ones fix one pull request at a time. Trippy looks after a whole account.** Red tests whoever wrote them, old conflicts, and what Apple turned down. That is the part to be best at. (3, 9, 10)
