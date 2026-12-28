import XCTest
@testable import TripwireCore

#if os(macOS)
/// The whole way from a green pull request to a merge nobody watches, and back again when it broke the main branch.
@MainActor final class JudgeTests: XCTestCase {
    let pr = URL(string: "https://github.com/a/b/pull/9")!, engine = Engine(kind: .claude, model: "haiku")

    /// GitHub, as far as a merge asks it anything.
    struct World {
        struct Run { var id = 1, event = "pull_request", attempts = [["test"]], step = "Run npm test", ended = "success" }   // for each attempt, the start of each of its jobs
        var runs = [Run()], sha = "s1", behind = 0, state = "OPEN", roll = "SUCCESS"
        var yaml = "jobs:\n  t:\n    steps:\n      - run: npm test\n      - name: Look\n        run: npm run lint\n"
        var files: [[String: Any]] = [["filename": "a.js", "status": "modified", "patch": "+x", "changes": 1]]
        var rerun = 201, update = 202
        var main: [[String: Any]] = [], before: [[String: Any]] = [], open: [[String: Any]] = []   // the main branch's runs after the merge and before it
    }

    override func setUp() async throws {
        let was = UserDefaults.standard.object(forKey: "autoMerge"); UserDefaults.standard.set(true, forKey: "autoMerge")
        addTeardownBlock { UserDefaults.standard.set(was, forKey: "autoMerge") }
        fakeGitHub()
    }

    func serve(_ w: World) {
        let key = w.runs.map { "\($0.id)\($0.attempts.count)" }.joined().hashValue & 0xffff
        GitHub.proofs.clear()
        FakeGitHub.reply = { r, body in
            let p = r.url!.path, q = r.url!.query ?? "", m = r.httpMethod
            if p == "/graphql" {
                if (body["query"] as? String ?? "").hasPrefix("mutation") { return .init(body: ["data": ["revertPullRequest": ["revertPullRequest": ["url": "https://github.com/a/b/pull/10"]]]]) }
                let check: [String: Any] = ["databaseId": key, "name": "test", "conclusion": "SUCCESS", "checkSuite": ["app": ["slug": "github-actions"]]]
                return .init(body: ["data": ["repository": ["pullRequest": ["state": w.state, "mergeable": "MERGEABLE", "isDraft": false, "headRefOid": w.sha, "commits": ["nodes": [["commit": ["statusCheckRollup": ["state": w.roll, "contexts": ["nodes": [check]]]]]]]] as [String: Any]]]])
            }
            if p.hasSuffix("/rerun") { return .init(code: w.rerun, body: ["message": "This workflow run cannot be retried"]) }
            if p.hasSuffix("/update-branch") { return .init(code: w.update, body: ["message": "no"]) }
            if p.hasSuffix("/merge") { return .init(body: ["sha": "m1", "merged": true]) }
            if p.hasSuffix("/files") { return .init(body: w.files) }
            if p.hasSuffix("/pulls/9") { return .init(body: ["head": ["sha": w.sha, "ref": "tripwire/issue-1-x", "repo": ["full_name": "a/b"]], "body": "Fixes #1", "node_id": "PR_1", "title": "Fix: T"] as [String: Any]) }
            if p.hasSuffix("/pulls") { return .init(body: w.open) }
            if p.hasSuffix("/check-runs") { return .init(body: ["check_runs": [["name": "test", "conclusion": "success"]]]) }
            if p.contains("/compare/") { return .init(body: ["behind_by": w.behind]) }
            if p.contains("/contents/") { return .init(body: ["content": Data(w.yaml.utf8).base64EncodedString()]) }
            if p.contains("/workflows/7/runs") { return .init(body: ["workflow_runs": w.before]) }
            if p.hasSuffix("/actions/runs") {
                if q.contains("head_sha=m1") { return .init(body: ["workflow_runs": w.main]) }
                return .init(body: ["workflow_runs": w.runs.map { ["id": $0.id, "path": ".github/workflows/t.yml", "event": $0.event, "status": "completed", "conclusion": "success", "run_attempt": $0.attempts.count] as [String: Any] }])
            }
            if p.contains("/attempts/"), let run = w.runs.first(where: { p.contains("/runs/\($0.id)/") }), let n = Int(p.split(separator: "/").dropLast().last!) {
                return .init(body: ["jobs": run.attempts[n - 1].enumerated().map { ["name": "job \($0)", "conclusion": "success", "started_at": $1, "steps": [["name": "Set up job", "conclusion": "success"], ["name": run.step, "conclusion": run.ended]]] as [String: Any] }])
            }
            if p.hasSuffix("/jobs") { return .init(body: ["jobs": [["id": 5, "name": "test", "conclusion": "failure"]]]) }
            if p.hasSuffix("/logs") { return .init(body: ["it broke"]) }
            if p == "/repos/a/b" { return .init(body: ["default_branch": "main"]) }
            return .init(body: m == "GET" ? [:] : ["ok": true])
        }
    }
    func asked(_ end: String) -> Int { FakeGitHub.asked.filter { $0.path.hasSuffix(end) }.count }

