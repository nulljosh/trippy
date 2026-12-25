import XCTest
@testable import TripwireCore

/// Claude's plan limits.
final class UsageTests: XCTestCase {
    func testReadsThePlanFromClaudesOwnWords() throws {
        let line = #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","resetsAt":1797965400,"rateLimitType":"five_hour","isUsingOverage":false,"unifiedWindows":{"five_hour":{"utilization":0.13,"resetsAt":1797965400},"seven_day":{"utilization":0.29,"resetsAt":1798480800}}}}"#
        func read(_ s: String, _ now: Date) throws -> Usage { try XCTUnwrap(Usage.read(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any]), now: now)) }
        let now = Date(timeIntervalSince1970: 1797950000), u = try read(line, now)
        XCTAssertEqual(u.five?.used, 0.13); XCTAssertEqual(u.week?.used, 0.29); XCTAssertNil(u.shut)
        XCTAssertNil(Usage.read(["type": "result"]))
        XCTAssertNotNil(try read(line.replacingOccurrences(of: #""status":"allowed""#, with: #""status":"rejected""#), now).shut)
        let old = try read(#"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed_warning","resetsAt":1797965400,"rateLimitType":"five_hour","utilization":0.8}}"#, now)
        XCTAssertEqual(u.merged(with: old).five?.used, 0.8); XCTAssertEqual(u.merged(with: old).week?.used, 0.29)
    }

    func testSlowsThenRestsThenCarriesOn() {
        let t = Date(), r = t + 3600, w = t + 5 * 86_400
        func room(_ a: Double, _ b: Double, shut: Date? = nil) -> Usage.Room { Usage(five: .init(used: a, resets: r), week: .init(used: b, resets: w), shut: shut).room(five: 85, week: 95, now: t) }
        XCTAssertEqual(room(0.2, 0.3), .full); XCTAssertEqual(room(0.8, 0.3), .one)
        XCTAssertEqual(room(0.85, 0.3), .none(until: r, why: "85% of the 5-hour limit is used."))
        XCTAssertEqual(room(0.9, 0.96), .none(until: w, why: "96% of the weekly limit is used."), "the later one counts")
        XCTAssertEqual(room(0.1, 0.1, shut: r), .none(until: r, why: "Claude's limit is used up."))
        XCTAssertEqual(Usage(five: .init(used: 0.99, resets: r)).room(five: 85, week: 95, now: r + 1), .full, "it has reset")
        XCTAssertTrue(Usage(week: .init(used: 0.5, resets: t + 6 * 86_400)).ahead(now: t)); XCTAssertFalse(Usage(week: .init(used: 0.2, resets: t + 6 * 86_400)).ahead(now: t))
    }

    @MainActor func testAResetGivenEarlyEndsTheWait() async {
        let b = Board(store: nil), e = Engine(kind: .claude, model: "haiku"), monday = Date() + 3 * 86_400
        var asked = 0
        b.measure = { _ in asked += 1; return Usage(week: .init(used: 0.02, resets: monday)) }
        b.usage = Usage(week: .init(used: 0.97, resets: monday), at: Date() - 60)
        let wait = Task { await b.rest(e) }; try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNotNil(b.resting); XCTAssertEqual(asked, 0, "just heard, so not asked again")
        wait.cancel(); await wait.value
        b.usage = Usage(week: .init(used: 0.97, resets: monday), at: Date() - 3600)
        await b.rest(e)
        XCTAssertEqual(asked, 1); XCTAssertNil(b.resting); XCTAssertFalse(b.spent(e))
    }
}
