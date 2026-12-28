import XCTest
@testable import TripwireCore

final class TallyTests: XCTestCase {
    let now = ISO8601DateFormatter().date(from: "2026-12-22T21:20:00Z")!
    var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    func t(_ hoursAgo: Double, _ issues: Int, closed: Int = 0, merged: Int = 0, tests: Int? = nil) -> Tally { Tally(at: now.addingTimeInterval(-hoursAgo * 3600), issues: issues, pulls: 0, closed: closed, merged: merged, tests: tests) }

    func testHowLongItTakes() {
        func one(_ p: Tally.Pile, _ left: Int, _ all: [Tally]) -> Double? { Tally.eta(p, left: left, all, now: now) }
        XCTAssertEqual(one(.issues, 200, [t(24, 443), t(0, 343)])!, 2, accuracy: 0.001)
        XCTAssertEqual(one(.issues, 200, [t(24, 443), t(12, 393), t(0, 343)])!, 2, accuracy: 0.001, "a steady pace is the same however often it is counted")
        XCTAssertNil(one(.issues, 200, [t(24, 300), t(0, 343)]), "it grew and nothing was finished")
        XCTAssertEqual(one(.issues, 60, [t(24, 60), t(0, 80, closed: 100)])!, 2, accuracy: 0.001, "it grew, so three tenths of what was finished")
        XCTAssertNil(one(.issues, 200, [t(2, 400), t(0, 343)]), "two hours say nothing")
        XCTAssertNil(one(.tests, 9, [t(24, 1), t(0, 1)]), "nobody counted these yet")
        XCTAssertEqual(one(.issues, 0, []), 0)
        // 10 a day for two days, then 40 a day for two: the last two count twice as much, so 30 a day.
        XCTAssertEqual(one(.issues, 60, [t(96, 200), t(48, 180), t(0, 100)])!, 2, accuracy: 0.001)
        XCTAssertEqual(one(.issues, 60, [t(400, 9000), t(24, 90), t(0, 60)])!, 2, accuracy: 0.001, "older than eight days is forgotten")
        let hour = [Tally(at: now.addingTimeInterval(-3600), issues: 10, pulls: 2, closed: 5, merged: 1), Tally(at: now, issues: 9, pulls: 3, closed: 8, merged: 2)]
        XCTAssertEqual(ProgressPage.sentence(hour, .day), "4 finished and 4 new in the last 24 hours.")
    }

    @MainActor func testAnAnsweredRejectionIsApplesTurn() {
        let b = Board(store: nil), v = StoreVersion(id: "v", platform: "MAC_OS", number: "4.1.0", state: "REJECTED", at: now)
        func said(_ answered: Bool) -> Rejection { Rejection(thread: "", version: "4.1.0", platform: "MAC_OS", rules: [], said: "No", at: now, answered: answered) }
        b.apps = [StoreApp(id: "1", name: "Air", bundle: "", versions: [v])]
        XCTAssertEqual(b.owed.count, 1, "nobody has read what Apple said yet")
        b.rejections["1"] = said(false); XCTAssertEqual(b.owed.count, 1); XCTAssertEqual(b.left[3].yours, 1); XCTAssertEqual(b.left[3].time, "Stuck")
        b.rejections["1"] = said(true); XCTAssertEqual(b.owed.count, 0); XCTAssertEqual(b.turned.count, 1)
        XCTAssertEqual(b.shelves.map(\.name).filter { $0 != "Live" }.first, "Answered, waiting for Apple", "not counted as Rejected")
        XCTAssertEqual(b.left[3].yours, 0); XCTAssertEqual(b.left[3].time, "About 3 days"); XCTAssertEqual(b.left[3].why, "1 with Apple")
    }

    @MainActor func testAFailedSignInKeepsTheHistory() throws {
        let dir = try temporaryFolder(), f = URL(fileURLWithPath: dir + "/state.json")
        try JSONEncoder().encode([t(5, 9), t(0, 8)]).write(to: URL(fileURLWithPath: dir + "/progress.json"))
        let b = Board(store: f); b.me = .init(login: "you", id: 1); b.leave("GitHub said no")
        XCTAssertEqual(b.tallies.count, 2); XCTAssertEqual(b.lastID, 1); XCTAssertEqual(Board(store: f).tallies.count, 2)
        b.leave(nil); XCTAssertTrue(b.tallies.isEmpty); XCTAssertTrue(Board(store: f).tallies.isEmpty, "signing out yourself forgets it")
    }