    /// `says` is what the last reader answers.
    func board(_ says: String = "MERGE", _ n: Int = 1) -> Board {
        let b = Board(store: nil); b.github = GitHub(token: "x"); b.me = .init(login: "you", id: 1); b.session = .signedIn; b.engineNow = { [engine] in engine }
        for k in 1...n { let i = issue(k); b.issues.append(i); b.set(i) { $0.stage = .pr; $0.pr = self.pr; $0.ours = true; $0.shared = n > 1 ? true : nil } }
        b.answers = { [weak b] p in b?.heard.append(p); return says }
        return b
    }
    func status(_ b: Board) async throws -> PullStatus { try await b.github!.status(pr) }
    var twice: World.Run { .init(attempts: [["10:00"], ["11:00"]]) }

    // MARK: what a test is

    func testAGreenJobIsOnlyATestWhenAStepRanThem() async throws {
        let b = board(); var w = World(); serve(w)
        var s = try await status(b); XCTAssertTrue(s.tested); XCTAssertEqual(s.passes, 1); XCTAssertEqual(s.again, [1])
        w.runs[0].step = "Look"; serve(w); s = try await status(b); XCTAssertFalse(s.tested, "a green lint job"); XCTAssertTrue(s.canMerge, "a person still can"); XCTAssertEqual(s.words, "No tests ran on this")
        w = World(); w.runs[0].ended = "skipped"; serve(w); s = try await status(b); XCTAssertFalse(s.tested, "the job is green, but its tests were skipped")
        w = World(); w.yaml = "jobs:\n  test:\n    name: Tests\n    steps:\n      - run: npm test || true\n"; serve(w); s = try await status(b); XCTAssertFalse(s.tested)
        w = World(); w.runs[0].event = "pull_request_target"; serve(w); s = try await status(b); XCTAssertFalse(s.tested, "that one tests the main branch, not this change")
    }

    func testTwoPassesAreTwoRunsAndNotTwoLooks() async throws {
        let b = board(); var w = World(); w.runs = [twice]; serve(w)
        var s = try await status(b); XCTAssertEqual(s.passes, 2); XCTAssertEqual(s.again, [])
        w.runs = [.init(attempts: [["10:00"], ["10:00"]])]; serve(w); s = try await status(b); XCTAssertEqual(s.passes, 1, "only another job ran again, this one is the same run listed twice")
        w.runs = [.init(attempts: [["10:00"]]), .init(id: 2, event: "push", attempts: [["10:01"]])]; serve(w); s = try await status(b); XCTAssertEqual(s.passes, 2, "a push and a pull request each ran it")
        w.runs = [.init(attempts: [["10:00", "10:00"], ["11:00", "10:00"]])]; serve(w); s = try await status(b); XCTAssertEqual(s.passes, 1, "the test job with the fewest passes counts")
        let n = FakeGitHub.asked.count; _ = try await status(b); XCTAssertEqual(FakeGitHub.asked.count, n + 1, "nothing ran since, so the runs are not read again")
    }

    // MARK: the rules

