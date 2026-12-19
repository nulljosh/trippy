import XCTest
@testable import TripwireCore

/// Stands in for an Ollama server, so the whole local path runs without loading a model.
final class FakeOllama: URLProtocol {
    static var answers: [String] = []
    static var asked = 0
    override class func canInit(with r: URLRequest) -> Bool { r.url?.host == "fake.ollama" }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        let body: Any = request.url!.path == "/api/tags" ? ["models": [["name": "samantha-mistral:7b"], ["name": "nomic-embed-text"]]]
            : ["message": ["content": Self.answers[min(Self.asked, Self.answers.count - 1)]]]
        if request.url!.path == "/api/chat" { Self.asked += 1 }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class OllamaTests: XCTestCase {
    let ollama = Ollama(host: "http://fake.ollama", model: "samantha-mistral:7b")
    var dir = ""

    override func setUp() async throws {
        URLProtocol.registerClass(FakeOllama.self); FakeOllama.asked = 0
        dir = NSTemporaryDirectory() + "tw-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try "function greet() {\n  return 'helo'\n}\n".write(toFile: dir + "/greet.js", atomically: true, encoding: .utf8)
        try "unrelated\n".write(toFile: dir + "/other.js", atomically: true, encoding: .utf8)
        try await Shell.must("git", ["init", "-q"], in: dir); try await Shell.must("git", ["add", "-A"], in: dir)
    }
    override func tearDown() { URLProtocol.unregisterClass(FakeOllama.self); try? FileManager.default.removeItem(atPath: dir) }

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
    func testReadsTheAnswerFromAGitHubLog() throws {
        let log = "2026-12-19T05:00:00Z echo \"ANSWER:$(jq)\"\n2026-12-19T05:01:00Z ANSWER:\(Data(good.utf8).base64EncodedString())\n2026-12-19T05:01:01Z Post job"
        XCTAssertEqual(try GitHub.answer(log), good)
        XCTAssertThrowsError(try GitHub.answer("no answer here"))
    }
    func testOnlyALocalModelIsProofread() {
        XCTAssertNotNil(Engine(kind: .ollama, model: "m", proof: .init(model: "sonnet")).proof)
        XCTAssertNil(Engine(kind: .claude, model: "opus", proof: .init(model: "sonnet")).proof)
    }
    func testSaysItNeedsAPerson() async throws {
        FakeOllama.answers = ["RESULT: person - needs a screenshot"]
        let a = try await ollama.fix(prompt, in: dir) { _ in }
        XCTAssertEqual(Brief.read(a).person, "needs a screenshot")
    }
}
