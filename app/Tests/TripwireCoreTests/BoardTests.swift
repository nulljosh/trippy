import XCTest
@testable import TripwireCore

/// What gets picked up, when it rests, and what waits.
final class BoardTests: XCTestCase {
    func testOnlyTrustedIssuesAreSwept() async {
        await MainActor.run {
            let b = Board(store: nil)
            b.issues = [issue(3, labels: ["Blocked"]), issue(1), issue(2, association: "NONE"), issue(4), issue(5, labels: ["wontfix"])]
            b.set(b.issues[3]) { $0.stage = .person }
            XCTAssertEqual(b.waiting(in: nil).map(\.number), [1, 3], "a blocked one is tried last")
            XCTAssertEqual(b.waiting(in: "a/other").count, 0)
        }
    }

    /// Running in the background picks work up by itself, so it must also know when not to.
    @MainActor func testBackgroundKnowsWhenToRest() {
        let b = Board(store: nil), t = Date()
        b.issues = [issue(1)]
        XCTAssertFalse(b.shouldCarryOn(now: t), "not signed in")
        b.session = .signedIn
        XCTAssertTrue(b.shouldCarryOn(now: t))
        b.stop(); XCTAssertFalse(b.shouldCarryOn(now: t), "someone pressed Stop")
        b.carryOn(); XCTAssertTrue(b.shouldCarryOn(now: t))
        b.rest = t + 60; XCTAssertFalse(b.shouldCarryOn(now: t)); XCTAssertTrue(b.shouldCarryOn(now: t + 61))
        b.sweeping = "every repo"; XCTAssertFalse(b.shouldCarryOn(now: t + 61)); b.sweeping = nil
        b.issues = [issue(2, association: "NONE"), issue(3, labels: ["wontfix"])]
        XCTAssertFalse(b.shouldCarryOn(now: t + 61), "strangers and unwanted issues never start a sweep")
    }

    @MainActor func testShareNeverPassesTheEnd() {
        let b = Board(store: nil); XCTAssertEqual(b.share, 0)
        b.total = 2; b.done = ["a", "b", "c"]; XCTAssertEqual(b.share, 1)
    }

    @MainActor func testOnlyOneSweepAtATime() async {
        let b = Board(store: nil), e = Engine(kind: .claude, model: EngineKind.auto)
        b.start(.init(repo: nil), engine: e); let first = b.sweep
        XCTAssertNotNil(b.sweeping, "it counts as sweeping before the task has run")
        XCTAssertFalse(b.shouldCarryOn())
        b.start(.init(repo: "you/harbour"), engine: e)
        XCTAssertEqual(b.sweep, first, "a second call in the same moment does nothing")
        first?.cancel(); await first?.value
        XCTAssertNil(b.sweeping); XCTAssertNil(b.sweep)
    }

    @MainActor func testAnIssueInHandIsNotTakenAgain() async {
        let b = Board(store: nil), i = issue(1), e = Engine(kind: .claude, model: "haiku"); b.issues = [i]
        let (_, signedOut) = await b.attempt(i, engine: e, openPR: false)
        XCTAssertNotNil(signedOut, "with nothing in hand it goes on to the sign-in check")
        b.live[i.id] = Live()
        let (ok, bad) = await b.attempt(i, engine: e, openPR: false)
        XCTAssertFalse(ok); XCTAssertNil(bad, "it turns back before anything else"); XCTAssertEqual(b.stage(i), .open)
    }

    @MainActor func testAFixThatDidNotGoOutIsSentAgain() async {
        let b = Board(store: nil), e = Engine(kind: .claude, model: "haiku"), i = issue(1), looked = issue(2), stranger = issue(3, association: "NONE")
        b.issues = [i, looked, stranger]
        for x in b.issues { b.set(x) { $0.stage = .ready; $0.patch = Patch(dir: "/nowhere", files: ["a"], diff: "", summary: "", base: "b", tree: "t") } }
        XCTAssertEqual(b.unsent(in: nil), [], "a fix kept for a look is not sent by itself")
        b.github = GitHub(token: "x"); b.me = .init(login: "you", id: 1)
        fakeGitHub(); FakeGitHub.reply = { _, _ in .init(code: 503) }   // GitHub having an outage
        let bad = await b.openPR(i, engine: e); _ = await b.openPR(stranger, engine: e)
        XCTAssertNotNil(bad); XCTAssertEqual(b.stage(i), .ready, "the fix is kept")
        XCTAssertEqual(b.unsent(in: nil), [i], "only ours, and only the one that failed")
    }

    @MainActor func testParkedIssuesComeBack() {
        let b = Board(store: nil), t = Date(); b.issues = [issue(1)]
        b.park(b.issues[0], "stuck", broke: false); XCTAssertEqual(b.stage(b.issues[0]), .person)
        b.wake(t + 86_400); XCTAssertEqual(b.stage(b.issues[0]), .person)
        b.wake(t + 8 * 86_400); XCTAssertEqual(b.stage(b.issues[0]), .open)
        XCTAssertTrue(b.hard(b.issues[0]))
        XCTAssertGreaterThan(Board.nextTry(3, broke: false, now: t), Board.nextTry(1, broke: false, now: t))
        b.set(b.issues[0]) { $0.stage = .person; $0.again = nil; $0.note = "You turned this fix down." }
        b.wake(t + 900 * 86_400); XCTAssertEqual(b.stage(b.issues[0]), .person, "a no from a person stays a no")
    }

    @MainActor func testProjectsInHandAreListedOnceOldestFirst() {
        let b = Board(store: nil), t = Date()
        b.live = ["me/a#2": Live(began: t), "me/b#1": Live(began: t.addingTimeInterval(-60)), "me/a#9": Live(began: t.addingTimeInterval(-30))]
        XCTAssertEqual(b.hands.map(\.repo), ["me/b", "me/a"]); XCTAssertEqual(b.hands.map(\.work.count), [1, 2])
    }

    func testABarNeverFillsBeforeTheStepEnds() {
        var l = Live(began: Date(timeIntervalSinceNow: -7200)); l.step = .write
        XCTAssertEqual(l.whole(l.stepBegan), 0.25, accuracy: 0.001)
        XCTAssertLessThan(l.whole(l.stepBegan.addingTimeInterval(600)), 0.5)
        XCTAssertGreaterThan(l.whole(l.stepBegan.addingTimeInterval(60)), 0.3)
    }
}
