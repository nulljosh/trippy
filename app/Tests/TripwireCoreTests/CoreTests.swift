import XCTest
@testable import TripwireCore

final class CoreTests: XCTestCase {
    func issue(_ n: Int = 1, _ title: String = "T", body: String = "", labels: [String] = [], association: String = "OWNER") -> Issue {
        Issue(repo: "a/b", number: n, title: title, body: body, labels: labels, association: association)
    }

    func testVerdictLine() {
        XCTAssertEqual(Brief.read("Did it.\n\nRESULT: fixed").summary, "Did it.")
        XCTAssertNil(Brief.read("Did it.\nRESULT: fixed").person)
        XCTAssertEqual(Brief.read("No.\n**RESULT: person - needs a store listing**").person, "needs a store listing")
        XCTAssertNil(Brief.read("no verdict at all").person)
    }

    func testSortAnswer() {
        let v = Brief.readSort("Sure:\n```json\n[{\"n\":1,\"kind\":\"code\"},{\"n\":2,\"kind\":\"person\",\"why\":\"store\"},{\"n\":9,\"kind\":\"code\"}]\n```", count: 2)
        XCTAssertEqual(v, [0: Verdict(fixable: true, why: ""), 1: Verdict(fixable: false, why: "store")])
        XCTAssertTrue(Brief.readSort("I cannot", count: 2).isEmpty)
    }

    func testOnlyTrustedIssuesAreSwept() async {
        await MainActor.run {
            let b = Board(store: nil)
            b.issues = [issue(1), issue(2, association: "NONE"), issue(3, labels: ["Blocked"]), issue(4)]
            b.set(b.issues[3]) { $0.stage = .person }
            XCTAssertEqual(b.waiting(in: nil).map(\.number), [1])
            XCTAssertEqual(b.waiting(in: "a/other").count, 0)
        }
    }

    func testFailingRun() {
        XCTAssertEqual(issue(1, "[tripwire] CI failing: Tests #5", body: "see https://github.com/a/b/actions/runs/123 ok").failingRun, "123")
        XCTAssertNil(issue(1, "Something", body: "https://github.com/a/b/actions/runs/123").failingRun)
    }

    @MainActor func testOnlyTestedFixesMergeThemselves() {
        let b = Board(store: nil), t = Date()
        let green = PullStatus(state: "OPEN", checks: .passed, mergeable: "MERGEABLE")
        XCTAssertFalse(b.ripe("a", green, now: t), "the first look only notes it")
        XCTAssertFalse(b.ripe("a", green, now: t + 30))
        XCTAssertTrue(b.ripe("a", green, now: t + 61))
        XCTAssertFalse(b.ripe("a", PullStatus(state: "OPEN", checks: .running, mergeable: "MERGEABLE"), now: t + 62), "a late check starts the wait again")
        XCTAssertFalse(b.ripe("a", green, now: t + 63))
        for s in [PullStatus(state: "OPEN", checks: .none, mergeable: "MERGEABLE"), PullStatus(state: "OPEN", checks: .failed, mergeable: "MERGEABLE"), PullStatus(state: "OPEN", checks: .passed, mergeable: "CONFLICTING")] {
            XCTAssertFalse(s.tested)
        }
    }

    func testOnlyAClearYesMerges() {
        XCTAssertNil(Brief.readReview("MERGE"))
        XCTAssertNil(Brief.readReview("It settles the issue.\n**MERGE**"))
        XCTAssertEqual(Brief.readReview("HOLD: no check builds the app"), "no check builds the app")
        XCTAssertNotNil(Brief.readReview("MERGE\nHOLD: wait"), "a no wins")
        XCTAssertNotNil(Brief.readReview("I would not MERGE this"))
        XCTAssertNotNil(Brief.readReview(""))
    }

    func testChangedWords() throws {
        let (a, b) = try XCTUnwrap(Ink.changes("let x = old.value()", "let x = new.value(for: day)"))
        XCTAssertEqual(a, [8..<11]); XCTAssertEqual(b, [8..<11, 18..<26])
        XCTAssertNil(Ink.changes("let offset = zone()", "// nothing alike here at all"))
        var f = DiffFile.parse("diff --git a/a.swift b/a.swift\n@@ -1,2 +1,2 @@\n     a(1)\n-    b(1)\n+    b(2)")[0]
        f.pair(); f.dedent()
        XCTAssertEqual(f.lines.map(\.text), ["", "a(1)", "b(1)", "b(2)"]); XCTAssertEqual(f.lines[3].changed, [2..<3])
    }

    func testRefusedPaths() {
        XCTAssertNil(Fixer.refuse(["src/a.swift", ".github/ISSUE_TEMPLATE.md", ".env.example"]))
        for f in [".github/workflows/x.yml", ".env", "a/.env.local", "k/AuthKey.p8", ".claude/settings.json"] { XCTAssertNotNil(Fixer.refuse([f]), f) }
    }

