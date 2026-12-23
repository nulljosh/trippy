import XCTest
@testable import TripwireCore

final class ShellTests: XCTestCase {
    func testShell() async throws {
        let r = try await Shell.run("/bin/sh", ["-c", "cat; echo err >&2; exit 3"], input: "hello")
        XCTAssertEqual(r.out, "hello"); XCTAssertEqual(r.err, "err\n"); XCTAssertEqual(r.code, 3)
        let t = Task { try await Shell.run("/bin/sleep", ["30"]) }
        try await Task.sleep(nanoseconds: 300_000_000); t.cancel()
        let began = Date(); _ = try? await t.value
        XCTAssertLessThan(Date().timeIntervalSince(began), 5)
        do { _ = try await Shell.run("/bin/sleep", ["30"], timeout: 1); XCTFail() } catch {}
    }
}