    func testItIsTestedTwiceBeforeItMerges() async throws {
        let b = board(), i = b.issues[0]; serve(World())
        await b.settle([i], pr, engine: engine)
        XCTAssertNil(b.trouble); XCTAssertEqual(asked("/merge"), 0, "once is not enough"); XCTAssertEqual(asked("/actions/runs/1/rerun"), 1); XCTAssertEqual(b.pulls[i.id]?.checks ?? .running, .running)
        var w = World(); w.runs = [twice]; serve(w); await b.settle([i], pr, engine: engine)
        XCTAssertEqual(b.stage(i), .merged); XCTAssertEqual(b.heard.count, 1, "read once"); XCTAssertEqual(asked("/rerun"), 1)
        XCTAssertEqual(FakeGitHub.asked.last { $0.path.hasSuffix("/merge") }?.body["sha"] as? String, "s1", "exactly the commit that was tested"); XCTAssertEqual(b.record(i).landing?.sha, "m1")
    }

    func testAProjectThatCanNotRunThemAgainIsLeftForAPerson() async throws {
        let b = board(), i = b.issues[0]; var w = World(); w.rerun = 403; serve(w)
        await b.settle([i], pr, engine: engine)
        XCTAssertTrue(b.record(i).stays); XCTAssertTrue(b.record(i).note.contains("could not be run a second time"), b.record(i).note); XCTAssertEqual(asked("/merge"), 0)
        let n = FakeGitHub.asked.count; await b.settle([i], pr, engine: engine); XCTAssertEqual(FakeGitHub.asked.count, n, "and that is the end of it")
        // It said yes, and then nothing came.
        let c = board(); serve(World()); await c.settle([i], pr, engine: engine); c.set(i) { $0.twice?.at = Date() - 100 }
        await c.settle([i], pr, engine: engine); XCTAssertFalse(c.record(i).stays); XCTAssertEqual(asked("/runs/1/rerun"), 2, "asked once for each board")
        c.set(i) { $0.twice?.at = Date() - Board.patience }; await c.settle([i], pr, engine: engine)
        XCTAssertTrue(c.record(i).note.contains("did not run them a second time"), c.record(i).note)
    }

    func testOnlyOnTopOfTheNewestMainBranch() async throws {
        let b = board(), i = b.issues[0]; var w = World(); w.runs = [twice]; w.behind = 3; serve(w)
        b.pulls[i.id] = try await status(b); await b.settle([i], pr, engine: engine)
        XCTAssertEqual(asked("/merge"), 0); XCTAssertEqual(asked("/update-branch"), 1); XCTAssertEqual(FakeGitHub.asked.last?.body["expected_head_sha"] as? String, "s1"); XCTAssertEqual(b.heard, [], "it is read when it is up to date"); XCTAssertEqual(b.pulls[i.id]?.checks, .running)
        b.set(i) { $0.caught = Board.catches }; await b.settle([i], pr, engine: engine); XCTAssertTrue(b.record(i).stays, "not for ever"); XCTAssertEqual(asked("/update-branch"), 1)
        let c = board("MERGE", 2), first = c.issues[0], other = c.issues[1]; c.pulls[other.id] = PullStatus(checks: .running); c.set(other) { $0.pr = URL(string: "https://github.com/a/b/pull/8"); $0.shared = nil }
        c.pulls[i.id] = try await status(c); await c.settle([first], pr, engine: engine); XCTAssertEqual(asked("/update-branch"), 1, "one at a time in a project")
        let n = FakeGitHub.asked.count; await c.settle([first], pr, engine: engine); XCTAssertEqual(FakeGitHub.asked.count, n)
        w.update = 422; serve(w); let d = board(); await d.settle([i], pr, engine: engine); XCTAssertTrue(d.record(i).note.contains("behind the main branch"), d.record(i).note)
    }