    func testPullStatus() throws {
        func s(_ roll: String, _ m: String = "MERGEABLE") throws -> PullStatus {
            try GitHub.parseStatus(Data("{\"data\":{\"repository\":{\"pullRequest\":{\"state\":\"OPEN\",\"mergeable\":\"\(m)\",\"commits\":{\"nodes\":[{\"commit\":{\"statusCheckRollup\":\(roll)}}]}}}}}".utf8))
        }
        XCTAssertTrue(try s("{\"state\":\"SUCCESS\"}").canMerge)
        XCTAssertTrue(try s("null").canMerge)
        XCTAssertFalse(try s("{\"state\":\"PENDING\"}").canMerge)
        XCTAssertFalse(try s("{\"state\":\"FAILURE\"}").canMerge)
        XCTAssertFalse(try s("{\"state\":\"SUCCESS\"}", "CONFLICTING").canMerge)
    }

    func temp() throws -> String {
        let d = NSTemporaryDirectory() + "tw-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: d) }
        return d
    }

    func testEdits() throws {
        let d = try temp()
        try "one\ntwo\nthree\n".write(toFile: d + "/a.txt", atomically: true, encoding: .utf8)
        let e = Edit.parse("ok\nFILE: a.txt\n<<<<<<< SEARCH\ntwo\n=======\n2\n>>>>>>> REPLACE\nFILE: new/b.txt\n<<<<<<< SEARCH\n=======\nhi\n>>>>>>> REPLACE\nRESULT: fixed")
        XCTAssertEqual(e.count, 2)
        XCTAssertEqual(try Edit.apply(e, in: d), ["a.txt", "new/b.txt"])
        XCTAssertEqual(try String(contentsOfFile: d + "/a.txt"), "one\n2\nthree\n")
        // a bad second edit leaves the first unwritten
        XCTAssertThrowsError(try Edit.apply([Edit(file: "a.txt", search: "one", replace: "1"), Edit(file: "a.txt", search: "nope", replace: "")], in: d))
        XCTAssertEqual(try String(contentsOfFile: d + "/a.txt"), "one\n2\nthree\n")
        XCTAssertThrowsError(try Edit.apply([Edit(file: "../out.txt", search: "", replace: "x")], in: d))
        XCTAssertThrowsError(try Edit.apply([Edit(file: ".git/hooks/x", search: "", replace: "x")], in: d))
    }

    func testShell() async throws {
        let r = try await Shell.run("/bin/sh", ["-c", "cat; echo err >&2; exit 3"], input: "hello")
        XCTAssertEqual(r.out, "hello"); XCTAssertEqual(r.err, "err\n"); XCTAssertEqual(r.code, 3)
        let t = Task { try await Shell.run("/bin/sleep", ["30"]) }
        try await Task.sleep(nanoseconds: 300_000_000); t.cancel()
        let began = Date(); _ = try? await t.value
        XCTAssertLessThan(Date().timeIntervalSince(began), 5)
        do { _ = try await Shell.run("/bin/sleep", ["30"], timeout: 1); XCTFail() } catch {}
    }

    func testDiffNumbers() {
        let f = DiffFile.parse("diff --git a/x.js b/x.js\n--- a/x.js\n+++ b/x.js\n@@ -10,3 +10,4 @@ fn\n one\n-two\n+2\n+2b\n three\ndiff --git a/n b/n\nnew file mode 100644\n--- /dev/null\n+++ b/n\n@@ -0,0 +1 @@\n+--- dashes")
        XCTAssertEqual(f.map(\.name), ["x.js", "n"])
        XCTAssertEqual([f[0].added, f[0].removed, f[1].added], [2, 1, 1])
        XCTAssertEqual(f[0].lines.map(\.new), [nil, 10, nil, 11, 12, 13])
        XCTAssertEqual(f[0].lines[2].old, 11)
        XCTAssertEqual(f[1].lines.last?.text, "--- dashes")
    }

    func testLocalModelNeedsRoom() {
        XCTAssertNotNil(LocalModel.noRoom(8)); XCTAssertNil(LocalModel.noRoom(16))
        XCTAssertEqual(Ollama.pullStep("{\"status\":\"pulling x\",\"total\":200,\"completed\":50}"), .init(status: "pulling x", share: 0.25))
        XCTAssertEqual(Ollama.pullStep("{\"error\":\"no such model\"}")?.error, "no such model")
        XCTAssertTrue(Ollama(host: "http://localhost:11434/", model: "").onThisMac)
        XCTAssertFalse(Ollama(host: "http://mini.local:11434", model: "").onThisMac)
    }

    func testIssueText() {
        let b = Prose.parse("## Steps\n1. Open it\n- [ ] look\n- [x] done\n\nTwo\nlines\n```js\nlet a\n```\n![x](https://github.com/user-attachments/assets/1)\n![y](https://evil.example/t.png)")
        XCTAssertEqual(b, [.heading("Steps"), .item("1.", "Open it"), .item("\u{2610}", "look"), .item("\u{2611}", "done"), .text("Two\nlines"), .code("let a"),
                           .picture(URL(string: "https://github.com/user-attachments/assets/1")!), .text("![y](https://evil.example/t.png)")])
    }

    func testTitles() {
        XCTAssertEqual(Fixer.title(issue(1, "(Note \"Elah\") Better icons")), "Fix: Better icons")
        XCTAssertEqual(Fixer.title(issue(1, "[tripwire] CI failing: Tests #5")), "Fix: CI: Tests #5")
    }

    func testSignedOutStopsTheSweep() {
        XCTAssertTrue(Engine.trouble("Claude usage limit reached").stops)
        XCTAssertFalse(Engine.trouble("error_max_turns").stops)
    }
}
