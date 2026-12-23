import XCTest
@testable import TripwireCore

/// What may be merged without a person.
final class MergeTests: XCTestCase {
    @MainActor func testOnlyTestedFixesMergeThemselves() {
        let b = Board(store: nil), t = Date()
        let green = PullStatus(state: "OPEN", checks: .passed, mergeable: "MERGEABLE")
        XCTAssertFalse(b.ripe("a", green, now: t), "the first look only notes it")
        XCTAssertFalse(b.ripe("a", green, now: t + 30))
        XCTAssertTrue(b.ripe("a", green, now: t + 61))
        XCTAssertFalse(b.ripe("a", PullStatus(state: "OPEN", checks: .running, mergeable: "MERGEABLE"), now: t + 62), "a late check starts the wait again")
        XCTAssertFalse(b.ripe("a", green, now: t + 63))
        for s in [PullStatus(state: "OPEN", checks: .none, mergeable: "MERGEABLE"), PullStatus(state: "OPEN", checks: .failed, mergeable: "MERGEABLE"), PullStatus(state: "OPEN", checks: .passed, mergeable: "CONFLICTING")] {
            XCTAssertFalse(s.tested)
        }
    }

    func testPullStatus() throws {
        func s(_ roll: String, _ m: String = "MERGEABLE") throws -> PullStatus {
            try GitHub.parseStatus(Data("{\"data\":{\"repository\":{\"pullRequest\":{\"state\":\"OPEN\",\"mergeable\":\"\(m)\",\"commits\":{\"nodes\":[{\"commit\":{\"statusCheckRollup\":\(roll)}}]}}}}}".utf8)).status
        }
        func ran(_ end: String, _ app: String) -> String { "{\"state\":\"SUCCESS\",\"contexts\":{\"nodes\":[{},{\"conclusion\":\"\(end)\",\"checkSuite\":{\"app\":{\"slug\":\"\(app)\"}}}]}}" }
        XCTAssertTrue(try s(ran("SUCCESS", "github-actions")).tested)
        XCTAssertFalse(try s("{\"state\":\"SUCCESS\",\"contexts\":{\"nodes\":[{\"name\":\"changes\",\"conclusion\":\"SUCCESS\",\"checkSuite\":{\"app\":{\"slug\":\"github-actions\"}}}]}}").tested, "looking at the files is not a test")
        for roll in [ran("SKIPPED", "github-actions"), ran("SKIPPED", "coderabbitai"), ran("SUCCESS", "coderabbitai"), "{\"state\":\"SUCCESS\"}"] {
            XCTAssertFalse(try s(roll).tested, "nothing was tested"); XCTAssertTrue(try s(roll).canMerge, "a person still can")
        }
        XCTAssertTrue(try s("null").canMerge)
        XCTAssertFalse(try s("{\"state\":\"PENDING\"}").canMerge)
        XCTAssertFalse(try s("{\"state\":\"FAILURE\"}").canMerge)
        XCTAssertFalse(try s("{\"state\":\"SUCCESS\"}", "CONFLICTING").canMerge)
    }

    func testTheCommitIsReadWithTheStatus() throws {
        let s = try GitHub.parseStatus(Data("""
        {"data":{"repository":{"pullRequest":{"state":"OPEN","mergeable":"MERGEABLE","isDraft":true,"headRefOid":"abc","commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"FAILURE"}}}]}}}}}
        """.utf8)).status
        XCTAssertEqual(s.sha, "abc"); XCTAssertEqual(s.checks, .failed); XCTAssertTrue(s.draft)
        var ok = PullStatus(state: "OPEN", checks: .passed, mergeable: "MERGEABLE"); XCTAssertTrue(ok.tested)
        ok.draft = true; XCTAssertFalse(ok.tested, "a draft never merges by itself"); XCTAssertFalse(ok.canMerge)
    }

    func testAnythingUnseenHoldsTheMerge() {
        XCTAssertNil(GitHub.unread([("a.swift", "modified", true, 3), ("b", "renamed", false, 0)], size: 10))
        XCTAssertNotNil(GitHub.unread([("big.json", "modified", false, 9000)], size: 10))
        XCTAssertNotNil(GitHub.unread([("tool.bin", "added", false, 0)], size: 10))
        XCTAssertNotNil(GitHub.unread(Array(repeating: ("a", "modified", true, 1), count: 100), size: 10))
        XCTAssertNotNil(GitHub.unread([("a", "modified", true, 1)], size: 60_001))
    }

    func testStrangersPullRequestsAreNotOurs() {
        XCTAssertFalse(GitHub.ours("NONE", "passerby")); XCTAssertFalse(GitHub.ours("CONTRIBUTOR", "passerby"))
        XCTAssertTrue(GitHub.ours("OWNER", "you")); XCTAssertTrue(GitHub.ours("NONE", "github-actions[bot]"))
    }
}
