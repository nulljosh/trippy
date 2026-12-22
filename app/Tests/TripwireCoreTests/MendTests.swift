import XCTest
@testable import TripwireCore

/// Pull requests that can't merge yet: read why, correct them, or start a dropped check again.
@MainActor final class MendTests: XCTestCase {
    let pr = URL(string: "https://github.com/a/b/pull/9")!
    var was: [Double] = []
    override func setUp() async throws { URLProtocol.registerClass(FakeGitHub.self); FakeGitHub.asked = []; was = GitHub.waits; GitHub.waits = [0, 0, 0] }
    override func tearDown() async throws { URLProtocol.unregisterClass(FakeGitHub.self); GitHub.waits = was }

    /// A run for each entry: its status, its conclusion, and the conclusion of its one job.
    func runs(_ all: [(String, String?, String?)], branch: String = "tripwire/issue-1-abc", from: String = "a/b", sha: String = "s1") {
        FakeGitHub.reply = { r, _ in
            let p = r.url!.path
            if p.hasSuffix("/actions/runs") { return .init(body: ["workflow_runs": all.enumerated().map { ["id": $0 + 1, "status": $1.0, "conclusion": $1.1 as Any? ?? NSNull()] as [String: Any] }]) }
            if p.hasSuffix("/jobs"), let n = Int(p.split(separator: "/").dropLast().last ?? "") { return .init(body: ["jobs": [["id": n * 10, "name": "test", "conclusion": all[n - 1].2 as Any? ?? NSNull()] as [String: Any]]]) }
            if p.hasSuffix("/logs") { return .init(body: ["VERSION is still 1.0"]) }
            if p.hasSuffix("/pulls/9") { return .init(body: ["head": ["ref": branch, "sha": sha, "repo": ["full_name": from]] as [String: Any]]) }
            return .init()
        }
    }

    func testWhyAChecksAreRed() async throws {
        let g = GitHub(token: "x")
        runs([("completed", "success", "success"), ("completed", "failure", "failure"), ("in_progress", nil, nil)])
        guard case .broke(let log) = try await g.red("a/b", sha: "s1") else { return XCTFail("a failed job is broken, even while others run") }
        XCTAssertTrue(log.contains("VERSION is still 1.0"))
        runs([("completed", "success", "success"), ("completed", "failure", "cancelled")])   // what a job no machine picked up looks like
        let dropped = try await g.red("a/b", sha: "s1"); XCTAssertEqual(dropped, .dropped([2]))
        runs([("completed", "cancelled", "cancelled"), ("queued", nil, nil)])
        let waiting = try await g.red("a/b", sha: "s1"); XCTAssertEqual(waiting, .waiting, "nothing is started again while something still runs")
    }

    /// The same Mac passed an hour earlier: its simulator list was empty, so the test starts again and no code is touched.
    func testAMacWithNoSimulatorsYetIsNotABrokenFix() {
        let empty = """
        ===== job: pro
        xcodebuild: error: Unable to find a device matching the provided destination specifier:
        { platform:iOS Simulator, OS:26.2, name:iPhone 17 Pro Max }
        { platform:macOS, arch:arm64, id:3656b0557cf2452e6f238e22149f6b86a8f46b10, name:My Mac }
        { platform:iOS Simulator, id:dvtdevice-DVTiOSDeviceSimulatorPlaceholder-iphonesimulator:placeholder, name:Any iOS Simulator Device }

        """
        XCTAssertTrue(GitHub.unlucky(empty))
        XCTAssertFalse(GitHub.unlucky(empty + "{ platform:iOS Simulator, arch:arm64, id:9C3B2A10-1111-2222-3333-444455556666, OS:26.4.1, name:iPhone 17 }"), "it has simulators, just not that one")
        XCTAssertFalse(GitHub.unlucky(empty + "===== job: test\nVERSION is still 1.0\n"), "another job really failed")
        XCTAssertFalse(GitHub.unlucky(""))
    }

    func testTheCommitIsReadWithTheStatus() throws {
        let s = try GitHub.parseStatus(Data("""
        {"data":{"repository":{"pullRequest":{"state":"OPEN","mergeable":"MERGEABLE","isDraft":true,"headRefOid":"abc","commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"FAILURE"}}}]}}}}}
        """.utf8))
        XCTAssertEqual(s.sha, "abc"); XCTAssertEqual(s.checks, .failed); XCTAssertTrue(s.draft)
        var ok = PullStatus(state: "OPEN", checks: .passed, mergeable: "MERGEABLE"); XCTAssertTrue(ok.tested)
        ok.draft = true; XCTAssertFalse(ok.tested, "a draft never merges by itself"); XCTAssertFalse(ok.canMerge)
    }

    func testOnlyItsOwnBranchIsPushedToAgain() {
        let i = CoreTests().issue(12)
        XCTAssertTrue(Fixer.ours("tripwire/issue-12-x1", i.repo, i))
        for (b, r) in [("main", i.repo), ("tripwire/issue-1-x", i.repo), ("tripwire/issue-123-x", i.repo), ("tripwire/issue-12-x1", "someone/fork")] { XCTAssertFalse(Fixer.ours(b, r, i), b) }
    }

