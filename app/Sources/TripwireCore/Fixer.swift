#if os(macOS)
import Foundation

/// Samantha on a free GitHub machine can take six minutes to come up with nothing. After three misses in a row
/// the proofreader writes the fixes by itself, and she gets another go a day later.
public enum Bench {
    static let key = "samanthaMisses", at = "samanthaBenched", limit = 3
    public static var store = UserDefaults.standard
    public static func note(hit: Bool, now: Date = Date()) {
        let n = hit ? 0 : store.integer(forKey: key) + 1
        store.set(n, forKey: key); if n >= limit { store.set(now, forKey: at) }
    }
    public static func sitting(now: Date = Date()) -> Bool {
        guard store.integer(forKey: key) >= limit, let d = store.object(forKey: at) as? Date else { return false }
        if now.timeIntervalSince(d) < 86_400 { return true }
        store.set(limit - 1, forKey: key); return false   // one try, then back to the bench if it fails
    }
}

/// One issue, from a fresh clone to a pull request. The model only ever sees the clone; the GitHub token stays out here.
public struct Fixer: Sendable {
    public let github: GitHub, token: String, me: GitHub.User, engine: Engine
    public var facts: String?   // what App Store Connect says about this project's apps
    public init(github: GitHub, token: String, me: GitHub.User, engine: Engine, facts: String? = nil) { self.github = github; self.token = token; self.me = me; self.engine = engine; self.facts = facts }

    public enum Outcome: Sendable { case ready(Patch), done(String), person(String) }

    public static var workRoot: String {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Tripwire/work").path
    }

    /// git asks this for the password, so the token is never in a URL, an argument or the clone's config.
    static let credential = ["-c", "credential.helper=", "-c", "credential.helper=!f() { echo username=x-access-token; echo \"password=$TRIPWIRE_TOKEN\"; }; f"]
    var gitEnv: [String: String] { ["TRIPWIRE_TOKEN": token] }

    public static func refuse(_ files: [String]) -> String? { GitHub.refuse(files) }

    static func short(_ repo: String) -> String { repo.replacingOccurrences(of: "/", with: "-") }
    static func folder(_ issue: Issue) -> String { workRoot + "/\(short(issue.repo))-\(issue.number)" }

    /// The change as it stands, while it is still being written. Takes no lock, so it never gets in the way of the fix.
    static func soFar(_ issue: Issue) async -> String? {
        let dir = folder(issue)
        guard let d = try? await Shell.run("git", ["--no-optional-locks", "diff", "--no-color", "--no-ext-diff", "HEAD"], in: dir), d.code == 0 else { return nil }
        var out = d.out
        let new = (try? await Shell.run("git", ["--no-optional-locks", "ls-files", "--others", "--exclude-standard"], in: dir))?.out ?? ""
        for f in new.split(separator: "\n").prefix(8) {
            guard let t = try? String(contentsOfFile: dir + "/" + f, encoding: .utf8), t.utf8.count < 60_000 else { continue }
            let l = t.split(separator: "\n", omittingEmptySubsequences: false)
            out += "diff --git a/\(f) b/\(f)\n--- /dev/null\n+++ b/\(f)\n@@ -0,0 +1,\(l.count) @@\n" + l.map { "+" + $0 }.joined(separator: "\n") + "\n"
        }
        return String(out.prefix(100_000))
    }

