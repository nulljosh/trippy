import XCTest
@testable import TripwireCore

final class BuildTests: XCTestCase {
    func run(_ wf: Int, _ id: Int, _ how: String?, event: String = "push") -> Build.Run {
        .init(id: id, name: "Tests", workflowId: wf, runNumber: id, status: how == nil ? "queued" : "completed", conclusion: how, event: event, createdAt: Date(), htmlUrl: URL(string: "https://github.com/me/r/actions/runs/\(id)")!)
    }

    func testTheNewestRunThatSaysSomethingDecides() {
        func state(_ runs: Build.Run...) -> Build.State? { Build.latest("me/r", runs).first?.state }
        XCTAssertEqual(state(run(1, 3, "success"), run(1, 2, "failure")), .passed)
        XCTAssertEqual(state(run(1, 3, "cancelled"), run(1, 2, "failure")), .failed, "a run cut short does not hide the red one")
        XCTAssertEqual(state(run(1, 3, nil), run(1, 2, "failure")), .running)
        XCTAssertEqual(state(run(1, 3, "cancelled")), .stopped)
        XCTAssertNil(state(run(1, 3, "skipped")))
        XCTAssertEqual(state(run(1, 3, "timed_out")), .failed)
    }

    func testARunStartedByHandOnlyCountsWhenItPassed() {
        XCTAssertEqual(Build.latest("me/r", [run(1, 3, "failure", event: "workflow_dispatch"), run(1, 2, "success")]).map(\.run), [2])
        XCTAssertTrue(Build.latest("me/r", [run(1, 3, "failure", event: "workflow_dispatch"), run(1, 2, nil, event: "workflow_dispatch")]).isEmpty)
        XCTAssertEqual(Build.latest("me/r", [run(1, 3, "success", event: "workflow_dispatch"), run(1, 2, "failure")]).map(\.state), [.passed])
    }

    func testWorkflowsAreKeptApart() {
        XCTAssertEqual(Build.latest("me/r", [run(1, 9, "success"), run(2, 8, "failure"), run(1, 7, "failure")]).map(\.state), [.passed, .failed])
    }

    /// The fixer finds the log through the issue, and the watcher and the app must not file one failure twice.
    @MainActor func testAFailureHasOneIssueAndTheFixerCanReadIt() {
        let b = Board(store: nil), red = Build.latest("me/r", [run(1, 41, "failure")])[0]
        XCTAssertNil(b.issue(for: red))
        let filed = Issue(repo: "me/r", number: 5, title: "\(red.title)40", body: "[Tests #40](https://github.com/me/r/actions/runs/40) failed")
        b.issues = [filed]
        XCTAssertEqual(b.issue(for: red)?.number, 5)
        XCTAssertEqual(filed.failingRun, "40")
        b.set(filed) { $0.stage = .merged }
        XCTAssertNil(b.issue(for: red), "red again after a fix is a new failure")
    }
}

final class HandsTests: XCTestCase {
    @MainActor func testProjectsInHandAreListedOnceOldestFirst() {
        let b = Board(store: nil), t = Date()
        b.live = ["me/a#2": Live(began: t), "me/b#1": Live(began: t.addingTimeInterval(-60)), "me/a#9": Live(began: t.addingTimeInterval(-30))]
        XCTAssertEqual(b.hands.map(\.repo), ["me/b", "me/a"]); XCTAssertEqual(b.hands.map(\.work.count), [1, 2])
    }
}

#if os(macOS)
final class JamTests: XCTestCase {
    @MainActor func testAProjectWithThreeFixesInLineWaitsAndTheOthersGoOn() {
        let b = Board(store: nil); b.session = .signedIn
        func add(_ r: String, _ n: Int, _ s: Stage, _ c: PullStatus.Checks? = nil, _ t: String = "Fix it") {
            let i = Issue(repo: "me/" + r, number: n, title: t, body: ""); b.issues.append(i)
            b.set(i) { $0.stage = s; if c != nil { $0.pr = URL(string: "https://github.com/me/\(r)/pull/\(n + 100)") } }
            if let c { b.pulls[i.id] = PullStatus(checks: c) }
        }
        for n in 1...2 { add("a", n, .pr, .running) }; add("a", 3, .pr, .passed); add("a", 4, .open)
        XCTAssertEqual(b.inLine()["me/a"], 2); XCTAssertFalse(b.jammed(b.issues[3]))
        add("a", 5, .pr, .running); XCTAssertTrue(b.jammed(b.issues[3])); XCTAssertFalse(b.shouldCarryOn())
        add("a", 6, .open, nil, "[tripwire] App Store: A 1.0 for iPhone was rejected"); XCTAssertFalse(b.jammed(b.issues[5])); XCTAssertTrue(b.shouldCarryOn())
        add("b", 7, .open); XCTAssertFalse(b.jammed(b.issues[6]))
        XCTAssertEqual(b.waitingForMachines(in: nil), "1 waiting for GitHub's machines, ")
    }

