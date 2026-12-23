import XCTest
@testable import TripwireCore

/// The Tests page: every project is on it, and Fix all goes on until nothing is failing.
@MainActor final class GreenTests: XCTestCase {
    func build(_ repo: String, _ s: Build.State, again: Bool = false, n: Int = 7) -> Build {
        var b = Build(repo: repo, name: "Tests", workflow: 1, run: n, number: n, state: s, at: Date(), url: URL(string: "https://github.com/\(repo)/actions/runs/\(n)")!); b.again = again; return b
    }
    func pull(_ repo: String = "a/b", _ n: Int = 9, conflicts: Bool = false, own: Bool = true) -> RedPull {
        RedPull(repo: repo, number: n, title: "T", url: URL(string: "https://github.com/\(repo)/pull/\(n)")!, sha: "s1", branch: "x", conflicts: conflicts, own: own)
    }
    func board() -> Board { let b = Board(store: nil); b.github = GitHub(token: "x"); b.me = .init(login: "a", id: 1); b.buildsRead = true; b.buildsAt = Date(); return b }

    func testEveryProjectIsOnThePageOnce() {
        let b = board(); b.everyRepo = ["a/none", "a/Good", "a/bad", "a/pr", "a/busy"]
        b.builds = [build("a/Good", .passed), build("a/bad", .failed), build("a/busy", .running), build("a/pr", .passed)]; b.redPulls = [pull("a/pr")]
        XCTAssertEqual(b.projects.map(\.name), ["bad", "busy", "Good", "none", "pr"])
        XCTAssertEqual(b.projects.map(\.pile), [.failing, .running, .passing, .none, .failing], "a red pull request makes a project fail too")
        XCTAssertEqual(b.projects.last?.what, "Pull request #9")
    }

    func testTheLoopEndsOnlyWhenNothingIsLeftToDoOrToWaitFor() {
        let b = board(); b.builds = [build("a/b", .passed)]
        XCTAssertEqual(b.verdict(), "Nothing is failing")
        b.buildsRead = false; XCTAssertNil(b.verdict(), "no answer from GitHub is not a pass"); b.buildsRead = true
        b.builds = [build("a/b", .running)]; XCTAssertEqual(b.verdict(), "Nothing is failing", "a run under way is not a failure")
        b.filed = [Board.mark(b.builds[0]): Date()]; XCTAssertNil(b.verdict(), "one Trippy started again has to come back first"); b.filed = [:]
        b.builds = [build("a/b", .stopped)]; XCTAssertNil(b.verdict())
        b.filed = [Board.mark(b.builds[0]): Date(timeIntervalSinceNow: -3600)]; XCTAssertEqual(b.verdict(), "What is left needs you", "stopped twice"); b.filed = [:]
        b.builds = [build("a/b", .failed, again: true)]; XCTAssertNil(b.verdict(), "a newer run may settle it")
        b.builds = [build("a/b", .failed)]
        let i = issue(3, "[tripwire] CI failing: Tests #7"); b.issues = [i]
        b.set(i) { $0.stage = .pr }; XCTAssertNil(b.verdict(), "its fix waits for its tests")
        b.set(i) { $0.stage = .ready }; XCTAssertEqual(b.verdict(), "What is left needs you", "held for a look")
        b.set(i) { $0.unsent = true }; XCTAssertNil(b.verdict())
        b.set(i) { $0.stage = .person }; XCTAssertEqual(b.verdict(), "What is left needs you")
        b.issues = []; b.filed = [Board.mark(b.builds[0]): Date()]; XCTAssertNil(b.verdict(), "the fix just went in")
        XCTAssertEqual(b.verdict(now: Date().addingTimeInterval(3600)), "What is left needs you", "one failure is never filed over and over")
    }

    /// A background sweep of hundreds of issues says nothing about the tests.
    func testABackgroundSweepDoesNotKeepTheLoopGoing() {
        let b = board(); b.builds = [build("a/b", .passed)]; b.sweeping = "every repo"; b.live["a/b#1"] = Live()
        XCTAssertEqual(b.verdict(), "Nothing is failing")
    }

    func testOneFailureIsFiledOnce() async {
        fakeGitHub()
        FakeGitHub.reply = { r, _ in
            if r.url!.path.hasSuffix("/jobs") { return .init(body: ["jobs": [["id": 10, "name": "test", "conclusion": "failure"]]]) }
            return .init(body: ["broken"])   // the log; as an answer to a new issue it can't be read, so filing fails
        }
        let b = board(), red = build("a/b", .failed); b.builds = [red]
        for _ in 0..<3 { _ = await b.take(red) }
        XCTAssertEqual(FakeGitHub.asked.filter { $0.path == "/repos/a/b/issues" }.count, 1)
        var again = build("a/b", .failed, again: true, n: 8); again.again = true
        let i = await b.take(again); XCTAssertNil(i); XCTAssertEqual(FakeGitHub.asked.filter { $0.path == "/repos/a/b/issues" }.count, 1)
    }

    func testARedPullRequestGetsThreeGoes() {
        let b = board(); b.redPulls = [pull()]
        XCTAssertNil(b.verdict())
        b.pullTries["a/b#9"] = Board.mends; XCTAssertEqual(b.verdict(), "What is left needs you")
        b.redPulls = []; b.goingPulls = ["a/b#9"]; XCTAssertNil(b.verdict(), "corrected, and its tests still run")
        b.goingPulls = []; XCTAssertEqual(b.verdict(), "Nothing is failing")
        for p in [pull(conflicts: true), pull(own: false)] { XCTAssertFalse(b.workable(p)) }
    }

