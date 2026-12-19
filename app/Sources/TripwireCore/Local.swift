#if os(macOS)
import Foundation

/// Models that run on this Mac for free.
public struct LocalModel: Identifiable, Sendable, Equatable {
    public let id: String, title: String, detail: String, size: String, memory: Int

    /// Samantha codes with Qwen2.5-Coder until her own fine-tune is released (github.com/nulljosh/turing).
    /// When it is, change these ids to its hf.co/... name and everything else follows.
    public static let samantha = [
        LocalModel(id: "qwen2.5-coder:7b", title: "Samantha", detail: "Qwen2.5-Coder 7B. The one to start with.", size: "4.7 GB", memory: 16),
        LocalModel(id: "qwen2.5-coder:3b", title: "Samantha Small", detail: "Qwen2.5-Coder 3B. Quicker, for small fixes.", size: "1.9 GB", memory: 16),
        LocalModel(id: "qwen2.5-coder:14b", title: "Samantha Large", detail: "Qwen2.5-Coder 14B. Better fixes, slower.", size: "9 GB", memory: 32),
    ]
    public static func named(_ id: String) -> LocalModel? { samantha.first { $0.id == id } }

    public static var macMemory: Int { Int(ProcessInfo.processInfo.physicalMemory >> 30) }
    /// The same rule as Samantha's own ram_guard.py: a model on a Mac with under 16 GB freezes it.
    public static func noRoom(_ gb: Int = macMemory) -> String? {
        gb >= 16 ? nil : "This Mac has \(gb) GB of memory, and a local model needs 16. In Settings, run it on GitHub, enter the address of a bigger machine running Ollama, or pick Claude Code or Codex."
    }
}

extension Ollama {
    public static let app = "/Applications/Ollama.app"
    public static var installed: Bool { FileManager.default.fileExists(atPath: app) || Shell.find("ollama") != nil }

    /// Starts Ollama in the background and waits for it to answer.
    static func start() async {
        if FileManager.default.fileExists(atPath: app) { _ = try? await Shell.run("open", ["-g", "-j", app]) }
        else { Task.detached { _ = try? await Shell.run("ollama", ["serve"], timeout: 60 * 60 * 24 * 30) } }
        for _ in 0..<20 {
            if await Ollama(host: home, model: "").models() != nil { return }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    /// Downloads a model, reporting how far along it is from 0 to 1.
    public func pull(_ name: String, progress: @escaping @Sendable (Double, String) -> Void) async throws {
        guard let u = URL(string: host + "/api/pull") else { throw Trouble("That Ollama address does not look right.") }
        var r = URLRequest(url: u, timeoutInterval: 600)
        r.httpMethod = "POST"; r.httpBody = try JSONSerialization.data(withJSONObject: ["model": name, "stream": true] as [String: Any])
        let (bytes, _) = try await URLSession.shared.bytes(for: r)
        var done = false
        for try await line in bytes.lines {
            guard let s = Self.pullStep(line) else { continue }
            if let e = s.error { throw Trouble("Ollama could not get \(name): \(e)") }
            if s.status == "success" { done = true }
            progress(s.share, s.status)
        }
        guard done else { throw Trouble("The download of \(name) stopped early. Press Get to carry on where it left off.") }
    }

    struct PullStep: Equatable { var status = "", share = 0.0, error: String? }
    static func pullStep(_ line: String) -> PullStep? {
        struct L: Decodable { let status: String?; let total: Double?; let completed: Double?; let error: String? }
        guard let l = try? JSONDecoder().decode(L.self, from: Data(line.utf8)) else { return nil }
        return PullStep(status: l.status ?? "", share: (l.total ?? 0) > 0 ? (l.completed ?? 0) / l.total! : 0, error: l.error)
    }

    public func delete(_ name: String) async throws {
        guard let u = URL(string: host + "/api/delete") else { throw Trouble("That Ollama address does not look right.") }
        var r = URLRequest(url: u, timeoutInterval: 30)
        r.httpMethod = "DELETE"; r.httpBody = try JSONSerialization.data(withJSONObject: ["model": name])
        let (_, res) = try await URLSession.shared.data(for: r)
        guard (res as? HTTPURLResponse)?.statusCode == 200 else { throw Trouble("Ollama could not remove \(name).") }
    }
}

/// What Settings shows: is Ollama here, which models it has, and what is downloading.
@MainActor public final class LocalSetup: ObservableObject {
    @Published public var models: [String] = []
    @Published public var running = false
    public private(set) var host = Ollama.home   // the machine this list came from
    @Published public var busy: String?      // the model id, or "ollama", being fetched
    @Published public var share = 0.0
    @Published public var trouble: String?
    var task: Task<Void, Never>?
    public init() {}

    public func look(_ host: String) async {
        let m = await Ollama(host: host, model: "").models()
        self.host = host; running = m != nil; models = m ?? []
    }
    public func has(_ id: String) -> Bool { models.contains(id) || models.contains(id + ":latest") }
    public func stop() { task?.cancel() }

    /// One press: install Ollama if it is missing, start it, then download the model.
    public func get(_ id: String, host: String, then: @escaping @MainActor () -> Void) {
        guard busy == nil else { return }
        trouble = nil; share = 0; busy = id
        task = Task {
            defer { busy = nil; task = nil }
            do {
                let o = Ollama(host: host, model: id)
                if o.onThisMac {
                    if let no = LocalModel.noRoom() { throw Trouble(no) }
                    if !Ollama.installed { busy = "ollama"; try await install(); busy = id; share = 0 }
                    if await o.models() == nil { await Ollama.start() }
                }
                guard await o.models() != nil else { throw Trouble("Ollama is not answering at \(host).") }
                try await o.pull(id) { s, _ in Task { @MainActor in if s > 0 { self.share = s } } }
                await look(host); then()
            } catch { if !Task.isCancelled { trouble = error.localizedDescription } }
        }
    }

    /// Removes it from the machine the list was read from, not from whatever is being typed in the address field.
    public func remove(_ id: String) async {
        do { try await Ollama(host: host, model: "").delete(id); await look(host) } catch { trouble = error.localizedDescription }
    }

    final class Watch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let tell: @Sendable (Double) -> Void
        var seen: NSKeyValueObservation?
        init(_ t: @escaping @Sendable (Double) -> Void) { tell = t }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            seen = task.progress.observe(\.fractionCompleted) { p, _ in self.tell(p.fractionCompleted) }
        }
    }

    /// Ollama's own download, kept only if it carries Ollama's signature.
    func install() async throws {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 14 else { throw Trouble("Ollama needs macOS 14 or later. Enter the address of another machine running it, or pick Claude Code or Codex.") }
        let watch = Watch { s in Task { @MainActor in self.share = s } }
        let (zip, _) = try await URLSession.shared.download(from: URL(string: "https://ollama.com/download/Ollama-darwin.zip")!, delegate: watch)
        let dir = NSTemporaryDirectory() + "tripwire-ollama-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dir); try? FileManager.default.removeItem(at: zip) }
        try await Shell.must("ditto", ["-x", "-k", zip.path, dir], timeout: 300)
        let app = dir + "/Ollama.app"
        let signed = try await Shell.run("codesign", ["--verify", "--deep", "--strict", "-R", "=anchor apple generic and certificate leaf[subject.OU] = \"3MU9H2V9Y9\"", app], timeout: 120)
        guard signed.code == 0 else { throw Trouble("That download is not signed by Ollama, so it was thrown away.") }
        try FileManager.default.moveItem(atPath: app, toPath: Ollama.app)
    }
}
#endif