    func testTheWordsForIt() {
        XCTAssertEqual([0.01, 0.5, 1.2, 2.1, 20, 100].map(Tally.words), ["under an hour", "about 12 hours", "about 29 hours", "about 2 days", "about 20 days", "about 3 months"])
        func l(_ p: Tally.Pile, _ n: Int, yours: Int = 0, _ d: Double?) -> Left { Left(pile: p, count: n, yours: yours, days: d, more: "") }
        XCTAssertEqual(Board.outlook([l(.issues, 9, 3), l(.pulls, 4, 1)]).0, "Everything fixed in about 3 days")
        XCTAssertEqual(Board.outlook([l(.issues, 9, 3), l(.apps, 4, nil)]).1, "No time yet for the App Store.")
        XCTAssertEqual(Board.outlook([l(.issues, 9, nil), l(.pulls, 4, 1)]).0, "No estimate yet")
        XCTAssertEqual(Board.outlook([l(.issues, 5, yours: 5, 0)]).0, "The rest is stuck")
        XCTAssertEqual(Board.outlook([l(.issues, 0, 0)]).0, "Everything is done")
        XCTAssertEqual(l(.issues, 9, yours: 4, 2).note, "4 stuck. About 2 days for the rest")
        XCTAssertEqual(l(.issues, 0, 0).note, "Done")
        XCTAssertEqual(l(.issues, 9, yours: 4, 2).brief, "4 stuck"); XCTAssertEqual(l(.tests, 9, 2).brief, "About 2 days"); XCTAssertEqual(l(.tests, 9, nil).brief, "Not getting shorter")
        XCTAssertEqual(Left(pile: .apps, count: 3, yours: 0, days: 5, more: "1 turned down, 1 not sent").brief, "1 turned down")
    }

    func testAPileThatGrowsStillGetsATime() {
        let all = [t(24, 90, closed: 10, tests: 12), t(12, 95, closed: 20, tests: 8), t(0, 100, closed: 40, tests: 14)]
        let i = Tally.flow(.issues, all, now: now)!, c = Tally.flow(.tests, all, now: now)!
        XCTAssertEqual(i.done, 30, accuracy: 0.01); XCTAssertEqual(i.new, 40, accuracy: 0.01)
        XCTAssertEqual(c.done, 4, accuracy: 0.01); XCTAssertEqual(c.new, 6, accuracy: 0.01)
        XCTAssertNil(Tally.flow(.apps, all, now: now)); XCTAssertNil(Tally.flow(.issues, [t(1, 9), t(0, 8)], now: now), "an hour is too short to go by")
        let grows = Left(pile: .pulls, count: 9, yours: 2, days: 2, more: "", quiet: true, flow: "3 finished and 5 new a day")
        XCTAssertEqual(grows.time, "About 2 days"); XCTAssertEqual(grows.why, "2 stuck. 3 finished and 5 new a day. Not getting shorter yet")
        XCTAssertEqual(grows.note, "2 stuck. Not getting shorter")
        let o = Board.outlook([Left(pile: .issues, count: 4, yours: 0, days: 1, more: ""), grows])
        XCTAssertEqual(o.0, "All but 2 fixed in about 2 days", "what is stuck is not promised")
        XCTAssertEqual(o.1, "2 are stuck.")
    }

    func testWhatWasFinishedInEachHour() {
        let all = [t(3.4, 9, closed: 5), t(2.4, 9, closed: 7), t(1.4, 9, closed: 7, merged: 1), t(0.1, 9, closed: 10, merged: 3)]
        let d = Tally.finished(all, by: .hour, count: 3, now: now, calendar: utc)
        XCTAssertEqual(d.map(\.closed), [0, 0, 3], "from 19:00, and nobody finished anything after 20:00"); XCTAssertEqual(d.map(\.merged), [1, 0, 2])
        XCTAssertEqual(Tally.finished(all, by: .hour, count: 9, now: now, calendar: utc).count, 4, "hours before the first count are left out")
    }

