#if os(macOS)
import Foundation

/// One issue, from a fresh clone to a pull request. The model only ever sees the clone; the GitHub token stays out here.
public struct Fixer: Sendable {
    public let github: GitHub, token: String, me: GitHub.User, engine: Engine
    public init(github: GitHub, token: String, me: GitHub.User, engine: Engine) { self.github = github; self.token = token; self.me = me; self.engine = engine }

    public enum Outcome: Sendable { case ready(Patch), person(String) }

    public static var workRoot: String {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Tripwire/work").path
    }

    /// git asks this for the password, so the token is never in a URL, an argument or the clone's config.
    static let credential = ["-c", "credential.helper=", "-c", "credential.helper=!f() { echo username=x-access-token; echo \"password=$TRIPWIRE_TOKEN\"; }; f"]
    var gitEnv: [String: String] { ["TRIPWIRE_TOKEN": token] }

    /// Paths a model's change may never carry into a pull request.
    public static func refuse(_ files: [String]) -> String? {
        for f in files {
            let n = (f as NSString).lastPathComponent.lowercased()
            if f.hasPrefix(".github/workflows/") { return "The fix edits a CI workflow (\(f)), so a person should make it." }
            if f.hasPrefix(".claude/") || f == ".mcp.json" { return "The fix edits agent settings (\(f)), so a person should make it." }
            if n == ".env" || n.hasPrefix(".env.") && n != ".env.example" || ["p8", "p12", "pem", "key", "mobileprovision"].contains((n as NSString).pathExtension) { return "The fix touches a secret (\(f))." }
        }
        return nil
    }

