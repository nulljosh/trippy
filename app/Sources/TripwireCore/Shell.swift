#if os(macOS)
import Foundation

/// Runs a program and hands back what it printed. Cancelling the task stops the program.
public enum Shell {
    public struct Result: Sendable { public let code: Int32; public let out: String; public let err: String }

    /// Apps opened from the Dock get a bare PATH, so look where these tools really live.
    public static let path = ["\(NSHomeDirectory())/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    public static func find(_ tool: String) -> String? {
        path.map { $0 + "/" + tool }.first(where: FileManager.default.isExecutableFile)
    }

    /// Every program running right now, so none of them outlives the app.
    final class Running: @unchecked Sendable {
        private let lock = NSLock(); private var all: [ObjectIdentifier: Process] = [:]
        func add(_ p: Process) { lock.withLock { all[ObjectIdentifier(p)] = p } }
        func drop(_ p: Process) { lock.withLock { all[ObjectIdentifier(p)] = nil } }
        func stop() { for p in lock.withLock({ Array(all.values) }) where p.isRunning { p.terminate() } }
    }
    static let running = Running()
    public static func stopAll() { running.stop() }

    final class Box: @unchecked Sendable {
        let lock = NSLock(); var data = Data(); var pending = Data(); var timedOut = false
    }

    /// True inside work nobody is waiting on: what it runs goes after the people at this Mac, and gets twice as long.
    @TaskLocal public static var yielding = false

    public static func run(_ tool: String, _ args: [String], in dir: String? = nil, env extra: [String: String] = [:],
                           input: String? = nil, timeout: TimeInterval = 120, onLine: (@Sendable (String) -> Void)? = nil) async throws -> Result {
        guard let exe = tool.hasPrefix("/") ? tool : find(tool) else { throw Trouble("\(tool) is not installed on this Mac.", stops: true) }
        try Task.checkCancellation()
        signal(SIGPIPE, SIG_IGN)  // a tool that quits before reading its input must not take the app with it
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if yielding { p.qualityOfService = .utility }   // the people at this Mac go first, and what it starts itself inherits that
        let limit = yielding ? timeout * 2 : timeout
        if let dir { p.currentDirectoryURL = URL(fileURLWithPath: dir) }
        var env = ["HOME": NSHomeDirectory(), "USER": NSUserName(), "PATH": path.joined(separator: ":"), "LANG": "en_US.UTF-8",
                   "TMPDIR": NSTemporaryDirectory(), "GIT_TERMINAL_PROMPT": "0"]
        env.merge(extra) { $1 }
        p.environment = env
        let out = Pipe(), err = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardError = err
        p.standardInput = input == nil ? FileHandle.nullDevice as Any : inp
        let o = Box(), e = Box()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Result, Error>) in
                let group = DispatchGroup()
                func drain(_ pipe: Pipe, _ box: Box, lines: Bool) {
                    group.enter()
                    DispatchQueue.global().async {
                        while case let d = pipe.fileHandleForReading.availableData, !d.isEmpty {
                            box.data.append(d)
                            guard lines, let onLine else { continue }
                            box.pending.append(d)
                            while let i = box.pending.firstIndex(of: 10) {
                                onLine(String(decoding: box.pending[..<i], as: UTF8.self))
                                box.pending = Data(box.pending[(i + 1)...])
                            }
                        }
                        group.leave()
                    }
                }
                group.enter()
                p.terminationHandler = { running.drop($0); group.leave() }
                running.add(p)
                do { try p.run() } catch { running.drop(p); p.terminationHandler = nil; group.leave(); c.resume(throwing: error); return }
                if Task.isCancelled { p.terminate() }
                drain(out, o, lines: true); drain(err, e, lines: false)
                if let input {
                    DispatchQueue.global().async {
                        try? inp.fileHandleForWriting.write(contentsOf: Data(input.utf8))
                        try? inp.fileHandleForWriting.close()
                    }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + limit) { if p.isRunning { o.lock.withLock { o.timedOut = true }; p.terminate() } }
                group.notify(queue: .global()) {
                    if o.lock.withLock({ o.timedOut }) { c.resume(throwing: Trouble("\(tool) took longer than \(Int(limit / 60)) minutes, so it was stopped.")); return }
                    c.resume(returning: Result(code: p.terminationStatus, out: String(decoding: o.data, as: UTF8.self), err: String(decoding: e.data, as: UTF8.self)))
                }
            }
        } onCancel: { if p.isRunning { p.terminate() } }
    }

    /// Same, but a non-zero exit is an error.
    @discardableResult
    public static func must(_ tool: String, _ args: [String], in dir: String? = nil, env: [String: String] = [:], timeout: TimeInterval = 120) async throws -> String {
        let r = try await run(tool, args, in: dir, env: env, timeout: timeout)
        try Task.checkCancellation()
        guard r.code == 0 else { throw Trouble("\(tool) \(args.first ?? "") failed: " + String((r.err.isEmpty ? r.out : r.err).suffix(400)).trimmingCharacters(in: .whitespacesAndNewlines)) }
        return r.out
    }
}
#endif
