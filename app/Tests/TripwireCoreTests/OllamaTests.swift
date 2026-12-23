import XCTest
@testable import TripwireCore

/// The local model path, without loading a model.
final class OllamaTests: XCTestCase {
    let ollama = Ollama(host: "http://fake.ollama", model: "samantha-mistral:7b")

    var dir = ""

    override func setUp() async throws {
        URLProtocol.registerClass(FakeOllama.self); FakeOllama.asked = 0
        dir = try temporaryFolder()
        try "function greet() {\n  return 'helo'\n}\n".write(toFile: dir + "/greet.js", atomically: true, encoding: .utf8)
        try "unrelated\n".write(toFile: dir + "/other.js", atomically: true, encoding: .utf8)
        try await git("init", "-q", in: dir); try await git("add", "-A", in: dir)
    }

    override func tearDown() { URLProtocol.unregisterClass(FakeOllama.self) }

    let good = "FILE: greet.js\n<<<<<<< SEARCH\n  return 'helo'\n=======\n  return 'hello'\n>>>>>>> REPLACE\n\nFixed the typo.\nRESULT: fixed"

    var prompt: String { Brief.fix(Issue(repo: "a/b", number: 1, title: "Typo in `greet`", body: "says helo"), comments: [], log: nil) }

    func testModels() async {
        let m = await ollama.models()
        XCTAssertEqual(m, ["samantha-mistral:7b"])
    }

    func testPicksTheRightFile() { XCTAssertEqual(FilePicker.pick(prompt, files: ["other.js", "greet.js"], in: dir).map(\.name), ["greet.js"]) }

    func testALongFileIsCutToThePartsThatMatter() {
        let src = (0..<900).map { $0 == 500 ? "func tideTable() {}" : "line \($0)" }.joined(separator: "\n")
        let cut = FilePicker.excerpt(src, names: ["tideTable"], words: [], room: 2000)
        XCTAssertTrue(cut.contains("line 499\nfunc tideTable() {}\nline 501"))
        XCTAssertTrue(cut.hasPrefix(FilePicker.gap) && cut.hasSuffix(FilePicker.gap) && cut.utf8.count <= 2000)
        XCTAssertEqual(FilePicker.excerpt("short", names: [], words: [], room: 100), "short")
    }

    func testFixes() async throws {
        FakeOllama.answers = [good]
        let a = try await ollama.fix(prompt, in: dir) { _ in }
        XCTAssertEqual(Brief.read(a).summary, "Fixed the typo.")
        XCTAssertTrue(try String(contentsOfFile: dir + "/greet.js").contains("'hello'"))
    }

    func testAsksAgainWhenEditsDoNotFit() async throws {
        FakeOllama.answers = [good.replacingOccurrences(of: "  return 'helo'", with: "return nothing like it"), good]
        _ = try await ollama.fix(prompt, in: dir) { _ in }
        XCTAssertEqual(FakeOllama.asked, 2)
        XCTAssertTrue(try String(contentsOfFile: dir + "/greet.js").contains("'hello'"))
    }

    func testTheChangeSoFarHasEditsAndNewFiles() async throws {
        let i = Issue(repo: "you/live-test-\(UUID().uuidString.prefix(6))", number: 7, title: "t", body: "")
        let at = Fixer.folder(i); defer { try? FileManager.default.removeItem(atPath: at) }
        var none = await Fixer.soFar(i); XCTAssertNil(none)
        try FileManager.default.createDirectory(atPath: Fixer.workRoot, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: dir, toPath: at)
        try await git("commit", "-qm", "first", in: at)
        none = await Fixer.soFar(i); XCTAssertEqual(none, "")
        try "function greet() {\n  return 'hello'\n}\n".write(toFile: at + "/greet.js", atomically: true, encoding: .utf8)
        try "new\n".write(toFile: at + "/added.js", atomically: true, encoding: .utf8)
        let found = await Fixer.soFar(i); let files: [DiffFile] = DiffFile.parse(found ?? "")
        XCTAssertEqual(files.map(\.name), ["greet.js", "added.js"])
        XCTAssertTrue(files[0].added == 1 && files[0].removed == 1)
    }

    func testThreeMissesInARowBenchSamanthaForADay() {
        let old = Bench.store; defer { Bench.store = old }
        Bench.store = UserDefaults(suiteName: "bench-\(UUID().uuidString)")!
        Bench.note(hit: false); Bench.note(hit: false); XCTAssertFalse(Bench.sitting())
        Bench.note(hit: true); Bench.note(hit: false); Bench.note(hit: false); XCTAssertFalse(Bench.sitting())
        Bench.note(hit: false); XCTAssertTrue(Bench.sitting())
        XCTAssertFalse(Bench.sitting(now: Date(timeIntervalSinceNow: 90_000)))   // a day later she gets one try
        Bench.note(hit: false); XCTAssertTrue(Bench.sitting())
    }

    func testReadsTheAnswerFromAGitHubLog() throws {
        let log = "2026-12-19T05:00:00Z echo \"ANSWER:$(jq)\"\n2026-12-19T05:01:00Z ANSWER:\(Data(good.utf8).base64EncodedString())\n2026-12-19T05:01:01Z Post job"
        XCTAssertEqual(try GitHub.answer(log), good)
        XCTAssertThrowsError(try GitHub.answer("no answer here"))
    }

    func testSaysItNeedsAPerson() async throws {
        FakeOllama.answers = ["RESULT: person - needs a screenshot"]
        let a = try await ollama.fix(prompt, in: dir) { _ in }
        XCTAssertEqual(Brief.read(a).person, "needs a screenshot")
    }

    func testEdits() throws {
        let d = try temporaryFolder()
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

    func testLocalModelNeedsRoom() {
        XCTAssertNotNil(LocalModel.noRoom(8)); XCTAssertNil(LocalModel.noRoom(16))
        XCTAssertEqual(Ollama.pullStep("{\"status\":\"pulling x\",\"total\":200,\"completed\":50}"), .init(status: "pulling x", share: 0.25))
        XCTAssertEqual(Ollama.pullStep("{\"error\":\"no such model\"}")?.error, "no such model")
        XCTAssertTrue(Ollama(host: "http://localhost:11434/", model: "").onThisMac)
        XCTAssertFalse(Ollama(host: "http://mini.local:11434", model: "").onThisMac)
    }
}
