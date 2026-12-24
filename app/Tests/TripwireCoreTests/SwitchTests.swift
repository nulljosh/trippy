import XCTest
@testable import TripwireCore

final class SwitchTests: XCTestCase {
    @MainActor func testOnlyYourOwnProjectsCanSwitchTheMac() {
        let b = Board.sample(), i = b.issues.first { $0.repo.hasPrefix("you/") && $0.trusted }!
        XCTAssertTrue(Board.mine(i, "You")); XCTAssertFalse(Board.mine(i, "yo")); XCTAssertFalse(Board.mine(i, nil)); XCTAssertFalse(Board.mine(i, "someone"))
    }
    func testAPileNobodyReadIsNotDone() {
        var apps = Left(pile: .apps, count: 0, yours: 0, days: nil, more: ""); apps.unread = true
        XCTAssertEqual(apps.brief, "Not signed in"); XCTAssertEqual(apps.time, "Not signed in")
        let o = Board.outlook([Left(pile: .issues, count: 4, yours: 0, days: 2, more: ""), apps])
        XCTAssertEqual(o.0, "Everything fixed in about 2 days"); XCTAssertEqual(o.1, "The App Store not read yet.")
    }
}
