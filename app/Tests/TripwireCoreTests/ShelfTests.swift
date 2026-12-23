import XCTest
@testable import TripwireCore

#if os(macOS)
/// One shared copy of each project, and a folder of its own for each fix.
final class ShelfTests: XCTestCase {
    var root = ""

    override func setUpWithError() throws { root = try temporaryFolder(); try FileManager.default.createDirectory(atPath: root + "/work", withIntermediateDirectories: true) }

    func text(_ p: String) -> String? { try? String(contentsOfFile: p, encoding: .utf8) }

    func testEachFixGetsItsOwnFolderAndTheNewestCode() async throws {
        let far = root + "/far", fm = FileManager.default
        try fm.createDirectory(atPath: far, withIntermediateDirectories: true)
        try await git("init", "-q", "-b", "main", in: far)
        try "one".write(toFile: far + "/a.txt", atomically: true, encoding: .utf8)
        try await git("add", "-A", in: far); try await git("commit", "-qm", "1", in: far)
        let shelf = Shelf(root: root), url = "file://" + far, one = root + "/work/me-r-1", two = root + "/work/me-r-2", three = root + "/work/me-r-3"

        // two at once, the way a sweep does it
        async let a = shelf.checkout(url, name: "me-r", into: one)
        async let b = shelf.checkout(url, name: "me-r", into: two)
        let (first, same) = try await (a, b)
        XCTAssertEqual(first, same)
        XCTAssertNotNil(text(one + "/.git/objects/info/alternates"), "it reads the shared copy instead of downloading its own")

        // a fix in one folder stays there
        try "mine".write(toFile: one + "/a.txt", atomically: true, encoding: .utf8)
        XCTAssertEqual(text(two + "/a.txt"), "one")
        try "two".write(toFile: far + "/a.txt", atomically: true, encoding: .utf8)
        try await git("commit", "-qam", "2", in: far); try await git("branch", "tripwire/issue-3-x", in: far)
        let newer = try await shelf.checkout(url, name: "me-r", into: three)
        XCTAssertNotEqual(newer, first); XCTAssertEqual(text(three + "/a.txt"), "two")

        // the change can be read and sent from there, and the older folder still works
        let tree = try await Shell.must("git", ["diff", "--stat", first], in: one); XCTAssertTrue(tree.contains("a.txt"))
        try "fixed".write(toFile: three + "/a.txt", atomically: true, encoding: .utf8)
        try await git("commit", "-qam", "fix", in: three); try await git("push", "-q", url, "HEAD:refs/heads/fix", in: three)
        let sent = try await Shell.must("git", ["log", "--format=%s", "fix"], in: far); XCTAssertEqual(sent, "fix\n2\n1\n")
        try fm.removeItem(atPath: two)
        let pull = try await shelf.checkout(url, name: "me-r", branch: "tripwire/issue-3-x", into: two); XCTAssertEqual(pull, newer)
    }

    func testABrokenSharedCopyDoesNotStopAFix() async throws {
        let far = root + "/far"; try FileManager.default.createDirectory(atPath: far, withIntermediateDirectories: true)
        try await git("init", "-q", "-b", "main", in: far); try "x".write(toFile: far + "/a", atomically: true, encoding: .utf8)
        try await git("add", "-A", in: far); try await git("commit", "-qm", "1", in: far)
        try FileManager.default.createDirectory(atPath: root + "/repos/me-r.git", withIntermediateDirectories: true)
        try "nonsense".write(toFile: root + "/repos/me-r.git/HEAD", atomically: true, encoding: .utf8)
        _ = try await Shelf(root: root).checkout("file://" + far, name: "me-r", into: root + "/work/me-r-1")
        XCTAssertEqual(text(root + "/work/me-r-1/a"), "x")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/repos/me-r.git"), "and it is made again next time")
    }
}
#endif