    func testAChangeThatTakesAwayTestsIsHeldUnread() async throws {
        let b = board(), i = b.issues[0]; var w = World(); w.runs = [twice]
        w.files.append(["filename": "test/a.test.js", "status": "modified", "patch": "-it('adds up', () => {", "changes": 1]); serve(w)
        await b.settle([i], pr, engine: engine)
        XCTAssertEqual(asked("/merge"), 0); XCTAssertTrue(b.record(i).stays); XCTAssertTrue(b.record(i).note.contains("adds up"), b.record(i).note); XCTAssertEqual(b.heard, [])
    }

    // MARK: what may be corrected

    func testWhatOnlyTheOwnerCanSettleStaysHeld() async throws {
        for says in ["HOLD: it changes a price", "no idea", "FIX: a typo\nHOLD: it changes a price"] {
            let b = board(says), i = b.issues[0]; var w = World(); w.runs = [twice]; serve(w); await b.settle([i], pr, engine: engine)
            XCTAssertTrue(b.record(i).stays, says); XCTAssertEqual(b.record(i).reviewed, "s1")
            for roll in ["SUCCESS", "FAILURE"] {   // also when a test turns red after that
                w.roll = roll; w.sha = "s2"; serve(w); b.looked = [:]; b.green[i.id] = .distantPast; await b.checkPulls()
                XCTAssertTrue(b.singles.isEmpty, "\(says) \(roll)"); XCTAssertTrue(b.record(i).stays); XCTAssertNil(b.record(i).mended)
            }
            await b.mend(i, pr, PullStatus(checks: .failed, sha: "s2"), engine: engine); XCTAssertTrue(b.singles.isEmpty)
        }
    }

    func testAMistakeIsCorrectedAndTheCountStays() async throws {
        let b = board("FIX: the link is dead"), i = b.issues[0]; var w = World(); w.runs = [twice]; serve(w); await b.settle([i], pr, engine: engine)
        XCTAssertEqual(b.record(i).held, "the link is dead"); XCTAssertFalse(b.record(i).stays); XCTAssertEqual(asked("/merge"), 0)
        await b.mend(i, pr, try await status(b), engine: engine); XCTAssertNotNil(b.singles[i.id], "this one is corrected")
        b.singles[i.id]?.cancel(); await b.singles[i.id]?.value
        b.set(i) { $0.mended = Board.mends }; b.looked = [:]; await b.mend(i, pr, try await status(b), engine: engine); XCTAssertNil(b.singles[i.id], "three goes and no more"); XCTAssertEqual(b.record(i).mended, 3)
    }

    func testSeveralTogetherFollowTheSameRules() async throws {
        let b = board("MERGE", 2); var w = World(); serve(w); b.green[b.issues[0].id] = .distantPast
        await b.tend(b.issues, pr, try await status(b), engine: engine); XCTAssertEqual(asked("/merge"), 0); XCTAssertEqual(asked("/rerun"), 1)
        w.runs = [twice]; serve(w); b.green[b.issues[0].id] = .distantPast; await b.tend(b.issues, pr, try await status(b), engine: engine)
        XCTAssertEqual(b.issues.map { b.stage($0) }, [.merged, .merged]); XCTAssertEqual(b.issues.map { b.record($0).landing?.sha }, ["m1", "m1"]); XCTAssertEqual(b.heard.count, 1)
        let c = board("MERGE", 2); w = World(); w.rerun = 403; serve(w); c.green[c.issues[0].id] = .distantPast; await c.tend(c.issues, pr, try await status(c), engine: engine)
        XCTAssertEqual(c.issues.map { c.record($0).stays }, [true, true]); XCTAssertEqual(c.together(pr).count, 2, "nothing is wrong with them, so they stay together")
    }

    // MARK: Merge N

