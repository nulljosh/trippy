import XCTest
@testable import TripwireCore

/// Stands in for github.com and api.github.com, so signing in is tested without an account or a network.
final class FakeGitHub: URLProtocol {
    struct Answer { var code = 200; var headers: [String: String] = [:]; var body: Any = [String: Any](); var down: URLError.Code? }
    static var reply: (URLRequest, [String: Any]) -> Answer = { _, _ in Answer() }
    static var asked: [(path: String, host: String, auth: String?, body: [String: Any])] = []
    static let lock = NSLock()
    override class func canInit(with r: URLRequest) -> Bool { ["github.com", "api.github.com"].contains(r.url?.host ?? "") }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        var d = request.httpBody ?? Data()
        if let s = request.httpBodyStream { s.open(); var b = [UInt8](repeating: 0, count: 4096); while case let n = s.read(&b, maxLength: 4096), n > 0 { d.append(b, count: n) }; s.close() }
        let body = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
        let a: Answer = Self.lock.withLock {
            Self.asked.append((request.url!.path, request.url!.host!, request.value(forHTTPHeaderField: "Authorization"), body))
            return Self.reply(request, body)
        }
        if let down = a.down { client?.urlProtocol(self, didFailWithError: URLError(down)); return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: a.code, httpVersion: nil, headerFields: a.headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: a.body))
        client?.urlProtocolDidFinishLoading(self)
    }
}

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

final class MemoryStore: TokenStore {
    var value: String?; var works = true
    init(_ v: String? = nil) { value = v }
    func read() -> String? { value }
    func write(_ v: String) -> Bool { if works { value = v.isEmpty ? nil : v }; return works }
}

func issue(_ n: Int = 1, _ title: String = "T", body: String = "", labels: [String] = [], association: String = "OWNER") -> Issue {
    Issue(repo: "a/b", number: n, title: title, body: body, labels: labels, association: association)
}

extension XCTestCase {
    /// A new empty folder that is gone again after the test.
    func temporaryFolder() throws -> String {
        let d = NSTemporaryDirectory() + "tw-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: d) }
        return d
    }

    /// git with a throwaway name, so a test never depends on how this machine is set up.
    @discardableResult func git(_ a: String..., in dir: String) async throws -> String {
        try await Shell.must("git", ["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"] + a, in: dir)
    }

    /// Puts FakeGitHub in front of the network, with no waiting between retries, until the test ends.
    func fakeGitHub() {
        let was = GitHub.waits; GitHub.waits = [0, 0, 0]
        URLProtocol.registerClass(FakeGitHub.self); FakeGitHub.asked = []; FakeGitHub.reply = { _, _ in FakeGitHub.Answer() }; GitHub.proofs.clear()
        addTeardownBlock { GitHub.waits = was; URLProtocol.unregisterClass(FakeGitHub.self) }
    }
}