    /// Two each in many projects is still a long line: nothing new is written until it is under twenty.
    @MainActor func testALongLineAcrossProjectsHoldsEveryNewFix() {
        let b = Board(store: nil); b.session = .signedIn
        func add(_ r: String, _ n: Int, _ s: Stage, _ t: String = "Fix it") {
            let i = Issue(repo: "me/" + r, number: n, title: t, body: ""); b.issues.append(i)
            b.set(i) { $0.stage = s; if s == .pr { $0.pr = URL(string: "https://github.com/me/\(r)/pull/\(n)") } }
            if s == .pr { b.pulls[i.id] = PullStatus(checks: .running) }
        }
        add("new", 1, .open)
        for n in 1..<Board.mostInLine { add("p\(n / 2)", n, .pr) }
        XCTAssertFalse(b.jammed(b.issues[0])); XCTAssertTrue(b.shouldCarryOn())
        add("last", 99, .pr); XCTAssertTrue(b.jammed(b.issues[0])); XCTAssertFalse(b.shouldCarryOn())
        add("air", 5, .open, "[tripwire] App Store: Air 1.0 was rejected"); XCTAssertTrue(b.shouldCarryOn())
        b.pulls["me/last#99"] = PullStatus(checks: .passed); XCTAssertFalse(b.jammed(b.issues[0]))
    }
}

final class ShelfTests: XCTestCase {
    var root = ""
    override func setUpWithError() throws { root = NSTemporaryDirectory() + "shelf-\(UUID().uuidString)"; try FileManager.default.createDirectory(atPath: root + "/work", withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(atPath: root) }
    func git(_ a: String..., in dir: String) async throws { try await Shell.must("git", ["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"] + a, in: dir) }
    func text(_ p: String) -> String? { try? String(contentsOfFile: p, encoding: .utf8) }

    func testEachFixGetsItsOwnFolderAndTheNewestCode() async throws {
        let far = root + "/far", fm = FileManager.default
        try fm.createDirectory(atPath: far, withIntermediateDirectories: true)
        try await git("init", "-q", "-b", "main", in: far)
        try "one".write(toFile: far + "/a.txt", atomically: true, encoding: .utf8)
        try await git("add", "-A", in: far); try await git("commit", "-qm", "1", in: far)
        let shelf = Shelf(root: root), url = "file://" + far, one = root + "/work/me-r-1", two = root + "/work/me-r-2", three = root + "/work/me-r-3"

        // two at once, the way a sweep does it
        async let a = shelf.checkout(url, name: "me-r", into: one)
        async let b = shelf.checkout(url, name: "me-r", into: two)
        let (first, same) = try await (a, b)
        XCTAssertEqual(first, same)
        XCTAssertNotNil(text(one + "/.git/objects/info/alternates"), "it reads the shared copy instead of downloading its own")

        // a fix in one folder stays there
        try "mine".write(toFile: one + "/a.txt", atomically: true, encoding: .utf8)
        XCTAssertEqual(text(two + "/a.txt"), "one")
        try "two".write(toFile: far + "/a.txt", atomically: true, encoding: .utf8)
        try await git("commit", "-qam", "2", in: far); try await git("branch", "tripwire/issue-3-x", in: far)
        let newer = try await shelf.checkout(url, name: "me-r", into: three)
        XCTAssertNotEqual(newer, first); XCTAssertEqual(text(three + "/a.txt"), "two")

        // the change can be read and sent from there, and the older folder still works
        let tree = try await Shell.must("git", ["diff", "--stat", first], in: one); XCTAssertTrue(tree.contains("a.txt"))
        try "fixed".write(toFile: three + "/a.txt", atomically: true, encoding: .utf8)
        try await git("commit", "-qam", "fix", in: three); try await git("push", "-q", url, "HEAD:refs/heads/fix", in: three)
        let sent = try await Shell.must("git", ["log", "--format=%s", "fix"], in: far); XCTAssertEqual(sent, "fix\n2\n1\n")
        try fm.removeItem(atPath: two)
        let pull = try await shelf.checkout(url, name: "me-r", branch: "tripwire/issue-3-x", into: two); XCTAssertEqual(pull, newer)
    }

    func testABrokenSharedCopyDoesNotStopAFix() async throws {
        let far = root + "/far"; try FileManager.default.createDirectory(atPath: far, withIntermediateDirectories: true)
        try await git("init", "-q", "-b", "main", in: far); try "x".write(toFile: far + "/a", atomically: true, encoding: .utf8)
        try await git("add", "-A", in: far); try await git("commit", "-qm", "1", in: far)
        try FileManager.default.createDirectory(atPath: root + "/repos/me-r.git", withIntermediateDirectories: true)
        try "nonsense".write(toFile: root + "/repos/me-r.git/HEAD", atomically: true, encoding: .utf8)
        _ = try await Shelf(root: root).checkout("file://" + far, name: "me-r", into: root + "/work/me-r-1")
        XCTAssertEqual(text(root + "/work/me-r-1/a"), "x")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/repos/me-r.git"), "and it is made again next time")
    }
}
#endif