    func board(_ i: Issue) -> Board {
        let b = Board(store: nil); b.issues = [i]; b.github = GitHub(token: "x"); b.me = .init(login: "you", id: 1)
        b.set(i) { $0.stage = .pr; $0.pr = self.pr }; return b
    }
    func red(_ sha: String = "s1") -> PullStatus { var s = PullStatus(state: "OPEN", checks: .failed, mergeable: "MERGEABLE"); s.sha = sha; return s }
    var reruns: Int { FakeGitHub.asked.filter { $0.path.hasSuffix("/rerun-failed-jobs") }.count }

    func testADroppedCheckIsStartedAgainThreeTimesAtMost() async {
        let i = CoreTests().issue(1), b = board(i), e = Engine(kind: .claude, model: EngineKind.auto); runs([("completed", "failure", "cancelled")])
        for n in 0..<5 { await b.mend(i, pr, red(), engine: e, now: Date().addingTimeInterval(Double(n) * 700)) }
        XCTAssertEqual(reruns, 3); XCTAssertNil(b.record(i).mended); XCTAssertTrue(b.singles.isEmpty)
        b.looked = [:]; b.set(i) { $0.reran = nil }
        await b.mend(i, pr, red(), engine: e); await b.mend(i, pr, red(), engine: e)
        XCTAssertEqual(reruns, 4, "looked into once in ten minutes, not every minute")
    }

    func testWhatIsLeftAlone() async {
        let i = CoreTests().issue(1), e = Engine(kind: .claude, model: EngineKind.auto); runs([("completed", "failure", "failure")], branch: "joshuas-own-branch")
        let b = board(i); await b.mend(i, pr, red(), engine: e)
        XCTAssertTrue(b.singles.isEmpty, "a branch someone else named is never pushed to")
        runs([("completed", "failure", "failure")], sha: "newer"); b.looked = [:]; await b.mend(i, pr, red(), engine: e)
        XCTAssertTrue(b.singles.isEmpty, "someone pushed since")
        runs([("completed", "failure", "failure")]); b.looked = [:]; b.set(i) { $0.mended = Board.mends }; FakeGitHub.asked = []
        await b.mend(i, pr, red(), engine: e)
        XCTAssertTrue(FakeGitHub.asked.isEmpty && b.singles.isEmpty, "after three goes it waits for a person")
        let stranger = CoreTests().issue(1, association: "NONE"), c = board(stranger); await c.mend(stranger, pr, red(), engine: e)
        XCTAssertTrue(FakeGitHub.asked.isEmpty && c.singles.isEmpty)
    }

    func testAPartSaysSoInItsTitle() {
        let i = CoreTests().issue(1, "Landing page refresh")
        XCTAssertEqual(Fixer.title(i), "Fix: Landing page refresh"); XCTAssertEqual(Fixer.title(i, part: true), "Part of: Landing page refresh")
        XCTAssertTrue(Brief.done(i, why: "x").contains("named after the issue")); XCTAssertTrue(Brief.review(i, diff: "", checks: []).contains("something the product sells")); XCTAssertTrue(Brief.review(i, diff: "", checks: []).contains("trading with real money"))
    }

    func testWhatTheModelIsTold() {
        let i = CoreTests().issue(1), log = Brief.mend(i, diff: "+x", log: "VERSION is still 1.0", objection: nil), no = Brief.mend(i, diff: "+x", log: nil, objection: "The HTML is malformed")
        XCTAssertTrue(log.contains("VERSION is still 1.0") && log.contains(Brief.rules) && !log.contains("<objection>"))
        XCTAssertTrue(no.contains("The HTML is malformed") && no.contains("has to approve") && !no.contains("<failing_checks>"))
    }

    /// Seven issues were fixed twice, because their first fixes had been sent together in one pull request.
    func testAnIssueWithAnOpenPullRequestIsNotFixedAgain() async throws {
        let i = Issue(repo: "a/b", number: 1, title: "t", body: "", author: "a", updated: Date())
        func answer(_ all: [(String, Bool, String)]) {
            FakeGitHub.reply = { _, _ in .init(body: ["data": ["repository": ["issue": ["closedByPullRequestsReferences": ["nodes": all.map { ["state": $0.0, "isCrossRepository": $0.1, "url": $0.2] as [String: Any] }]]]]]) }
        }
        let g = GitHub(token: "x")
        answer([("OPEN", false, "https://github.com/a/b/pull/9")]); let there = try await g.fixing(i); XCTAssertEqual(there, pr)
        answer([("CLOSED", false, "https://github.com/a/b/pull/9"), ("OPEN", true, "https://github.com/a/b/pull/8"), ("OPEN", false, "https://github.com/c/d/pull/7")])
        let none = try await g.fixing(i); XCTAssertNil(none, "closed ones, a stranger's copy and other projects do not count")
        answer([]); let empty = try await g.fixing(i); XCTAssertNil(empty)
    }
}