    public func work(_ issue: Issue, step: @escaping @Sendable (Live.Step) -> Void = { _ in }, log: @escaping @Sendable (String) -> Void) async throws -> Outcome {
        // Her machine keeps public logs, so private code never goes there. The proofreader writes those fixes alone.
        if engine.onGitHub {
            let hidden = try await github.isPrivate(issue.repo)
            if hidden || Bench.sitting(), let other = engine.proof?.engine {
                var out = try await Fixer(github: github, token: token, me: me, engine: other, facts: facts).work(issue, step: step, log: log)
                if case .ready(var p) = out { p.by = other.label; out = .ready(p) }
                return out
            }
            if hidden { return .person("This repo is private, and Samantha's GitHub machine keeps public logs. Pick Claude Code for it.") }
        }
        var failing: String?
        if let run = issue.failingRun {
            log("Reading the failing log")
            failing = try await github.failedLog(issue.repo, run: run)
            if failing == nil { return .person("GitHub no longer has the log of the failing run.") }
        }
        let dir = Self.folder(issue)
        try? FileManager.default.removeItem(atPath: dir); _ = Self.takeKept(at: dir)
        try FileManager.default.createDirectory(atPath: Self.workRoot, withIntermediateDirectories: true)
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(atPath: dir) } }

        log("Getting the code")
        let base = try await Shelf.shared.checkout("https://github.com/\(issue.repo).git", name: Self.short(issue.repo), into: dir, git: Self.credential, env: gitEnv)

        if engine.kind != .ollama { log("\(engine.label) is on it") }
        step(.write)
        let comments = try await github.comments(issue)
        var out: Outcome
        do {
            out = try await Self.go(.fix, engine, Brief.fix(issue, comments: comments, log: failing, facts: facts, room: engine.room), in: dir, base: base, log: log)
        } catch let t as Trouble where (engine.proof != nil || engine.climbs) && !t.stops && !Task.isCancelled { out = .person(t.text) }
        if let proof = engine.proof?.engine, let name = engine.proof?.name {
            switch out {
            case .ready(let patch):
                if engine.onGitHub { Bench.note(hit: true) }
                step(.check); log("\(name) is proofreading it")
                out = try await Self.go(.proof, proof, Brief.proof(issue, diff: patch.diff, summary: patch.summary), in: dir, base: base, log: log)
            case .person(let why), .done(let why):
                if engine.onGitHub { Bench.note(hit: false) }
                // A small model giving up says little about the issue, so the proofreader has a go before a person is asked.
                log("\(engine.label) could not do it: \(Ask(why).question)"); log("\(name) is taking over")
                try await Shell.must("git", ["reset", "--quiet", "--hard", base], in: dir)
                out = try await Self.go(.takeover, proof, Brief.fix(issue, comments: comments, log: failing, facts: facts, room: proof.room), in: dir, base: base, log: log)
                step(.check)
                if case .ready(var p) = out { p.by = proof.label; out = .ready(p) }
            }
        }
        // Trippy picked a smaller model and it did not get there, so Opus has the last word. It starts clean.
        if engine.climbs, case .person(let why) = out {
            let top = engine.top
            log("\(engine.label) could not do it: \(Ask(why).question)"); log("\(top.label) is taking over")
            try await Shell.must("git", ["reset", "--quiet", "--hard", base], in: dir); try await Shell.must("git", ["clean", "-fdq"], in: dir)
            out = try await Self.go(.takeover, top, Brief.fix(issue, comments: comments, log: failing, facts: facts, room: top.room), in: dir, base: base, log: log)
            if case .ready(var p) = out { p.by = top.label; out = .ready(p) }
        }
        if case .done(let why) = out {
            log("Checking that it really is done")
            guard let reader = [engine.top, engine.proof?.engine].compactMap({ $0 }).first(where: { $0.kind == .claude }) else { return .person("It looks done already. \(why)") }
            let (close, words) = Brief.readDone(try await reader.look(Brief.done(issue, why: why, facts: facts), in: dir, log: log))
            if close { out = .done(words) }
            else {
                // The second look named what is missing, so write that rather than ask a person for it.
                let top = engine.top
                log("Not done yet: \(words)"); log("\(top.label) is writing the rest")
                try await Shell.must("git", ["reset", "--quiet", "--hard", base], in: dir); try await Shell.must("git", ["clean", "-fdq"], in: dir)
                let gap = comments + ["A second reading of the code found this issue is not done. Still missing: \(words)"]
                out = try await Self.go(.rest, top, Brief.fix(issue, comments: gap, log: failing, facts: facts, room: top.room), in: dir, base: base, log: log)
                if case .ready(var p) = out { p.by = top.label; out = .ready(p) }
                if case .done = out { out = .person("It looked done, but a second look says: \(words)") }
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
            let out = try await Self.go(.again, engine, Brief.again(issue, diff: patch.diff, summary: patch.summary, note: note, room: engine.room), in: patch.dir, base: base, before: tree, log: log)
            if case .ready = out {} else { try await Self.restore(patch.dir, tree) }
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

    /// One go by one model, with a line about it for tries.jsonl.
    static func go(_ job: Go.Job, _ engine: Engine, _ prompt: String, in dir: String, base: String, before: String? = nil, log: @escaping @Sendable (String) -> Void) async throws -> Outcome {
        let bill = Engine.bill, was = bill?.total ?? (cost: 0, tokens: 0)
        var g = Go(); g.job = job; g.model = engine.kind == .claude ? engine.model : engine.label
        defer {
            let now = bill?.total ?? (cost: 0, tokens: 0)
            g.seconds = Date().timeIntervalSince(g.at).rounded(); g.cost = now.cost - was.cost; g.tokens = now.tokens - was.tokens; bill?.add(g)
        }
        do {
            let out = try await collect(dir, try await engine.fix(prompt, in: dir, log: log), base: base, before: before)
            switch out {
            case .person(let why): g.out = .person; g.why = String(why.prefix(300))
            case .done: g.out = .done
            case .ready(let p):
                g.out = .ready; g.files = p.files
                g.lines = p.diff.split(separator: "\n").filter { ($0.hasPrefix("+") || $0.hasPrefix("-")) && !$0.hasPrefix("+++") && !$0.hasPrefix("---") }.count
            }
            return out
        } catch {
            g.out = Task.isCancelled || error is CancellationError || (error as? Trouble)?.stops == true ? .stopped : .broke
            g.why = String(error.localizedDescription.prefix(300)); throw error
        }
    }

    /// Reads what the engine left in the checkout and decides what it amounts to.
    static func collect(_ dir: String, _ answer: String, base: String, before: String? = nil) async throws -> Outcome {
        let (summary, person, end) = Brief.read(answer)
        try await Shell.must("git", ["add", "-A"], in: dir)
        let tree = try await Shell.must("git", ["write-tree"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
        let files = try await files(dir, base, tree)
        if files.isEmpty, before == nil, case .done(let why) = end { return .done(why) }
        if files.isEmpty || tree == before { return .person(person ?? (summary.isEmpty ? "The model changed nothing." : String(summary.suffix(300)))) }
        if let person { return .person(person) }  // it changed something and still says it is not settled
        let diff = { try await Shell.must("git", ["diff", "--no-color", "--no-ext-diff", base, tree], in: dir) }
        if let no = refuse(files) {
            // A workflow fix is still work done: it is kept beside the checkout for a person to copy, and never sent.
            if onlyWorkflows(files) { try? String(try await diff().prefix(200_000)).write(toFile: dir + ".kept", atomically: true, encoding: .utf8) }
            return .person(no)
        }
        _ = takeKept(at: dir)   // a fix that can be sent takes the place of one that could not
        return .ready(Patch(dir: dir, files: files, diff: String(try await diff().prefix(200_000)), summary: summary, base: base, tree: tree, part: end == .part ? true : nil))
    }

    /// Every refused path is a workflow file. A key or an agent setting beside one means nothing is kept.
    static func onlyWorkflows(_ files: [String]) -> Bool {
        func workflow(_ f: String) -> Bool { let l = f.lowercased(); return l.hasPrefix(".github/workflows/") && (l.hasSuffix(".yml") || l.hasSuffix(".yaml")) }
        return files.contains(where: workflow) && files.allSatisfy { workflow($0) || refuse([$0]) == nil }
    }

    /// The change kept from the last go, handed over once.
    static func takeKept(at dir: String) -> String? {
        defer { try? FileManager.default.removeItem(atPath: dir + ".kept") }
        return try? String(contentsOfFile: dir + ".kept", encoding: .utf8)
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
        let title = Self.title(issue, part: patch.part == true)
        let commit = try await Self.commit(patch, message: "\(title) (#\(issue.number))", me: me)
        // push.negotiate asks GitHub what it already has. A shallow copy cannot tell once main has moved on, and would send the whole project, which GitHub refuses for a big one.
        try await Shell.must("git", Self.credential + ["-c", "core.hooksPath=/dev/null", "-c", "http.postBuffer=157286400", "-c", "push.negotiate=true", "push", "--quiet", "https://github.com/\(issue.repo).git", "\(commit):refs/heads/\(branch)"], in: patch.dir, env: gitEnv, timeout: 300)
        let body = "\(patch.summary)\n\n\(patch.part == true ? "Part of" : "Fixes") #\(issue.number)\n\nWritten by \(patch.by ?? engine.label + (engine.proof.map { " and checked by \($0.engine.label)" } ?? "")) through [Trippy](https://trippy.jaybulb.com). Read it before you merge."
        let url = try await github.openPR(issue.repo, branch: branch, base: base, title: title, body: body)
        try? FileManager.default.removeItem(atPath: patch.dir)
        return url
    }

    /// Only a branch Trippy made for this very issue, in the repo itself, is ever pushed to a second time.
    static func ours(_ branch: String, _ repo: String, _ issue: Issue) -> Bool { repo == issue.repo && branch.hasPrefix("tripwire/issue-\(issue.number)-") }

    /// Corrects an open pull request with one more commit on its own branch. Returns nil when that went out, or why it could not be done.
    public func mend(_ pr: URL, branch: String, sha: String, for issue: Issue, failing: String?, objection: String?, step: @escaping @Sendable (Live.Step) -> Void = { _ in }, log: @escaping @Sendable (String) -> Void) async throws -> String? {
        let dir = Self.folder(issue)
        try? FileManager.default.removeItem(atPath: dir)
        try FileManager.default.createDirectory(atPath: Self.workRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        log("Getting the pull request")
        let base = try await Shelf.shared.checkout("https://github.com/\(issue.repo).git", name: Self.short(issue.repo), branch: branch, into: dir, git: Self.credential, env: gitEnv)
        guard base == sha else { throw Trouble("The pull request changed in the meantime.") }
        let diff = try await github.diff(pr)
        step(.write); log("\(engine.label) is correcting it")
        switch try await Self.go(failing != nil ? .tests : .review, engine, Brief.mend(issue, diff: diff, log: failing, objection: objection, room: engine.room), in: dir, base: base, log: log) {
        case .person(let why), .done(let why): return why
        case .ready(let patch):
            step(.send)
            let commit = try await Self.commit(patch, message: "\(failing != nil ? "Fix what the checks found" : "Fix what the review found") (#\(issue.number))\n\n\(patch.summary)", me: me)
            // Never by force: if anyone else pushed to it, git refuses this and nothing is lost.
            try await Shell.must("git", Self.credential + ["-c", "core.hooksPath=/dev/null", "-c", "http.postBuffer=157286400", "-c", "push.negotiate=true", "push", "--quiet", "https://github.com/\(issue.repo).git", "\(commit):refs/heads/\(branch)"], in: dir, env: gitEnv, timeout: 300)
            return nil
        }
    }

    /// The last reader, with the pull request itself open in front of it. The same engine as for "it is done already": no shell, and nothing
    /// it can change. One that can't look round in a folder gets the changed files in full.
    func lastLook(_ pr: URL, sha: String, files: [String], prompt: (_ folder: Bool, _ whole: String) -> String) async throws -> String {
        let head = try await github.head(pr), dir = Self.workRoot + "/\(Self.short(head.repo))-read-\(GitHub.number(of: pr))"
        try? FileManager.default.removeItem(atPath: dir)
        try FileManager.default.createDirectory(atPath: Self.workRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let at = try await Shelf.shared.checkout("https://github.com/\(head.repo).git", name: Self.short(head.repo), branch: head.branch, into: dir, git: Self.credential, env: gitEnv)
        guard at == sha else { throw Trouble("The pull request changed in the meantime.") }
        if engine.kind == .claude { return try await engine.look(prompt(true, ""), in: dir) { _ in } }
        return try await engine.ask(prompt(false, Self.whole(files, in: dir, room: min(engine.room / 2, 60_000))), careful: true)
    }
    /// Only real files: a link in the project could point anywhere on this Mac.
    static func whole(_ files: [String], in dir: String, room: Int) -> String {
        var out = "", left = room
        for f in files {
            let at = dir + "/" + f
            guard left > 0, let kind = try? FileManager.default.attributesOfItem(atPath: at)[.type] as? FileAttributeType, kind == .typeRegular,
                  URL(fileURLWithPath: at).resolvingSymlinksInPath().path.hasPrefix(URL(fileURLWithPath: dir).resolvingSymlinksInPath().path + "/"), let t = try? String(contentsOfFile: at, encoding: .utf8) else { continue }
            out += "<file path=\"\(f)\"\(t.count > left ? " cut_short=\"yes\"" : "")>\n\(t.prefix(left))\n</file>\n"; left -= t.count
        }
        return out.isEmpty ? "" : "The changed files as they are now:\n" + out
    }

    static func title(_ issue: Issue, part: Bool = false) -> String {
        let t = issue.title.replacingOccurrences(of: "[tripwire] CI failing:", with: "CI:").replacing(/^\(Note "[^"]*"\)\s*/, with: "").trimmingCharacters(in: .whitespaces)
        return (part ? "Part of: " : "Fix: ") + (t.count > 90 ? String(t.prefix(87)) + "..." : t)
    }
}
#endif
