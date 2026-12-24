import XCTest
@testable import TripwireCore

final class AppearanceTests: XCTestCase {
    func testWhatWasPickedIsKeptAndAnythingElseFollowsTheDevice() {
        let d = UserDefaults(suiteName: "appearance-test")!; defer { d.removePersistentDomain(forName: "appearance-test") }
        d.removePersistentDomain(forName: "appearance-test")
        XCTAssertEqual(Appearance.saved(d), .automatic)
        for a in Appearance.allCases { d.set(a.rawValue, forKey: Appearance.key); XCTAssertEqual(Appearance.saved(d), a) }
        d.set("sepia", forKey: Appearance.key); XCTAssertEqual(Appearance.saved(d), .automatic)
    }
    #if canImport(AppKit)
    @MainActor func testItChangesTheWholeApp() {
        Appearance.dark.apply(); XCTAssertEqual(NSApplication.shared.appearance?.name, .darkAqua)
        Appearance.light.apply(); XCTAssertEqual(NSApplication.shared.appearance?.name, .aqua)
        Appearance.automatic.apply(); XCTAssertNil(NSApplication.shared.appearance)
    }
    #endif
}
