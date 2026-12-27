import XCTest
@testable import TripwireCore

final class AboutTests: XCTestCase {
    func testReadsWhatTheToolsSay() {
        XCTAssertEqual(About.number("2.1.358 (Claude Code)\n"), "2.1.358")
        XCTAssertEqual(About.number("codex-cli 0.179.0"), "0.179.0")
        XCTAssertNil(About.number("command not found"))

        let c = About.claude(#"{"loggedIn":true,"email":"you@example.com","subscriptionType":"pro"}"#)
        XCTAssertEqual(c.account, "you@example.com"); XCTAssertEqual(c.plan, "Pro"); XCTAssertEqual(c.signedIn, true)
        XCTAssertEqual(About.claude(#"{"loggedIn":false}"#).signedIn, false)
        XCTAssertNil(About.claude("an older version that has no such command").signedIn)

        XCTAssertEqual(About.codex("Logged in using ChatGPT\n").account, "ChatGPT")
        XCTAssertEqual(About.codex("Logged in using an API key - sk-abc***").account, "API key", "never shows the key")
        XCTAssertEqual(About.codex("Not logged in").signedIn, false)
        XCTAssertNil(About.codex("").signedIn)
    }
}
