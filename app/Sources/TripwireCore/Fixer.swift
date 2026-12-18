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

        log("Cloning \(issue.repo)")
        try await Shell.must("git", Self.credential + ["clone", "--quiet", "--depth", "1", "https://github.com/\(issue.repo).git", dir], env: gitEnv, timeout: 600)

        log("\(engine.label) is on it")
        let answer = try await engine.fix(Brief.fix(issue, comments: try await github.comments(issue), log: failing), in: dir, log: log)
        let (summary, person) = Brief.read(answer)

        try await Shell.must("git", ["add", "-A"], in: dir)
        let files = try await Shell.must("git", ["-c", "core.quotepath=off", "diff", "--cached", "--name-only"], in: dir).split(separator: "\n").map(String.init)
        if files.isEmpty { return .person(person ?? (summary.isEmpty ? "The model changed nothing." : String(summary.suffix(300)))) }
        if let person { return .person(person) }  // it changed something and still says it is not settled
        if let no = Self.refuse(files) { return .person(no) }
        let diff = try await Shell.must("git", ["diff", "--cached", "--no-color", "--no-ext-diff"], in: dir)
        keep = true
        return .ready(Patch(dir: dir, files: files, diff: String(diff.prefix(200_000)), summary: summary))
    }

    public func open(_ patch: Patch, for issue: Issue) async throws -> URL {
        let base = try await github.defaultBranch(issue.repo)
        // A branch with this name may be left from a pull request someone closed. Never push over it.
        let stamp = String(Int(Date().timeIntervalSince1970), radix: 36)
        let branch = "tripwire/issue-\(issue.number)-\(stamp)"
        let who = ["-c", "user.name=\(me.login)", "-c", "user.email=\(me.id)+\(me.login)@users.noreply.github.com", "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgsign=false"]
        let title = Self.title(issue)
        if try await Shell.run("git", ["diff", "--cached", "--quiet"], in: patch.dir).code != 0 {  // already committed if an earlier push failed
            try await Shell.must("git", who + ["commit", "--quiet", "-m", "\(title) (#\(issue.number))"], in: patch.dir)
        }
        try await Shell.must("git", Self.credential + ["-c", "core.hooksPath=/dev/null", "push", "--quiet", "https://github.com/\(issue.repo).git", "HEAD:refs/heads/\(branch)"], in: patch.dir, env: gitEnv, timeout: 300)
        let body = "\(patch.summary)\n\nFixes #\(issue.number)\n\nWritten by \(engine.label) through [Tripwire](https://tripwire.jaybulb.com). Read it before you merge."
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