    func testStopTurnsItOff() { let b = board(); b.greening = true; b.stop(); XCTAssertFalse(b.greening) }

    /// Which pull requests are red, and which of those Trippy may push to.
    func testReadingRedPullRequests() async throws {
        fakeGitHub()
        func node(_ n: Int, _ state: Any, cross: Bool = false, by: String = "OWNER", labels: [String] = []) -> [String: Any] {
            ["number": n, "title": "T", "url": "https://github.com/a/b/pull/\(n)", "mergeable": n == 2 ? "CONFLICTING" : "MERGEABLE", "headRefName": "x", "headRefOid": "s", "isCrossRepository": cross, "authorAssociation": by,
             "author": ["login": "a"], "repository": ["nameWithOwner": "a/b"], "labels": ["nodes": labels.map { ["name": $0] }], "commits": ["nodes": [["commit": ["statusCheckRollup": state]]]]]
        }
        let bad: [String: Any] = ["state": "FAILURE"]
        FakeGitHub.reply = { _, body in
            let more = (body["variables"] as? [String: Any])?["after"] is String
            return .init(body: ["data": ["search": ["pageInfo": ["hasNextPage": !more, "endCursor": "c"], "nodes": more ? [node(6, bad, labels: ["claude-pr-steward-watching"])]
                : [node(1, bad), node(2, bad), node(3, bad, cross: true, by: "NONE"), node(4, ["state": "PENDING"]), node(5, NSNull())]] as [String: Any]]])
        }
        let (all, going) = try await GitHub(token: "x").redPulls("a")
        XCTAssertEqual(going, ["a/b#4"])
        XCTAssertEqual(all.map(\.number), [1, 2, 3, 6]); XCTAssertEqual(all.map(\.own), [true, true, false, false]); XCTAssertEqual(all.map(\.conflicts), [false, true, false, false])
    }

    /// Nothing is pushed to the main branch, to a fork, or on top of a commit nobody looked at.
    func testAWrongBranchIsNeverTouched() async {
        fakeGitHub()
        for (ref, from, sha) in [("main", "a/b", "s1"), ("x", "b/b", "s1"), ("x", "a/b", "s2")] {
            FakeGitHub.reply = { r, _ in
                let p = r.url!.path
                if p.hasSuffix("/actions/runs") { return .init(body: ["workflow_runs": [["id": 1, "status": "completed", "conclusion": "failure"]]]) }
                if p.hasSuffix("/jobs") { return .init(body: ["jobs": [["id": 10, "name": "test", "conclusion": "failure"]]]) }
                if p.hasSuffix("/logs") { return .init(body: ["broken"]) }
                if p.hasSuffix("/pulls/9") { return .init(body: ["head": ["ref": ref, "sha": sha, "repo": ["full_name": from]] as [String: Any]]) }
                return .init(body: ["default_branch": "main"])
            }
            let b = board(); b.redPulls = [pull()]
            await b.correct(pull(), engine: Engine(kind: .claude, model: "opus"))
            XCTAssertNil(b.pullTries["a/b#9"], "\(ref) \(from) \(sha)"); XCTAssertEqual(b.redPulls.count, 1); XCTAssertNil(b.logs["a/b#9"])
        }
    }

    /// "Not acquired by Runner" shows as a failure, but there is no log and nothing to fix.
    func testAFailureWithoutALogIsStartedAgainAndNotFiled() async {
        fakeGitHub()
        var log = false
        FakeGitHub.reply = { r, _ in
            let p = r.url!.path
            if p.hasSuffix("/jobs") { return .init(body: ["jobs": [["id": 10, "name": "iphone", "conclusion": "failure"]]]) }
            if p.hasSuffix("/logs") { return log ? .init(body: ["broken"]) : .init(code: 404) }
            return .init()
        }
        let b = board(), red = build("a/b", .failed)
        let never = await b.neverRan(red); XCTAssertTrue(never)
        log = true; let ran = await b.neverRan(red); XCTAssertFalse(ran)
        FakeGitHub.reply = { _, _ in .init(down: .notConnectedToInternet) }
        let dark = await b.neverRan(red); XCTAssertFalse(dark, "no answer is not a yes")
        FakeGitHub.reply = { _, _ in .init() }; b.builds = [red]; FakeGitHub.asked = []
        for _ in 0..<5 { b.builds = [red]; await b.startAgain(red) }
        XCTAssertEqual(FakeGitHub.asked.filter { $0.path.hasSuffix("/rerun-failed-jobs") }.count, Board.mends)
    }

    func testTestsThatNeverRanAreStartedAgain() async {
        fakeGitHub()
        FakeGitHub.reply = { r, _ in
            if r.url!.path.hasSuffix("/actions/runs") { return .init(body: ["workflow_runs": [["id": 4, "status": "completed", "conclusion": "cancelled"]]]) }
            return .init(body: ["jobs": []])
        }
        let b = board(); b.redPulls = [pull()]
        await b.correct(pull(), engine: Engine(kind: .claude, model: "opus"))
        XCTAssertTrue(FakeGitHub.asked.contains { $0.path.hasSuffix("/runs/4/rerun-failed-jobs") }); XCTAssertTrue(b.redPulls.isEmpty)
    }
}
