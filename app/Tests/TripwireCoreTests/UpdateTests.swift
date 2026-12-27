import XCTest
@testable import TripwireCore

final class UpdateTests: XCTestCase {
    func testWhatCountsAsNewer() {
        XCTAssertTrue(Update.newer("2.10.0", than: "2.9.9")); XCTAssertTrue(Update.newer("3", than: "2.12.1")); XCTAssertTrue(Update.newer("2.12.1", than: "2.12"))
        XCTAssertFalse(Update.newer("2.12", than: "2.12.0")); XCTAssertFalse(Update.newer("2.11.0", than: "2.12.0"))
        for bad in ["", "3.0-beta", "3..1", "x"] { XCTAssertFalse(Update.newer(bad, than: "2.0"), bad) }
        XCTAssertFalse(Update.newer("3.0", than: ""), "a copy that does not know its version is left alone")
    }
    func testOnlyThisProjectsOwnDiskImage() {
        func r(_ tag: String, _ url: String, _ more: String = "") -> Update.Release? {
            Update.read(Data("{\"tag_name\":\"\(tag)\",\(more)\"assets\":[{\"name\":\"notes.txt\",\"browser_download_url\":\"https://x.y\"},{\"name\":\"Trippy.dmg\",\"browser_download_url\":\"\(url)\"}]}".utf8))
        }
        let home = "https://github.com/nulljosh/trippy/releases/download/"
        XCTAssertEqual(r("v3.0.0", home + "v3.0.0/Trippy.dmg")?.version, "3.0.0")
        XCTAssertNil(r("v3.0.0", "https://github.com/someone/trippy/releases/download/v3.0.0/Trippy.dmg")); XCTAssertNil(r("v3.0.0", home + "v2.0.0/Trippy.dmg"), "an old one under a new name")
        XCTAssertNil(r("v3.0.0", home + "v3.0.0/Trippy.dmg", "\"prerelease\":true,")); XCTAssertNil(Update.read(Data("{}".utf8)))
    }
    func testAnAppSignedBySomeoneElseIsRefused() throws {
        XCTAssertThrowsError(try Update.signed(URL(fileURLWithPath: "/System/Applications/Calculator.app")))
        let dir = try temporaryFolder(), fake = URL(fileURLWithPath: dir + "/Trippy.app")
        try FileManager.default.createDirectory(at: fake.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try Update.signed(fake), "not signed at all")
    }
}
