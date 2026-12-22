import XCTest
@testable import TripwireCore

/// GitHub having an outage.
final class GitHubDown: URLProtocol {
    override class func canInit(with r: URLRequest) -> Bool { r.url?.host == "api.github.com" }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func startLoading() {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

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
            b.issues = [issue(3, labels: ["Blocked"]), issue(1), issue(2, association: "NONE"), issue(4), issue(5, labels: ["wontfix"])]
            b.set(b.issues[3]) { $0.stage = .person }
            XCTAssertEqual(b.waiting(in: nil).map(\.number), [1, 3], "a blocked one is tried last")
            XCTAssertEqual(b.waiting(in: "a/other").count, 0)
        }
    }

    /// Running in the background picks work up by itself, so it must also know when not to.
    @MainActor func testBackgroundKnowsWhenToRest() {
        let b = Board(store: nil), t = Date()
        b.issues = [issue(1)]
        XCTAssertFalse(b.shouldCarryOn(now: t), "not signed in")
        b.session = .signedIn
        XCTAssertTrue(b.shouldCarryOn(now: t))
        b.stop(); XCTAssertFalse(b.shouldCarryOn(now: t), "someone pressed Stop")
        b.carryOn(); XCTAssertTrue(b.shouldCarryOn(now: t))
        b.rest = t + 60; XCTAssertFalse(b.shouldCarryOn(now: t)); XCTAssertTrue(b.shouldCarryOn(now: t + 61))
        b.sweeping = "every repo"; XCTAssertFalse(b.shouldCarryOn(now: t + 61)); b.sweeping = nil
        b.issues = [issue(2, association: "NONE"), issue(3, labels: ["wontfix"])]
        XCTAssertFalse(b.shouldCarryOn(now: t + 61), "strangers and unwanted issues never start a sweep")
    }

    @MainActor func testShareNeverPassesTheEnd() {
        let b = Board(store: nil); XCTAssertEqual(b.share, 0)
        b.total = 2; b.done = ["a", "b", "c"]; XCTAssertEqual(b.share, 1)
    }

    func testOpusIsNamedInFull() {
        XCTAssertEqual(Engine(kind: .claude, model: EngineKind.opus).label, "Claude Code (Opus 5.6)")
        XCTAssertEqual(EngineKind.claude.models.first, EngineKind.auto)
        XCTAssertEqual(EngineKind.title("sonnet"), "Sonnet")
    }

    @MainActor func testOnlyOneSweepAtATime() async {
        let b = Board(store: nil), e = Engine(kind: .claude, model: EngineKind.auto)
        b.start(.init(repo: nil), engine: e); let first = b.sweep
        XCTAssertNotNil(b.sweeping, "it counts as sweeping before the task has run")
        XCTAssertFalse(b.shouldCarryOn())
        b.start(.init(repo: "you/harbour"), engine: e)
        XCTAssertEqual(b.sweep, first, "a second call in the same moment does nothing")
        first?.cancel(); await first?.value
        XCTAssertNil(b.sweeping); XCTAssertNil(b.sweep)
    }

    @MainActor func testAnIssueInHandIsNotTakenAgain() async {
        let b = Board(store: nil), i = issue(1), e = Engine(kind: .claude, model: "haiku"); b.issues = [i]
        let (_, signedOut) = await b.attempt(i, engine: e, openPR: false)
        XCTAssertNotNil(signedOut, "with nothing in hand it goes on to the sign-in check")
        b.live[i.id] = Live()
        let (ok, bad) = await b.attempt(i, engine: e, openPR: false)
        XCTAssertFalse(ok); XCTAssertNil(bad, "it turns back before anything else"); XCTAssertEqual(b.stage(i), .open)
    }

    @MainActor func testAFixThatDidNotGoOutIsSentAgain() async {
        let b = Board(store: nil), e = Engine(kind: .claude, model: "haiku"), i = issue(1), looked = issue(2), stranger = issue(3, association: "NONE")
        b.issues = [i, looked, stranger]
        for x in b.issues { b.set(x) { $0.stage = .ready; $0.patch = Patch(dir: "/nowhere", files: ["a"], diff: "", summary: "", base: "b", tree: "t") } }
        XCTAssertEqual(b.unsent(in: nil), [], "a fix kept for a look is not sent by itself")
        b.github = GitHub(token: "x"); b.me = .init(login: "you", id: 1)
        let was = GitHub.waits; GitHub.waits = [0, 0, 0]; URLProtocol.registerClass(GitHubDown.self)
        defer { GitHub.waits = was; URLProtocol.unregisterClass(GitHubDown.self) }
        let bad = await b.openPR(i, engine: e); _ = await b.openPR(stranger, engine: e)
        XCTAssertNotNil(bad); XCTAssertEqual(b.stage(i), .ready, "the fix is kept")
        XCTAssertEqual(b.unsent(in: nil), [i], "only ours, and only the one that failed")
    }

    func testHowATryEnds() {
        XCTAssertEqual(Brief.read("x\nRESULT: part - the web half").end, .part)
        XCTAssertEqual(Brief.read("x\nRESULT: done - web/a.css line 4 has it").end, .done("web/a.css line 4 has it"))
        XCTAssertEqual(Brief.read("x\nRESULT: done").end, .fixed, "done without proof does not count")
        XCTAssertEqual(Brief.read("RESULT: stuck - needs a store account").person, "needs a store account")
        XCTAssertTrue(Brief.readDone("CLOSE: a.css line 4").close)
        for no in ["KEEP: the Mac half is missing", "CLOSE:", "", "CLOSE: a.css\nKEEP: not sure"] { XCTAssertFalse(Brief.readDone(no).close, no) }
    }

    @MainActor func testParkedIssuesComeBack() {
        let b = Board(store: nil), t = Date(); b.issues = [issue(1)]
        b.park(b.issues[0], "stuck", broke: false); XCTAssertEqual(b.stage(b.issues[0]), .person)
        b.wake(t + 86_400); XCTAssertEqual(b.stage(b.issues[0]), .person)
        b.wake(t + 8 * 86_400); XCTAssertEqual(b.stage(b.issues[0]), .open)
        XCTAssertTrue(b.hard(b.issues[0]))
        XCTAssertGreaterThan(Board.nextTry(3, broke: false, now: t), Board.nextTry(1, broke: false, now: t))
        b.set(b.issues[0]) { $0.stage = .person; $0.again = nil; $0.note = "You turned this fix down." }
        b.wake(t + 900 * 86_400); XCTAssertEqual(b.stage(b.issues[0]), .person, "a no from a person stays a no")
    }

    func testReadsThePlanFromClaudesOwnWords() throws {
        let line = #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","resetsAt":1797965400,"rateLimitType":"five_hour","isUsingOverage":false,"unifiedWindows":{"five_hour":{"utilization":0.13,"resetsAt":1797965400},"seven_day":{"utilization":0.29,"resetsAt":1798480800}}}}"#
        func read(_ s: String, _ now: Date) throws -> Usage { try XCTUnwrap(Usage.read(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any]), now: now)) }
        let now = Date(timeIntervalSince1970: 1797950000), u = try read(line, now)
        XCTAssertEqual(u.five?.used, 0.13); XCTAssertEqual(u.week?.used, 0.29); XCTAssertNil(u.shut)
        XCTAssertNil(Usage.read(["type": "result"]))
        XCTAssertNotNil(try read(line.replacingOccurrences(of: #""status":"allowed""#, with: #""status":"rejected""#), now).shut)
        let old = try read(#"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed_warning","resetsAt":1797965400,"rateLimitType":"five_hour","utilization":0.8}}"#, now)
        XCTAssertEqual(u.merged(with: old).five?.used, 0.8); XCTAssertEqual(u.merged(with: old).week?.used, 0.29)
    }

    func testSlowsThenRestsThenCarriesOn() {
        let t = Date(), r = t + 3600, w = t + 5 * 86_400
        func room(_ a: Double, _ b: Double, shut: Date? = nil) -> Usage.Room { Usage(five: .init(used: a, resets: r), week: .init(used: b, resets: w), shut: shut).room(five: 85, week: 95, now: t) }
        XCTAssertEqual(room(0.2, 0.3), .full); XCTAssertEqual(room(0.8, 0.3), .one)
        XCTAssertEqual(room(0.85, 0.3), .none(until: r, why: "85% of the 5-hour limit is used."))
        XCTAssertEqual(room(0.9, 0.96), .none(until: w, why: "96% of the weekly limit is used."), "the later one counts")
        XCTAssertEqual(room(0.1, 0.1, shut: r), .none(until: r, why: "Claude's limit is used up."))
        XCTAssertEqual(Usage(five: .init(used: 0.99, resets: r)).room(five: 85, week: 95, now: r + 1), .full, "it has reset")
        XCTAssertTrue(Usage(week: .init(used: 0.5, resets: t + 6 * 86_400)).ahead(now: t)); XCTAssertFalse(Usage(week: .init(used: 0.2, resets: t + 6 * 86_400)).ahead(now: t))
    }

    func testPicksTheModel() {
        let e = Engine(kind: .claude, model: EngineKind.auto)
        XCTAssertEqual([1, 2, 3].map { e.at($0).model }, ["haiku", "sonnet", EngineKind.opus]); XCTAssertEqual(e.at(nil).model, "sonnet")
        XCTAssertEqual(e.at(3, thrifty: true).model, "sonnet"); XCTAssertEqual(e.at(1, thrifty: true).model, "haiku")
        XCTAssertTrue(e.at(1).climbs); XCTAssertFalse(e.at(3).climbs); XCTAssertEqual(e.at(1).top.model, EngineKind.opus)
        let own = Engine(kind: .claude, model: "haiku"); XCTAssertEqual(own.at(3).model, "haiku", "a picked model is kept"); XCTAssertEqual(own.top.model, "haiku")
        XCTAssertEqual(Brief.readSort(#"[{"n":1,"kind":"code","level":3}]"#, count: 1)[0]?.level, 3)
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

    /// A list shows the title without the tag of whatever filed it, and never an empty one.
    func testShownTitle() {
        func shown(_ t: String) -> String { Issue(repo: "you/harbour", number: 1, title: t, body: "").shown }
        XCTAssertEqual(shown("(Note \"Coda\") Needs splash screen"), "Needs splash screen")
        XCTAssertEqual(shown("[tripwire] CI failing: Tests #41"), "CI failing: Tests #41")
        XCTAssertEqual(shown("Dark mode (Note \"x\") flashes"), "Dark mode (Note \"x\") flashes")
        XCTAssertEqual(shown("(Note \"Coda\")"), "(Note \"Coda\")")
    }
}