    func testTheButtonLeavesOutWhatIsHeldOrNotTested() async throws {
        let b = board("MERGE", 4); serve(World()); UserDefaults.standard.set(false, forKey: "autoMerge")
        let good = PullStatus(checks: .passed, sha: "s1", mergeable: "MERGEABLE"), all = b.issues
        for i in all { b.set(i) { $0.shared = nil }; b.pulls[i.id] = good }
        b.set(all[1]) { $0.held = "it changes a price" }; b.pulls[all[2].id]?.checks = .none; b.set(all[3]) { $0.ours = nil }
        XCTAssertEqual(b.mergeable, 1); XCTAssertEqual(b.leftOut, 3); XCTAssertEqual(b.leftOutWords, "3 left out: held, not tested or not Trippy's")
        await b.mergeAll(); XCTAssertEqual(all.map { b.stage($0) }, [.merged, .pr, .pr, .pr]); XCTAssertEqual(asked("/merge"), 1)
        XCTAssertEqual(FakeGitHub.asked.last { $0.path.hasSuffix("/merge") }?.body["sha"] as? String, "s1")
        var w = World(); w.runs = []; serve(w); await b.merge(all[2]); XCTAssertEqual(b.stage(all[2]), .merged, "one by hand still goes, tested or not")
        b.pulls[all[0].id] = good; b.set(all[0]) { $0.stage = .pr }; await b.mergeAll(); XCTAssertEqual(b.stage(all[0]), .pr, "it had tests when the button was drawn, and has none now")
    }

    func testTheButtonHoldsAChangeToAWorkflow() async throws {
        let b = board(), i = b.issues[0]; var w = World()
        w.files = [["filename": ".github/workflows/t.yml", "status": "modified", "patch": "+x", "changes": 1]]; serve(w)
        UserDefaults.standard.set(false, forKey: "autoMerge")
        b.pulls[i.id] = PullStatus(checks: .passed, sha: "s1", mergeable: "MERGEABLE")
        await b.mergeAll()
        XCTAssertEqual(asked("/merge"), 0); XCTAssertEqual(b.stage(i), .pr); XCTAssertTrue(b.record(i).held?.contains("CI workflow") == true)
    }

    // MARK: taking one back

    func landed() -> (Board, Issue) {
        let b = board(), i = b.issues[0]; b.set(i) { $0.stage = .merged; $0.landing = Landing(pr: self.pr, sha: "m1", at: Date()) }; b.issues = []   // it was closed, so it is off the list
        return (b, i)
    }
    func run(_ n: Int, _ end: String?) -> [String: Any] { ["id": n, "name": "Tests", "workflow_id": 7, "run_number": n, "event": "push", "status": end == nil ? "in_progress" : "completed", "conclusion": end as Any? ?? NSNull(), "head_branch": "main", "html_url": "https://github.com/a/b/actions/runs/\(n)"] }

    func testAMergeThatBreaksTheMainBranchIsTakenBack() async throws {
        let (b, i) = landed(); var w = World(); w.main = [run(5, "failure")]; w.before = [run(6, nil), run(5, "failure"), run(4, "success"), run(3, "failure")]; serve(w)
        await b.watchLanded()
        let r = b.record(i); XCTAssertEqual(r.stage, .pr); XCTAssertEqual(r.pr?.absoluteString, "https://github.com/a/b/pull/10"); XCTAssertEqual(r.undo, pr); XCTAssertNil(r.landing)
        XCTAssertTrue(r.note.contains("Tests went red on the main branch right after this fix was merged"), r.note); XCTAssertTrue(b.trouble?.contains("#10 takes it back") == true)
        XCTAssertEqual(FakeGitHub.asked.filter { $0.path == "/repos/a/b/issues/1" }.last?.body["state"] as? String, "open"); XCTAssertEqual(asked("/issues/1/comments"), 1)
        XCTAssertEqual(asked("/merge"), 0, "opened, not merged"); let n = FakeGitHub.asked.count; await b.watchLanded(now: Date() + 999); XCTAssertEqual(FakeGitHub.asked.count, n, "once")
    }

    func testOnlyWhatItBrokeIsBlamedOnIt() async throws {
        for (main, before, still) in [([run(5, "failure")], [run(4, "failure")], false), ([run(5, "failure")], [run(4, "cancelled"), run(3, "success")], false), ([run(5, "failure")], [], false),
                                      ([run(5, "success")], [run(4, "success")], false), ([run(5, nil)], [run(4, "success")], true), ([], [], true)] as [([[String: Any]], [[String: Any]], Bool)] {
            let (b, i) = landed(); var w = World(); w.main = main; w.before = before; serve(w); await b.watchLanded()
            XCTAssertEqual(b.stage(i), .merged, "\(main) \(before)"); XCTAssertEqual(b.record(i).landing != nil, still, "\(main) \(before)")
        }
        let (b, i) = landed(); serve(World()); await b.watchLanded(now: Date() + Board.patience + 1); XCTAssertNil(b.record(i).landing, "nothing runs on the main branch there")
    }

