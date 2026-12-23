import Foundation
#if os(macOS)

/// Every pull request costs a run on GitHub's few Macs. So a project has one in line at a time, and what is finished meanwhile
/// goes out together in the next one: one commit for each issue, tested once, read once, merged once.
/// Each fix keeps its own checkout until then, so a bundle that goes wrong comes apart again and nothing is written twice.
extension Board {
    /// As many as one reader can take in, and as many as may lie waiting before the project's other issues wait too.
    nonisolated static let mostTogether = 6, mostKept = 6, mostKeptInAll = 40
    nonisolated static let mostLetters = 50_000

    /// A red test or a rejection is never held back.
    static func urgent(_ i: Issue) -> Bool { i.failingRun != nil || i.title.hasPrefix("[tripwire] App Store:") }

    /// The next fixes of one project to send, in one pull request. One that has to go alone goes alone.
    func nextTogether(_ repo: String) -> [Issue] {
        var out: [Issue] = [], most = Self.mostTogether, letters = 0
        for i in unsent(in: repo) where !busy.contains(i.id) && live[i.id] == nil {
            let r = record(i), its = min(r.most ?? Self.mostTogether, Self.mostTogether), n = r.patch?.diff.count ?? 0
            if !out.isEmpty, out.count + 1 > min(most, its) || letters + n > Self.mostLetters { continue }
            out.append(i); most = min(most, its); letters += n
        }
        return out
    }

    /// The issues whose fixes went out in this pull request together.
    func together(_ pr: URL) -> [Issue] {
        issues.filter { stage($0) == .pr && record($0).pr == pr && record($0).shared == true }
    }

    /// Sends what is waiting, for each project with nothing in line.
    func sendKept(in repo: String? = nil, engine: Engine) async {
        guard autoMerge, !packing, let github, let me else { return }
        packing = true; defer { packing = false }
        // A checkout that was cleaned away can't be sent, so that one is written again.
        for i in unsent(in: repo) where !FileManager.default.fileExists(atPath: record(i).patch?.dir ?? "") { set(i) { $0.stage = .open; $0.patch = nil; $0.unsent = nil } }
        for (name, all) in Dictionary(grouping: unsent(in: repo), by: \.repo) {
            guard let dir = record(all[0]).patch?.dir else { continue }
            if Self.needsMac(dir) { noMac.remove(name) } else { noMac.insert(name) }
        }
        for name in Self.fullestFirst(unsent(in: repo).map(\.repo)) {
            let line = inLine(), next = nextTogether(name)
            guard !next.isEmpty, !Task.isCancelled else { continue }
            // The long wait is for a Mac. A project whose checks run without one never waits behind those that need it.
            guard line.values.reduce(0, +) < Self.mostInLine || noMac.contains(name) else { continue }
            // Without tests a person has to look at it, so there is only ever one of those at a time.
            guard !issues.contains(where: { $0.repo == name && stage($0) == .pr && pulls[$0.id]?.state == "OPEN" && pulls[$0.id]?.checks == PullStatus.Checks.none }) else { continue }
            let alone = record(next[0]).most == 1
            guard line[name, default: 0] < (alone ? Self.mostWaiting : 1), Date().timeIntervalSince(looked[name] ?? .distantPast) > 600 else { continue }
            if next.count == 1 { await sendAlone(next[0], engine: engine); continue }
            next.forEach { busy.insert($0.id) }; defer { next.forEach { busy.remove($0.id) } }
            do {
                let all = next.compactMap { i in record(i).patch.map { (i, $0) } }
                let (url, went) = try await Fixer(github: github, token: token, me: me, engine: engine).openTogether(all)
                for i in next {
                    // One that no longer fits on the main branch goes alone, where it is written again.
                    guard let url, went.contains(i.id) else { set(i) { $0.most = 1 }; continue }
                    set(i) { $0.stage = .pr; $0.pr = url; $0.shared = true; $0.unsent = nil; $0.note = ""; $0.reviewed = nil; $0.held = nil }
                    log(i.id, "Sent together with \(went.count - 1) more: \(url.absoluteString)")
                }
                if let url, let s = try? await github.status(url) { for i in next where went.contains(i.id) { pulls[i.id] = s } }
            } catch { looked[name] = Date(); for i in next { set(i) { $0.note = error.localizedDescription } } }
        }
    }

    /// One fix by itself, moved onto the main branch as it is now. It may have waited for hours, and git sends the whole project
    /// when GitHub's main is not the one it knows, which GitHub refuses for a big one.
    func sendAlone(_ i: Issue, engine: Engine) async {
        guard let github, let me, let patch = record(i).patch, busy.insert(i.id).inserted else { return }
        do {
            let new = try await Fixer(github: github, token: token, me: me, engine: engine).renew(patch, for: i)
            busy.remove(i.id)
            guard let new else {   // main has changed the same lines since, so it is written again on top of that
                set(i) { $0.stage = .open; $0.patch = nil; $0.unsent = nil; $0.most = nil; $0.packs = nil; $0.note = "" }
                try? FileManager.default.removeItem(atPath: patch.dir); return
            }
            set(i) { $0.patch = new }
            if await openPR(i, engine: engine) != nil { looked[i.repo] = Date() }
        } catch { busy.remove(i.id); looked[i.repo] = Date(); set(i) { $0.note = error.localizedDescription } }
    }

