import XCTest
@testable import TripwireCore

/// Diffs and issue text, as the screen shows them.
final class ReadingTests: XCTestCase {
    func testDiffNumbers() {
        let f = DiffFile.parse("diff --git a/x.js b/x.js\n--- a/x.js\n+++ b/x.js\n@@ -10,3 +10,4 @@ fn\n one\n-two\n+2\n+2b\n three\ndiff --git a/n b/n\nnew file mode 100644\n--- /dev/null\n+++ b/n\n@@ -0,0 +1 @@\n+--- dashes")
        XCTAssertEqual(f.map(\.name), ["x.js", "n"])
        XCTAssertEqual([f[0].added, f[0].removed, f[1].added], [2, 1, 1])
        XCTAssertEqual(f[0].lines.map(\.new), [nil, 10, nil, 11, 12, 13])
        XCTAssertEqual(f[0].lines[2].old, 11)
        XCTAssertEqual(f[1].lines.last?.text, "--- dashes")
    }

    func testChangedWords() throws {
        let (a, b) = try XCTUnwrap(Ink.changes("let x = old.value()", "let x = new.value(for: day)"))
        XCTAssertEqual(a, [8..<11]); XCTAssertEqual(b, [8..<11, 18..<26])
        XCTAssertNil(Ink.changes("let offset = zone()", "// nothing alike here at all"))
        var f = DiffFile.parse("diff --git a/a.swift b/a.swift\n@@ -1,2 +1,2 @@\n     a(1)\n-    b(1)\n+    b(2)")[0]
        f.pair(); f.dedent()
        XCTAssertEqual(f.lines.map(\.text), ["", "a(1)", "b(1)", "b(2)"]); XCTAssertEqual(f.lines[3].changed, [2..<3])
    }

    func testWhatHappenedToAFileIsShown() {
        let f = DiffFile.parse("diff --git a/i.png b/i.png\nindex 1..2 100644\nBinary files a/i.png and b/i.png differ\ndiff --git a/o b/n\nsimilarity index 100%\nrename from o\nrename to n\ndiff --git a/r.sh b/r.sh\nold mode 100644\nnew mode 100755\ndiff --git a/d b/d\ndeleted file mode 100644\n--- a/d\n+++ /dev/null\n@@ -1 +0,0 @@\n-x", all: ["i.png", "o", "n", "r.sh", "d", "left-out.txt"])
        XCTAssertEqual(f.map(\.name), ["i.png", "n", "r.sh", "d", "left-out.txt"])
        XCTAssertEqual(f.map { $0.notes.first ?? "" }, ["Not text, so there are no lines to show", "Renamed from o", "Now executable", "Deleted", ""])
        XCTAssertEqual(f[3].removed, 1); XCTAssertTrue(f[4].cut)
    }

    func testALongDiffStillCountsEveryFile() {
        let f = DiffFile.parse("diff --git a/a b/a\n@@ -0,0 +1,9 @@\n" + String(repeating: "+x\n", count: 9) + "diff --git a/b b/b\n@@ -1 +1 @@\n-x\n+y", limit: 5)
        XCTAssertEqual(f.map(\.added), [9, 1]); XCTAssertEqual(f[1].removed, 1); XCTAssertTrue(f[0].cut); XCTAssertTrue(f[1].cut)
    }

    func testIssueText() {
        let b = Prose.parse("## Steps\n1. Open it\n- [ ] look\n- [x] done\n\nTwo\nlines\n```js\nlet a\n```\n![x](https://github.com/user-attachments/assets/1)\n![y](https://evil.example/t.png)")
        XCTAssertEqual(b, [.heading("Steps"), .item("1.", "Open it"), .item("\u{2610}", "look"), .item("\u{2611}", "done"), .text("Two\nlines"), .code("let a"),
                           .picture(URL(string: "https://github.com/user-attachments/assets/1")!), .text("![y](https://evil.example/t.png)")])
    }

    func testNothingInAnIssueVanishes() {
        let a = "https://github.com/user-attachments/assets/1", b = "https://github.com/user-attachments/assets/2"
        XCTAssertEqual(Prose.parse("![before](\(a)) ![after](\(b)) the button moves"), [.picture(URL(string: a)!), .picture(URL(string: b)!), .text("the button moves")])
        XCTAssertEqual(Prose.parse("```npm run build``` fails\n\n# Steps"), [.code("npm run build"), .text("fails"), .heading("Steps")])
    }

    /// A list shows the title without the tag of whatever filed it, and never an empty one.
    func testShownTitle() {
        func shown(_ t: String) -> String { Issue(repo: "you/harbour", number: 1, title: t, body: "").shown }
        XCTAssertEqual(shown("(Note \"Coda\") Needs splash screen"), "Needs splash screen")
        XCTAssertEqual(shown("[tripwire] CI failing: Tests #41"), "CI failing: Tests #41")
        XCTAssertEqual(shown("Dark mode (Note \"x\") flashes"), "Dark mode (Note \"x\") flashes")
        XCTAssertEqual(shown("(Note \"Coda\")"), "(Note \"Coda\")")
    }
}
