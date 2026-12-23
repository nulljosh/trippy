import XCTest
@testable import TripwireCore

/// GitHub's test runs, and the issue filed for a red one.
final class BuildTests: XCTestCase {
    func run(_ wf: Int, _ id: Int, _ how: String?, event: String = "push") -> Build.Run {
        .init(id: id, name: "Tests", workflowId: wf, runNumber: id, status: how == nil ? "queued" : "completed", conclusion: how, event: event, createdAt: Date(), htmlUrl: URL(string: "https://github.com/me/r/actions/runs/\(id)")!)
    }

    func testTheNewestRunThatSaysSomethingDecides() {
        func state(_ runs: Build.Run...) -> Build.State? { Build.latest("me/r", runs).first?.state }
        XCTAssertEqual(state(run(1, 3, "success"), run(1, 2, "failure")), .passed)
        XCTAssertEqual(state(run(1, 3, "cancelled"), run(1, 2, "failure")), .failed, "a run cut short does not hide the red one")
        XCTAssertEqual(state(run(1, 3, nil), run(1, 2, "success")), .running)
        let again = Build.latest("me/r", [run(1, 3, nil), run(1, 2, "failure")])[0]
        XCTAssertEqual(again.state, .failed, "red until a newer run has passed"); XCTAssertTrue(again.again); XCTAssertEqual(again.run, 2, "the log is in the run that failed")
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

    func testFailingRun() {
        XCTAssertEqual(issue(1, "[tripwire] CI failing: Tests #5", body: "see https://github.com/a/b/actions/runs/123 ok").failingRun, "123")
        XCTAssertNil(issue(1, "Something", body: "https://github.com/a/b/actions/runs/123").failingRun)
    }
}
