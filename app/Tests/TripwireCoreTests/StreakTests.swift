import XCTest
@testable import TripwireCore

/// The count of days with every main branch green.
final class StreakTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
    /// Newest first, as GitHub gives them: how long ago in days, and how it went.
    func builds(_ runs: (Double, String)..., repo: String = "me/r") -> [Build] {
        Build.latest(repo, runs.enumerated().map { n, r in
            .init(id: 1000 - n, name: "Tests", workflowId: 1, runNumber: 1000 - n, status: "completed", conclusion: r.1, event: "push", createdAt: ago(r.0), htmlUrl: URL(string: "https://github.com/me/r/actions")!)
        })
    }

    func testItCountsFromTheFirstLook() {
        let s = Streak.after(nil, builds((1, "success"), (3, "success"), (4, "failure"), (5, "cancelled"), (6, "failure"), (9, "success")), now: now)!
        XCTAssertEqual(s.since, ago(3), "from the first pass after the red stretch")
        XCTAssertEqual(s.endedAt, ago(6), "which began with its first failure")
        XCTAssertTrue(s.words(now: now).hasPrefix("Every main branch green for 3 days. Last ended by r: Tests"))
        XCTAssertEqual(Streak.after(nil, builds((1, "success"), (8, "success")), now: now)!.words(now: now), "Every main branch green for 8 days")
    }

    func testRedStopsItAndTheFirstToBreakIsNamed() {
        let green = Streak.after(nil, builds((5, "success")), now: ago(1))!
        let red = builds((0.5, "failure"), (5, "success")) + builds((0.2, "failure"), (5, "success"), repo: "me/later")
        let s = Streak.after(green, red, now: now)!
        XCTAssertNil(s.since); XCTAssertEqual(s.ender, "r: Tests")
        XCTAssertEqual(Streak.after(s, builds((0.1, "failure"), repo: "me/later"), now: now)!.ender, "r: Tests", "what ended it does not change while it stays red")
    }

    func testAPassThatLeavesNoTraceStillStartsAgain() {
        let red = Streak.after(nil, builds((2, "failure"), (5, "success")), now: ago(1))!
        // The same run was tried again and passed, so the list never shows that it failed.
        XCTAssertEqual(Streak.after(red, builds((2, "success"), (5, "success")), now: now)!.since, ago(1))
    }

    func testRedBetweenTwoLooksIsNotMissed() {
        let green = Streak.after(nil, builds((9, "success")), now: ago(2))!
        let s = Streak.after(green, builds((0.5, "success"), (1, "failure"), (9, "success")), now: now)!
        XCTAssertEqual(s.since, ago(0.5)); XCTAssertEqual(s.endedAt, ago(1))
    }

    func testABusyProjectDoesNotShortenWhatWasSeen() {
        let busy = Build.latest("me/r", (0..<Build.page).map { n in
            .init(id: n, name: "Tests", workflowId: 1, runNumber: n, status: "completed", conclusion: "success", event: "push", createdAt: ago(Double(n) / 100), htmlUrl: URL(string: "https://github.com/me/r/actions")!)
        })
        let oldest = ago(Double(Build.page - 1) / 100)
        XCTAssertEqual(Streak.after(nil, busy, now: now)!.since, oldest, "nothing is claimed that was not seen")
        let was = Streak(since: ago(6), checked: ago(0.1))
        XCTAssertEqual(Streak.after(was, busy, now: now)!.since, ago(6), "looked at since the list begins, so the count goes on")
        XCTAssertEqual(Streak.after(Streak(since: ago(6), checked: ago(3)), busy, now: now)!.since, oldest, "not looked at for days, so it starts where the list does")
    }
}
