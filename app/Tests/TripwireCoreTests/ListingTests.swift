import AppKit
import XCTest
@testable import TripwireStore

final class ListingTests: XCTestCase {
    private func words() -> ListingWords { var w = ListingWords(); w.name = "Tides"; w.subtitle = "Tide times"; w.about = "About"; w.keywords = "sea"; w.support = "https://a.b"; return w }

    func testOnlyWhatChangedIsSent() {
        let old = words(); var new = old
        XCTAssertTrue(new.saves(from: old, version: "v", info: "i").isEmpty)
        new.about = "Better"
        XCTAssertEqual(new.saves(from: old, version: "v", info: "i"), [["localizations", "update", "--id", "v", "--description", "Better"]])
        new.name = "Tide"
        XCTAssertEqual(new.saves(from: old, version: "v", info: "i").first, ["localizations", "update", "--type", "app-info", "--id", "i", "--name", "Tide"])
        XCTAssertEqual(new.saves(from: old, version: "v", info: nil).count, 1)
    }
    func testEmptyingAField() {
        let old = words(); var new = old; new.subtitle = ""
        XCTAssertEqual(new.problems(from: old), [])
        XCTAssertEqual(new.saves(from: old, version: "v", info: "i"), [["localizations", "update", "--type", "app-info", "--id", "i", "--clear-subtitle", "--confirm"]])
        new.about = ""; XCTAssertEqual(new.problems(from: old), ["Description can't be left empty."])
    }
    func testWhatAppleWouldRefuse() {
        let old = words(); var new = old
        new.name = String(repeating: "a", count: 33); new.support = "a.b"
        XCTAssertEqual(new.problems(from: old), ["Name is 3 too long.", "Support Page needs a full web address."])
    }
    func testAPictureFindsItsScreen() {
        XCTAssertEqual(Shelf.type(1320, 2868, on: "IOS"), "IPHONE_67")
        XCTAssertEqual(Shelf.type(2868, 1320, on: "IOS"), "IPHONE_67")
        XCTAssertEqual(Shelf.type(2048, 2732, on: "IOS"), "IPAD_PRO_3GEN_129")
        XCTAssertEqual(Shelf.type(2880, 1800, on: "MAC_OS"), "DESKTOP")
        XCTAssertNil(Shelf.type(2880, 1800, on: "IOS"))
        XCTAssertEqual(Shelf.name("APP_IPHONE_65"), "iPhone 6.5-inch")
    }
    func testOrderAndCounts() {
        let a = Shot(id: "a", name: ""), b = Shot(id: "b", name: ""), n = Shot(id: "n", name: "", file: URL(fileURLWithPath: "/n"))
        let was = [ShotRow(type: "T", set: "s", shots: [a, b])]
        func now(_ s: [Shot]) -> [ShotRow] { [ShotRow(type: "T", set: "s", shots: s)] }
        XCTAssertEqual(Shots.words(now([a, b]), was), [])
        XCTAssertEqual(Shots.words(now([a, b, n]), was), ["1 new picture"])            // lands at the end by itself
        XCTAssertEqual(Shots.words(now([n, a, b]), was), ["1 new picture", "pictures in a new order"])
        XCTAssertEqual(Shots.words(now([b]), was), ["1 picture removed"])
        XCTAssertEqual(Shots.words(now([b, a]), was), ["pictures in a new order"])
    }
    func testADroppedPictureLosesItsSeeThroughLayer() throws {
        let c = CGContext(data: nil, width: 1284, height: 2778, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png"); defer { try? FileManager.default.removeItem(at: f) }
        try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: f)
        let (type, shot) = try Shots.take(f, on: "IOS")
        XCTAssertEqual(type, "IPHONE_65")
        let out = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: XCTUnwrap(shot.file))))
        XCTAssertFalse(out.hasAlpha); XCTAssertEqual(out.pixelsWide, 1284)
        XCTAssertThrowsError(try Shots.take(f, on: "MAC_OS"))
    }
}