    public func work(_ issue: Issue, log: @escaping @Sendable (String) -> Void) async throws -> Outcome {
        if engine.onGitHub, try await github.isPrivate(issue.repo) { return .person("This repo is private, and Samantha's GitHub machine keeps public logs. Pick Claude Code for it.") }
        var failing: String?
        if let run = issue.failingRun {
            log("Reading the failing log")
            failing = try await github.failedLog(issue.repo, run: run)
            if failing == nil { return .person("GitHub no longer has the log of the failing run.") }
        }
        let dir = Self.workRoot + "/\(issue.repo.replacingOccurrences(of: "/", with: "-"))-\(issue.number)"
        try? FileManager.default.removeItem(atPath: dir)
        try FileManager.default.createDirectory(atPath: Self.workRoot, withIntermediateDirectories: true)
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(atPath: dir) } }

        log("Getting the code")
        try await Shell.must("git", Self.credential + ["clone", "--quiet", "--depth", "1", "https://github.com/\(issue.repo).git", dir], env: gitEnv, timeout: 600)

        let base = try await Shell.must("git", ["rev-parse", "HEAD"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)

        if engine.kind != .ollama { log("\(engine.label) is on it") }
        let comments = try await github.comments(issue)
        var out: Outcome
        do {
            out = try await Self.collect(dir, try await engine.fix(Brief.fix(issue, comments: comments, log: failing, room: engine.room), in: dir, log: log), base: base)
        } catch let t as Trouble where engine.proof != nil && !t.stops && !Task.isCancelled { out = .person(t.text) }
        if let proof = engine.proof?.engine, let name = engine.proof?.name {
            switch out {
            case .ready(let patch):
                log("\(name) is proofreading it")
                out = try await Self.collect(dir, try await proof.fix(Brief.proof(issue, diff: patch.diff, summary: patch.summary), in: dir, log: log), base: base)
            case .person(let why):
                // A small model giving up says little about the issue, so the proofreader has a go before a person is asked.
                log("\(engine.label) could not do it: \(why)"); log("\(name) is taking over")
                try await Shell.must("git", ["reset", "--quiet", "--hard", base], in: dir)
                out = try await Self.collect(dir, try await proof.fix(Brief.fix(issue, comments: comments, log: failing, room: proof.room), in: dir, log: log), base: base)
                if case .ready(var p) = out { p.by = proof.label; out = .ready(p) }
            }
        }
        if case .ready = out { keep = true }
        return out
    }

    /// Same checkout, same issue, with what a person said was wrong. Unless the new try is a good one, the checkout goes back to the old fix.
    public func again(_ patch: Patch, for issue: Issue, note: String, log: @escaping @Sendable (String) -> Void) async throws -> Outcome {
        guard let base = patch.base, let tree = patch.tree else { throw Trouble("This fix was made by an older Trippy. Throw it away and press Fix.") }
        try await Self.restore(patch.dir, tree)   // a try cut short last time may have left files behind
        log("\(engine.label) is trying again")
        do {
            let answer = try await engine.fix(Brief.again(issue, diff: patch.diff, summary: patch.summary, note: note, room: engine.room), in: patch.dir, log: log)
            let out = try await Self.collect(patch.dir, answer, base: base, before: tree)
            if case .person = out { try await Self.restore(patch.dir, tree) }
            return out
        } catch { try? await Self.restore(patch.dir, tree); throw error }
    }

    /// Puts the checkout back exactly as it was. Detached, because it must finish even when the person pressed Stop.
    static func restore(_ dir: String, _ tree: String) async throws {
        try await Task.detached {
            try await Shell.must("git", ["add", "-A"], in: dir)
            try await Shell.must("git", ["read-tree", "--reset", "-u", tree], in: dir)
        }.value
    }

    /// Every path the fix touches. Renames are split, so moving a workflow still shows the workflow.
    static func files(_ dir: String, _ base: String, _ tree: String) async throws -> [String] {
        try await Shell.must("git", ["-c", "core.quotepath=off", "diff", "--no-renames", "--name-only", base, tree], in: dir).split(separator: "\n").map(String.init)
    }

    /// Reads what the engine left in the checkout and decides what it amounts to.
    static func collect(_ dir: String, _ answer: String, base: String, before: String? = nil) async throws -> Outcome {
        let (summary, person) = Brief.read(answer)
        try await Shell.must("git", ["add", "-A"], in: dir)
        let tree = try await Shell.must("git", ["write-tree"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
        let files = try await files(dir, base, tree)
        if files.isEmpty || tree == before { return .person(person ?? (summary.isEmpty ? "The model changed nothing." : String(summary.suffix(300)))) }
        if let person { return .person(person) }  // it changed something and still says it is not settled
        if let no = refuse(files) { return .person(no) }
        let diff = try await Shell.must("git", ["diff", "--no-color", "--no-ext-diff", base, tree], in: dir)
        return .ready(Patch(dir: dir, files: files, diff: String(diff.prefix(200_000)), summary: summary, base: base, tree: tree))
    }

    /// A commit of exactly the files the person was shown, whatever the checkout looks like now.
    static func commit(_ patch: Patch, message: String, me: GitHub.User) async throws -> String {
        guard let base = patch.base, let tree = patch.tree else { throw Trouble("This fix was made by an older Trippy. Throw it away and press Fix.") }
        let files = try await files(patch.dir, base, tree)
        guard !files.isEmpty else { throw Trouble("There is nothing in this fix to send.") }
        if let no = refuse(files) { throw Trouble(no) }
        let who = ["-c", "user.name=\(me.login)", "-c", "user.email=\(me.id)+\(me.login)@users.noreply.github.com"]
        return try await Shell.must("git", who + ["commit-tree", tree, "-p", base, "-m", message], in: patch.dir).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func open(_ patch: Patch, for issue: Issue) async throws -> URL {
        let base = try await github.defaultBranch(issue.repo)
        // A branch with this name may be left from a pull request someone closed. Never push over it.
        let stamp = String(Int(Date().timeIntervalSince1970), radix: 36)
        let branch = "tripwire/issue-\(issue.number)-\(stamp)"
        let title = Self.title(issue)
        let commit = try await Self.commit(patch, message: "\(title) (#\(issue.number))", me: me)
        try await Shell.must("git", Self.credential + ["-c", "core.hooksPath=/dev/null", "push", "--quiet", "https://github.com/\(issue.repo).git", "\(commit):refs/heads/\(branch)"], in: patch.dir, env: gitEnv, timeout: 300)
        let body = "\(patch.summary)\n\nFixes #\(issue.number)\n\nWritten by \(patch.by ?? engine.label + (engine.proof.map { " and checked by \($0.engine.label)" } ?? "")) through [Trippy](https://tripwire.jaybulb.com). Read it before you merge."
        let url = try await github.openPR(issue.repo, branch: branch, base: base, title: title, body: body)
        try? FileManager.default.removeItem(atPath: patch.dir)
        return url
    }

    static func title(_ issue: Issue) -> String {
        let t = issue.title.replacingOccurrences(of: "[tripwire] CI failing:", with: "CI:").replacing(/^\(Note "[^"]*"\)\s*/, with: "").trimmingCharacters(in: .whitespaces)
        return "Fix: " + (t.count > 90 ? String(t.prefix(87)) + "..." : t)
    }
}
#endif