    nonisolated static func fullestFirst(_ repos: [String]) -> [String] {
        Dictionary(grouping: repos) { $0 }.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map(\.key)
    }

    /// Whether anything a pull request starts runs on a Mac, read from the checkout. Releases and runs by hand do not count.
    /// When it can't be seen, the answer is yes.
    nonisolated static func needsMac(_ dir: String) -> Bool {
        let at = dir + "/.github/workflows"
        guard FileManager.default.fileExists(atPath: dir) else { return true }
        return ((try? FileManager.default.contentsOfDirectory(atPath: at)) ?? []).contains {
            guard let t = try? String(contentsOfFile: at + "/" + $0, encoding: .utf8) else { return true }
            let code = "\n" + t.split(separator: "\n").filter { !$0.drop(while: { $0 == " " }).hasPrefix("#") }.joined(separator: "\n")
            // What starts it stands above the jobs. In a file laid out another way, a mention anywhere counts.
            let top = code.range(of: "\njobs:").map { code[..<$0.lowerBound] } ?? code[...], starts = top.contains(/\n["']?on["']?:/) ? top : code[...]
            return starts.contains("pull_request") && code.contains(/macos|self-hosted|uses:\s*\.\/\.github\/workflows/)
        }
    }

    /// What becomes of a pull request with several fixes in it.
    func tend(_ all: [Issue], _ pr: URL, _ s: PullStatus, engine: Engine, now: Date = Date()) async {
        guard let github, tending.insert(pr).inserted else { return }
        defer { tending.remove(pr) }
        if s.state == "MERGED" { landed(all); return }
        guard s.state == "OPEN", autoMerge, !s.draft, !full(engine) else { return }
        do {
            if s.mergeable == "CONFLICTING" { try await apart(all, pr); return }
            if s.checks == .failed {
                guard let sha = s.sha, now.timeIntervalSince(looked[pr.absoluteString] ?? .distantPast) > 600 else { return }
                looked[pr.absoluteString] = now
                switch try await github.red(all[0].repo, sha: sha) {
                case .waiting, .elsewhere: return
                case .dropped(let runs):
                    guard record(all[0]).reran ?? 0 < 3 else { return }
                    for run in runs { try? await github.rerun(all[0].repo, run: run) }
                    for i in all { set(i) { $0.reran = ($0.reran ?? 0) + 1 } }
                case .broke: try await apart(all, pr, halve: true)   // half of them at a time, until the one that breaks it is alone
                }
                return
            }
            guard ripe(all[0].id, s) else { return }
            let (sha, diff, checks, unread, _) = try await github.review(pr)
            if unread != nil { try await apart(all, pr, halve: true); return }
            let reader = engine.proof?.engine ?? engine.top
            if let no = Brief.readReview(try await reader.ask(Brief.review(all.map { ($0, record($0).patch?.part == true) }, diff: diff, checks: checks), careful: true)) {
                let one = Self.named(no, in: all)
                try await apart(all, pr, halve: one == nil, alone: one)
                return
            }
            guard autoMerge, try await github.status(pr).tested else { return }
            try await github.merge(pr, sha: sha)   // exactly the commit that was read
            landed(all)
        } catch { trouble = "\(all[0].repo): \(error.localizedDescription)" }
    }

    /// The issue a reader's no is about, when it says so.
    nonisolated static func named(_ no: String, in all: [Issue]) -> Issue? {
        guard let m = no.firstMatch(of: /^#(\d+)\b/), let n = Int(m.output.1) else { return nil }
        return all.first { $0.number == n }
    }

    func landed(_ all: [Issue]) {
        for i in all {
            if let d = record(i).patch?.dir, !d.isEmpty { try? FileManager.default.removeItem(atPath: d) }
            set(i) { $0.stage = .merged; $0.shared = nil; $0.patch?.dir = ""; $0.note = ""; $0.most = nil }
            pulls[i.id] = PullStatus(state: "MERGED", checks: .passed)
        }
    }

    /// Closes the pull request and puts every fix back in line as it was. After a few rounds each goes alone, so it always ends.
    func apart(_ all: [Issue], _ pr: URL, halve: Bool = false, alone: Issue? = nil) async throws {
        try await github?.close(pr: pr)
        for i in all {
            let n = (record(i).packs ?? 0) + 1
            set(i) {
                $0.stage = .ready; $0.unsent = true; $0.pr = nil; $0.shared = nil; $0.left = pr; $0.packs = n; $0.reviewed = nil; $0.held = nil; $0.reran = nil; $0.note = ""
                if halve { $0.most = max(1, min($0.most ?? Self.mostTogether, all.count / 2)) }
                if i.id == alone?.id || n >= 5 { $0.most = 1 }
            }
            pulls[i.id] = nil; green[i.id] = nil
        }
    }
}

extension Fixer {
    /// One pull request with a commit for each fix. Returns the ones that went; no address when fewer than two fit together.
    func openTogether(_ all: [(Issue, Patch)]) async throws -> (url: URL?, went: Set<String>) {
        guard let repo = all.first?.0.repo, all.allSatisfy({ $0.0.repo == repo }) else { throw Trouble("Only fixes of one project can go together.") }
        let dir = Self.workRoot + "/\(Self.short(repo))-together"
        try? FileManager.default.removeItem(atPath: dir)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let base = try await Shelf.shared.checkout("https://github.com/\(repo).git", name: Self.short(repo), into: dir, git: Self.credential, env: gitEnv)
        let (tip, went) = try await Self.pack(all, in: dir, base: base, me: me)
        guard went.count > 1 else { return (nil, []) }
        let into = try await github.defaultBranch(repo), branch = "tripwire/together-\(String(Int(Date().timeIntervalSince1970), radix: 36))"
        try await Shell.must("git", Self.credential + ["-c", "core.hooksPath=/dev/null", "-c", "http.postBuffer=157286400", "-c", "push.negotiate=true", "push", "--quiet", "https://github.com/\(repo).git", "\(tip):refs/heads/\(branch)"], in: dir, env: gitEnv, timeout: 600)
        let sent = all.filter { p in went.contains { $0.id == p.0.id } }
        let url = try await github.openPR(repo, branch: branch, base: into, title: "\(sent.count) fixes together: \(sent.map { "#\($0.0.number)" }.joined(separator: ", "))", body: Self.words(sent))
        return (url, Set(went.map(\.id)))
    }

    /// The same change on top of the main branch as it is now, in the same folder. Nil when it no longer fits there.
    func renew(_ patch: Patch, for issue: Issue) async throws -> Patch? {
        let dir = Self.workRoot + "/\(Self.short(issue.repo))-together"
        try? FileManager.default.removeItem(atPath: dir)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let base = try await Shelf.shared.checkout("https://github.com/\(issue.repo).git", name: Self.short(issue.repo), into: dir, git: Self.credential, env: gitEnv)
        return try await Self.moved(patch, for: issue, to: dir, base: base, me: me)
    }
    static func moved(_ patch: Patch, for issue: Issue, to dir: String, base: String, me: GitHub.User) async throws -> Patch? {
        let (tip, went) = try await pack([(issue, patch)], in: dir, base: base, me: me)
        guard !went.isEmpty else { return nil }
        var new = patch; new.base = base
        new.tree = try await Shell.must("git", ["rev-parse", "\(tip)^{tree}"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
        // Only now does the old checkout go, so there is always one good copy.
        try FileManager.default.removeItem(atPath: patch.dir); try FileManager.default.moveItem(atPath: dir, toPath: patch.dir)
        return new
    }

    static func words(_ all: [(Issue, Patch)]) -> String {
        "These wait for the same machines, so they are tested in one run. Each commit is the fix for one issue.\n\n"
        + all.map { i, p in
            // Only the first line may name an issue, or GitHub would close whatever a summary happens to mention.
            "\(p.part == true ? "Part of" : "Fixes") #\(i.number)\n\(p.summary.prefix(500).replacingOccurrences(of: "#", with: ""))"
        }.joined(separator: "\n\n")
        + "\n\nWritten through [Trippy](https://trippy.jaybulb.com)."
    }

    /// Puts each fix on top of the one before it, as its own commit. One that does not fit is left out and leaves nothing behind.
    static func pack(_ all: [(Issue, Patch)], in dir: String, base: String, me: GitHub.User) async throws -> (tip: String, went: [Issue]) {
        var tip = base, went: [Issue] = []
        let who = ["-c", "user.name=\(me.login)", "-c", "user.email=\(me.id)+\(me.login)@users.noreply.github.com"]
        let file = NSTemporaryDirectory() + "together-\(UUID().uuidString).diff"
        defer { try? FileManager.default.removeItem(atPath: file) }
        for (i, p) in all {
            guard let from = p.base, let to = p.tree else { continue }
            try await Shell.must("git", ["diff", "--binary", "--no-color", "--no-ext-diff", "--no-textconv", "--output=\(file)", from, to], in: p.dir)
            let fits = try await Shell.run("git", ["apply", "--index", "--3way", "--whitespace=nowarn", file], in: dir).code == 0
            if fits {
                let tree = try await Shell.must("git", ["write-tree"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
                let changed = try await files(dir, tip, tree)
                if !changed.isEmpty, refuse(changed) == nil {
                    tip = try await Shell.must("git", who + ["commit-tree", tree, "-p", tip, "-m", "\(title(i, part: p.part == true)) (#\(i.number))"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
                    went.append(i)
                }
            }
            try await Shell.must("git", ["reset", "--quiet", "--hard", tip], in: dir); try await Shell.must("git", ["clean", "-fdq"], in: dir)
        }
        return (tip, went)
    }
}
#endif