    func testOnlyTheGapsAreAsked() {
        let all = Tally.missing([], now: now, calendar: utc)
        XCTAssertEqual(all.count, 33, "25 hours and 9 midnights, one of which is the same"); XCTAssertEqual(all, all.sorted())
        XCTAssertTrue(Tally.missing(all.map { Tally(at: $0, issues: 1, pulls: 0, closed: 0, merged: 0) }, now: now, calendar: utc).isEmpty)
    }

    func testTheHistoryStaysSmallAndEndsNow() {
        var all: [Tally] = []
        for m in stride(from: 600.0, through: 0, by: -1) { let at = now.addingTimeInterval(-m * 60); all = Tally.thin(all + [Tally(at: at, issues: Int(m), pulls: 0, closed: 0, merged: 0)], now: at) }
        XCTAssertEqual(all.last?.issues, 0); XCTAssertEqual(all.first?.issues, 600); XCTAssertTrue((115...130).contains(all.count), "one every five minutes, not \(all.count)")
        let old = (0..<2000).map { t(Double(2000 - $0), $0) }
        XCTAssertLessThan(Tally.thin(old, now: now).count, 300); XCTAssertEqual(Tally.thin(old, now: now).last?.issues, 1999)
    }

    @MainActor func testCountingAsksGitHubAndKeepsIt() async throws {
        fakeGitHub()
        FakeGitHub.reply = { _, body in
            let q = body["query"] as? String ?? ""; var d: [String: Any] = [:]
            for m in q.matches(of: #/(\w+): search\(query: "([^"]*)"/#) { d[String(m.1)] = ["issueCount": m.2.contains("is:open") ? 343 : m.2.contains("created") ? 500 : 100] }
            return .init(body: ["data": d])
        }
        let dir = try temporaryFolder(), b = Board(store: URL(fileURLWithPath: dir + "/state.json"))
        b.github = GitHub(token: "t"); b.me = .init(login: "you\"", id: 1)
        await b.tally()
        XCTAssertEqual(b.tallies.last?.issues, 343); XCTAssertEqual(b.tallies.first?.issues, 400); XCTAssertNil(b.tallies.last?.tests, "the tests were not read yet")
        XCTAssertFalse(FakeGitHub.asked.contains { ($0.body["query"] as? String ?? "").contains("you\\") || ($0.body["query"] as? String ?? "").contains("user:you\"") && !($0.body["query"] as? String ?? "").contains("user:you archived") })
        let n = FakeGitHub.asked.count; await b.tally(olderThan: 60); XCTAssertEqual(FakeGitHub.asked.count, n, "not again so soon")
        XCTAssertEqual(Board(store: URL(fileURLWithPath: dir + "/state.json")).tallies.count, b.tallies.count)
    }

    @MainActor func testTheSampleTourAnswersFixAndMerge() async {
        let b = Board.sample(), i = b.issues.first { b.stage($0) == .open }!
        await b.sampleFix(i, after: 0); XCTAssertEqual(b.stage(i), .pr); XCTAssertEqual(b.pulls[i.id]?.canMerge, true); XCTAssertNotNil(b.diffs[i.id])
        await b.merge(i); XCTAssertEqual(b.stage(i), .merged)
    }

    func testAFixFromGitHubThatEditsAWorkflowIsHeld() async throws {
        fakeGitHub()
        func answer(_ file: [String: Any]) {
            FakeGitHub.reply = { r, _ in
                let p = r.url!.path
                if p.hasSuffix("/files") { return .init(body: [file]) }
                if p.hasSuffix("/check-runs") { return .init(body: ["check_runs": [["name": "test", "conclusion": "success"]]]) }
                return .init(body: ["head": ["sha": "abc"], "body": ""])
            }
        }
        let pr = URL(string: "https://github.com/a/b/pull/7")!, g = GitHub(token: "t")
        answer(["filename": ".github/workflows/ci.yml", "status": "modified", "patch": "+x", "changes": 1])
        var no = try await g.review(pr).unread; XCTAssertTrue(no?.contains("CI workflow") == true)
        answer(["filename": "old.yml", "previous_filename": ".github/workflows/ci.yml", "status": "renamed", "changes": 0])
        no = try await g.review(pr).unread; XCTAssertTrue(no?.contains("CI workflow") == true, "moving one away counts too")
        answer(["filename": "src/a.swift", "status": "modified", "patch": "+x", "changes": 1])
        no = try await g.review(pr).unread; XCTAssertNil(no)
    }
}
