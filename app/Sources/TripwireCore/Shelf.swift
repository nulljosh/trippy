#if os(macOS)
import Foundation

/// One copy of each project's newest code, kept between fixes. Getting the code again only downloads what changed, and every fix
/// still gets a folder and a .git of its own, which reads the shared files where they are.
actor Shelf {
    static let shared = Shelf(root: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Tripwire").path)
    let root: String
    init(root: String) { self.root = root }
    private var last: [String: Task<Void, Never>] = [:]   // one download at a time for each project

    /// Puts the newest code of `branch`, or of the main branch, into `dir` and returns its commit.
    func checkout(_ url: String, name: String, branch: String? = nil, into dir: String, git: [String] = [], env: [String: String] = [:]) async throws -> String {
        let before = last[name], store = "\(root)/repos/\(name).git"
        let job = Task {
            await before?.value
            return try await Self.shelved(url, store, busy: Self.used(root, name), branch, dir, git, env)
        }
        last[name] = Task { _ = try? await job.value }
        do { return try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() } }
        catch {
            try Task.checkCancellation()
            // A shared copy that went bad must not stop a fix. If GitHub is the trouble, this says so.
            try? FileManager.default.removeItem(atPath: dir)
            if !Self.used(root, name) { try? FileManager.default.removeItem(atPath: store) }
            try await Shell.must("git", git + ["clone", "--quiet", "--depth", "1"] + (branch.map { ["--branch", $0] } ?? []) + [url, dir], env: env, timeout: 600)
            return try await Self.line(["rev-parse", "HEAD"], dir)
        }
    }

    private static func line(_ args: [String], _ dir: String) async throws -> String {
        try await Shell.must("git", args, in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Fixes that wait for a person still read from the shared copy, so it has to stay.
    static func used(_ root: String, _ name: String) -> Bool {
        ((try? FileManager.default.contentsOfDirectory(atPath: root + "/work")) ?? []).contains { $0.hasPrefix(name + "-") }
    }

    private static func shelved(_ url: String, _ store: String, busy: Bool, _ branch: String?, _ dir: String, _ git: [String], _ env: [String: String]) async throws -> String {
        let fm = FileManager.default
        // Old versions of files pile up in it, so it starts over once a month.
        if !busy, let made = try? fm.attributesOfItem(atPath: store)[.creationDate] as? Date, made.timeIntervalSinceNow < -30 * 86_400 { try fm.removeItem(atPath: store) }
        if !fm.fileExists(atPath: store + "/HEAD") {
            try fm.createDirectory(atPath: store, withIntermediateDirectories: true)
            try await Shell.must("git", ["init", "--quiet", "--bare"], in: store)
            try await Shell.must("git", ["config", "gc.auto", "0"], in: store)   // nothing is tidied away under a fix that needs it
        }
        // The name it is kept under lets GitHub see what is here already, so only the difference is sent.
        let kept = branch == nil ? "refs/trippy/main" : "refs/trippy/pull"
        try await Shell.must("git", git + ["fetch", "--quiet", "--no-tags", "--depth", "1", url, "+\(branch.map { "refs/heads/" + $0 } ?? "HEAD"):\(kept)"], in: store, env: env, timeout: 600)
        let commit = try await line(["rev-parse", kept], store)
        try await Shell.must("git", ["init", "--quiet", dir])
        try "\(store)/objects\n".write(toFile: dir + "/.git/objects/info/alternates", atomically: true, encoding: .utf8)
        try fm.copyItem(atPath: store + "/shallow", toPath: dir + "/.git/shallow")
        try await Shell.must("git", ["checkout", "--quiet", "--detach", commit], in: dir, timeout: 600)
        return commit
    }
}
#endif
