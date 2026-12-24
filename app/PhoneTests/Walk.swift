import XCTest

/// Walks through the app the way a person does, for App Review's recording: opened from the Home Screen, the sign-in, then the
/// sample issues. It presses real buttons, so it also fails when one of them stops working. See .github/workflows/record.yml.
final class Walk: XCTestCase {
    let app = XCUIApplication(), home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let slow = 90.0   // GitHub's Intel Macs can take 12 seconds just to open the app. Waiting ends as soon as the thing is there
    func look(_ s: Double = 2.5) { Thread.sleep(forTimeInterval: s) }
    func find(_ words: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch }
    func press(_ e: XCUIElement, _ name: String) { XCTAssertTrue(e.waitForExistence(timeout: slow), "no \(name)"); e.tap(); look() }
    /// A tap can get lost while a slow test machine is still switching apps, so press again until the button has done its job.
    func press(_ e: XCUIElement, _ name: String, until next: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: slow), "no \(name)")
        for _ in 0..<4 where !next.exists { if e.exists { e.tap() }; _ = next.waitForExistence(timeout: 20) }
        XCTAssertTrue(next.exists, "\(name) did nothing"); look()
    }
    /// Rows near the bottom sit under the floating buttons, where a tap hits the button instead. Scroll the way a thumb would first.
    func reveal(_ e: XCUIElement, _ name: String) {
        XCTAssertTrue(e.waitForExistence(timeout: slow), "no \(name)")
        for _ in 0..<4 where e.frame.maxY > app.frame.height * 0.72 || !e.isHittable {
            let was = e.frame.minY; app.swipeUp(velocity: .slow); look(1)
            if e.frame.minY == was { break }   // the end of the list
        }
    }
    func back() { press(app.navigationBars.buttons.firstMatch, "way back") }

    /// When a step fails, the log says what was on the screen, so the next try can be right.
    override func record(_ issue: XCTIssue) { print("ON SCREEN\n" + app.debugDescription.prefix(9000)); super.record(issue) }

    func testWalk() {
        continueAfterFailure = false
        app.launch()   // the first start on a new simulator can take minutes, so let it get all the way to the sign-in off camera
        XCTAssertTrue(app.buttons["Sign In with GitHub"].waitForExistence(timeout: 300), "no sign-in on the first start"); look(3); app.terminate()
        XCUIDevice.shared.press(.home); look(3)
        print("FILM FROM HERE"); look(6)
        let icon = home.icons["Trippy"].firstMatch
        for _ in 0..<3 where !icon.isHittable { home.swipeLeft(); look(1) }
        icon.tap(); look(4)

        press(app.buttons["Sign In with GitHub"], "sign-in"); look(6)   // GitHub's own page opens in Safari
        app.activate(); look(3)
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: slow), "no code to type at GitHub")
        press(app.buttons["Cancel"], "Cancel", until: app.buttons["Look Around With Sample Issues"])

        press(app.buttons["Look Around With Sample Issues"], "sample issues", until: find("Add Command R to refresh"))
        let issue = find("Add Command R to refresh"); reveal(issue, "issue"); press(issue, "issue", until: app.buttons["Fix"]); look()
        press(app.buttons["Fix"], "Fix"); XCTAssertTrue(app.buttons["Merge"].waitForExistence(timeout: slow), "no pull request came back"); look(3)
        back()
        app.navigationBars.buttons.element(boundBy: 0).tap()   // back to the sidebar
        press(find("Pull requests"), "pull requests")
        let pull = find("Settings sheet cuts off"); reveal(pull, "pull request"); press(pull, "pull request", until: app.buttons["Merge"]); app.swipeUp(velocity: .slow); look()
        press(app.buttons["Merge"], "Merge"); look(3)
        XCTAssertTrue(find("Fixed").waitForExistence(timeout: slow) && !app.buttons["Merge"].exists, "it did not merge")   // the pill says Fixed
        back()
        app.navigationBars.buttons.element(boundBy: 0).tap()   // back to the sidebar
        reveal(find("Tests"), "tests"); press(find("Tests"), "tests", until: app.navigationBars["Tests"]); look()
        app.navigationBars.buttons.element(boundBy: 0).tap()   // back to the sidebar
        reveal(app.buttons["Settings"].firstMatch, "Settings"); press(app.buttons["Settings"].firstMatch, "Settings", until: app.buttons["Sign Out"]); look()
        press(app.buttons["Sign Out"], "Sign Out", until: app.buttons["Look Around With Sample Issues"]); look(3)
    }
}
