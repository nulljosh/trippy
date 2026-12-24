import XCTest

/// Walks through the app the way a person does, for App Review's recording: opened from the Home Screen, the sign-in, then the
/// sample issues. It presses real buttons, so it also fails when one of them stops working. See .github/workflows/record.yml.
final class Walk: XCTestCase {
    let app = XCUIApplication(), home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    func look(_ s: Double = 2.5) { Thread.sleep(forTimeInterval: s) }
    func find(_ words: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch }
    func press(_ e: XCUIElement, _ name: String) { XCTAssertTrue(e.waitForExistence(timeout: 20), "no \(name)"); e.tap(); look() }
    /// A tap can get lost while a slow test machine is still switching apps, so press again until the button has done its job.
    func press(_ e: XCUIElement, _ name: String, until next: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 20), "no \(name)")
        for _ in 0..<4 where !next.exists { if e.exists { e.tap() }; _ = next.waitForExistence(timeout: 10) }
        XCTAssertTrue(next.exists, "\(name) did nothing"); look()
    }
    func back() { press(app.navigationBars.buttons.firstMatch, "way back") }

    func testWalk() {
        continueAfterFailure = false
        app.launch(); look(4); app.terminate()   // the first start on a new simulator is slow; the one on film is the second
        XCUIDevice.shared.press(.home); look(3)
        print("FILM FROM HERE"); look(6)
        let icon = home.icons["Trippy"].firstMatch
        for _ in 0..<3 where !icon.isHittable { home.swipeLeft(); look(1) }
        icon.tap(); look(4)

        press(app.buttons["Sign In with GitHub"], "sign-in"); look(6)   // GitHub's own page opens in Safari
        app.activate(); look(3)
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 10), "no code to type at GitHub")
        press(app.buttons["Cancel"], "Cancel", until: app.buttons["Look Around With Sample Issues"])

        press(app.buttons["Look Around With Sample Issues"], "sample issues", until: find("Add Command R to refresh"))
        press(find("Add Command R to refresh"), "issue"); look()
        press(app.buttons["Fix"], "Fix"); XCTAssertTrue(app.buttons["Merge"].waitForExistence(timeout: 15), "no pull request came back"); look(3)
        back()
        app.navigationBars.buttons.element(boundBy: 0).tap()   // back to the sidebar
        press(find("Pull requests"), "pull requests")
        press(find("Settings sheet cuts off"), "pull request"); app.swipeUp(velocity: .slow); look()
        press(app.buttons["Merge"], "Merge"); look(3)
        XCTAssertTrue(find("Fixed").waitForExistence(timeout: 10) && !app.buttons["Merge"].exists, "it did not merge")   // the pill says Fixed
        back()
        app.navigationBars.buttons.element(boundBy: 0).tap()   // back to the sidebar
        press(find("Tests"), "tests"); look()
        app.navigationBars.buttons.element(boundBy: 0).tap()   // back to the sidebar
        press(app.buttons["Settings"], "Settings"); look()
        press(app.buttons["Sign Out"], "Sign Out")
        XCTAssertTrue(app.buttons["Look Around With Sample Issues"].waitForExistence(timeout: 10)); look(3)
    }
}
