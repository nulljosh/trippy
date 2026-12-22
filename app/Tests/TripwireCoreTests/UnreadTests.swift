import XCTest
@testable import TripwireCore

final class UnreadTests: XCTestCase {
    func testAnythingUnseenHoldsTheMerge() {
        XCTAssertNil(GitHub.unread([("a.swift", "modified", true, 3), ("b", "renamed", false, 0)], size: 10))
        XCTAssertNotNil(GitHub.unread([("big.json", "modified", false, 9000)], size: 10))
        XCTAssertNotNil(GitHub.unread([("tool.bin", "added", false, 0)], size: 10))
        XCTAssertNotNil(GitHub.unread(Array(repeating: ("a", "modified", true, 1), count: 100), size: 10))
        XCTAssertNotNil(GitHub.unread([("a", "modified", true, 1)], size: 60_001))
    }
}