    func testTheSamePullRequestIsNotOpenedTwice() async throws {
        let (b, i) = landed(); var w = World(); w.main = [run(5, "failure")]; w.before = [run(4, "success")]; w.open = [["html_url": "https://github.com/a/b/pull/11", "body": "This takes back #9. x"]]; serve(w)
        await b.watchLanded(); XCTAssertEqual(b.record(i).pr?.lastPathComponent, "11"); XCTAssertFalse(FakeGitHub.asked.contains { ($0.body["query"] as? String ?? "").hasPrefix("mutation") })
    }

    func testTakingBackFollowsTheSameRules() async throws {
        func back(_ auto: Bool, _ w: World, _ says: String = "MERGE") async -> (Board, Issue) {
            UserDefaults.standard.set(auto, forKey: "autoMerge"); let b = board(says), i = b.issues[0]; b.set(i) { $0.undo = URL(string: "https://github.com/a/b/pull/8"); $0.note = "why" }; b.green[i.id] = .distantPast
            serve(w); await b.checkPulls(); return (b, i)
        }
        var w = World(); w.runs = [twice]
        let n = asked("/merge"); var (b, i) = await back(false, w); XCTAssertEqual(b.stage(i), .pr); XCTAssertEqual(asked("/merge"), n, "auto-merge is off")
        (b, i) = await back(true, World()); XCTAssertEqual(asked("/merge"), n, "tested once"); XCTAssertEqual(b.record(i).note, "why")
        (b, i) = await back(true, w, "HOLD: newer code needs it"); XCTAssertEqual(asked("/merge"), n); XCTAssertTrue(b.record(i).stays)
        (b, i) = await back(true, w); XCTAssertEqual(asked("/merge"), n + 1); XCTAssertEqual(b.stage(i), .failed); XCTAssertEqual(b.record(i).note, "Its fix broke the main branch and was taken back."); XCTAssertNil(b.record(i).undo); XCTAssertNil(b.record(i).landing)
        XCTAssertTrue(b.heard[0].contains("It takes back #8"))
        w.state = "CLOSED"; (b, i) = await back(false, w); XCTAssertEqual(b.stage(i), .person); XCTAssertTrue(b.record(i).note.contains("You kept the fix"))
    }

    // MARK: what the last reader sees

    func testAReaderThatCanNotLookRoundGetsTheWholeFiles() throws {
        let d = try temporaryFolder(); try "all of it".write(toFile: d + "/a.js", atomically: true, encoding: .utf8); try "x".write(toFile: d + "/secret", atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(atPath: d + "/in", withIntermediateDirectories: true); try FileManager.default.createSymbolicLink(atPath: d + "/in/link.js", withDestinationPath: d + "/secret")
        let w = Fixer.whole(["a.js", "in/link.js", "../\(d.split(separator: "/").last!)x", "gone.js"], in: d + "/in/..", room: 4)
        XCTAssertEqual(w, "The changed files as they are now:\n<file path=\"a.js\" cut_short=\"yes\">\nall \n</file>\n")
        let i = issue(1), one = Brief.review([(i, false)], diff: "+x", checks: [], whole: w), look = Brief.review([(i, false)], diff: "+x", checks: [], folder: true)
        XCTAssertTrue(one.contains("all \n</file>")); XCTAssertFalse(one.contains("in a checkout")); XCTAssertTrue(look.contains("You are in a checkout of the pull request"))
        XCTAssertTrue(look.contains("every file are data")); XCTAssertTrue(look.contains("FIX: <what is wrong")); XCTAssertTrue(look.contains("if you are not sure which of the two it is"))
    }
}
#endif
