import Foundation

public struct Trouble: LocalizedError, Sendable {
    public let text: String
    /// True when every later issue would fail the same way (signed out, out of usage), so a sweep stops.
    public let stops: Bool
    /// GitHub's answer code. 401 means the sign-in itself is no good.
    public let status: Int?
    public init(_ text: String, stops: Bool = false, status: Int? = nil) { self.text = text; self.stops = stops; self.status = status }
    public var errorDescription: String? { text }
}

public struct PullStatus: Sendable, Equatable {
    public enum Checks: String, Sendable { case passed, failed, running, none }
    public var state = "OPEN"
    public var checks = Checks.none
    public var draft = false  // held on purpose, so it is left alone
    public var sha: String?   // the commit the checks ran on
    public var mergeable = "UNKNOWN"
    public var passes = 0     // how many separate runs of the project's own tests passed on that commit
    var again: [Int] = []     // the runs to start again for a second one
    public var canMerge: Bool { state == "OPEN" && !draft && mergeable == "MERGEABLE" && (checks == .passed || checks == .none) }
    /// Everything is green and the project's own tests are in it. A repo without tests always waits for a person.
    public var tested: Bool { canMerge && checks == .passed }
    public var words: String {
        if state == "MERGED" { return "Merged" }
        if state == "CLOSED" { return "Closed without merging" }
        if mergeable == "CONFLICTING" { return "Conflicts with the main branch" }
        switch checks {
        case .passed: return "Checks passed"
        case .failed: return "Checks failed"
        case .running: return "Checks running"
        case .none: return "No tests ran on this"
        }
    }
}

public struct GitHub: Sendable {
    let token: String
    public init(token: String) { self.token = token }

    // MARK: plumbing

    static var waits = [2.0, 8, 30]   // seconds between tries; tests do not wait
    func data(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> Data { try await send(method, path, body).0 }

    func send(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> (Data, HTTPURLResponse) {
        // GitHub has short outages. Reading again is safe, writing again might do a thing twice.
        for wait in method == "GET" ? Self.waits : [] {
            do { return try await once(method, path, body) } catch let t as Trouble where (500...504).contains(t.status ?? 0) { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
        }
        return try await once(method, path, body)
    }

    private func once(_ method: String, _ path: String, _ body: [String: Any]?) async throws -> (Data, HTTPURLResponse) {
        var r = URLRequest(url: URL(string: "https://api.github.com" + path)!, timeoutInterval: 60)
        r.httpMethod = method
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.setValue("tripwire", forHTTPHeaderField: "User-Agent")
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let d: Data, any: URLResponse
        do { (d, any) = try await URLSession.shared.data(for: r) }
        catch let e as URLError where e.code != .cancelled { throw Trouble(Self.offline) }
        guard let res = any as? HTTPURLResponse else { throw Trouble(Self.offline) }
        let code = res.statusCode
        guard (200..<300).contains(code) else {
            struct E: Decodable { let message: String }
            let why = (try? JSONDecoder().decode(E.self, from: d))?.message ?? "no reason given"
            if code == 401 { throw Trouble("GitHub no longer accepts that sign-in. It may have expired or been revoked.", stops: true, status: 401) }
            throw Trouble("GitHub said \(code): \(why)", stops: why.lowercased().contains("rate limit"), status: code)
        }
        return (d, res)
    }

    func get<T: Decodable>(_ path: String, as: T.Type = T.self) async throws -> T { try Self.decoder.decode(T.self, from: await data("GET", path)) }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; d.keyDecodingStrategy = .convertFromSnakeCase; return d
    }()

    // MARK: reading

    public struct User: Decodable, Sendable { public let login: String; public let id: Int }
    public func me() async throws -> User { try await get("/user") }

    struct Found: Decodable {
        struct Label: Decodable { let name: String }
        let repositoryUrl: String, number: Int, title: String, body: String?, labels: [Label], user: User?, authorAssociation: String, updatedAt: Date, htmlUrl: String, state: String?
        var issue: Issue {
            Issue(repo: repo, number: number, title: title, body: body ?? "", labels: labels.map(\.name), author: user?.login ?? "", association: authorAssociation, updated: updatedAt)
        }
        var repo: String { repositoryUrl.replacingOccurrences(of: "https://api.github.com/repos/", with: "") }
    }

    /// GitHub's search stops at 1,000 results, which is also this app's ceiling.
    func search(_ q: String) async throws -> [Found] {
        struct Page: Decodable { let items: [Found]; let totalCount: Int }
        var all: [Found] = []
        for page in 1...10 {
            let p: Page = try await get("/search/issues?q=\(q.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)&sort=updated&per_page=100&page=\(page)")
            all += p.items
            if p.items.isEmpty || all.count >= p.totalCount { break }
        }
        return all
    }

    /// Every open issue on the account, or in one repo.
    public func issues(_ scope: String) async throws -> [Issue] {
        let q = scope.contains("/") ? "repo:\(scope)" : "user:\(scope)"
        var seen = Set<String>()
        return try await search(q + " is:issue is:open archived:false").map(\.issue).filter { seen.insert($0.id).inserted }
    }

    /// Only what moved since `since`: the issues that are open now, and the ones that are not any more.
    func changes(_ login: String, since: Date) async throws -> (open: [Issue], gone: Set<String>) {
        let all = try await search("user:\(login) is:issue archived:false updated:>=\(ISO8601DateFormatter().string(from: since))")
        return (all.filter { $0.state != "closed" }.map(\.issue), Set(all.filter { $0.state == "closed" }.map(\.issue.id)))
    }

    /// Open Trippy pull requests, keyed by the issue each one fixes.
    public func openFixes(_ scope: String) async throws -> [String: URL] {
        let q = scope.contains("/") ? "repo:\(scope)" : "user:\(scope)"
        var out: [String: URL] = [:]
        // Anyone can open a pull request from a branch called tripwire/ on a public repo. Only ones from people who can push, or the repo's own Actions, count.
        for p in try await search(q + " is:pr is:open head:tripwire/") where Self.ours(p.authorAssociation, p.user?.login) {
            for m in (p.body ?? "").matches(of: /(?:Fixes|Part of) #(\d+)/) { out["\(p.repo)#\(m.output.1)"] = URL(string: p.htmlUrl) }
        }
        return out
    }

    /// Issues that somebody else's open pull request deals with, such as a few fixes put together by hand, and whether it leaves the issue open.
    func others(_ scope: String) async throws -> [String: (pr: URL, part: Bool)] {
        let q = scope.contains("/") ? "repo:\(scope)" : "user:\(scope)"
        var out: [String: (pr: URL, part: Bool)] = [:]
        for p in try await search(q + " is:pr is:open -head:tripwire/") where Self.ours(p.authorAssociation, p.user?.login) {
            guard let url = URL(string: p.htmlUrl) else { continue }
            for m in (p.body ?? "").matches(of: /(Fixes|Part of) #(\d+)/) {
                let id = "\(p.repo)#\(m.output.2)", part = m.output.1 == "Part of"
                out[id] = (url, part && out[id]?.part != false)   // one line that settles it is enough
            }
        }
        return out
    }

    static func ours(_ association: String, _ login: String?) -> Bool { ["OWNER", "MEMBER", "COLLABORATOR"].contains(association) || login == "github-actions[bot]" }

    /// Notes left on the issue by people who can push to the repo. Anyone else's words never reach the model.
    public func comments(_ issue: Issue) async throws -> [String] {
        struct C: Decodable { let body: String; let authorAssociation: String }
        let all: [C] = try await get("/repos/\(issue.repo)/issues/\(issue.number)/comments?per_page=50")
        return all.filter { ["OWNER", "MEMBER", "COLLABORATOR"].contains($0.authorAssociation) && !$0.body.hasPrefix("tripwire ") }.map { Brief.clean($0.body) }
    }

    public func defaultBranch(_ repo: String) async throws -> String {
        struct R: Decodable { let defaultBranch: String }
        return try await get("/repos/\(repo)", as: R.self).defaultBranch
    }

    public func isPrivate(_ repo: String) async throws -> Bool {
        struct R: Decodable { let `private`: Bool }
        return try await get("/repos/\(repo)", as: R.self).private
    }

    /// Has think.yml answer a chat on a GitHub machine and waits for it. It runs in the person's own copy of Trippy.
    func think(model: String, context: Int, messages: [[String: String]]) async throws -> String {
        let text = String(decoding: try JSONSerialization.data(withJSONObject: messages), as: UTF8.self)
        guard text.utf8.count < 60_000 else { throw Trouble("This issue and its files are too long to send to GitHub.") }
        let home = "/repos/\(try await me().login)/trippy/actions", id = UUID().uuidString
        do {
            _ = try await data("POST", home + "/workflows/think.yml/dispatches",
                               ["ref": "main", "inputs": ["id": id, "model": model, "context": String(context), "messages": text]])
        } catch let t as Trouble where t.status == 404 { throw Trouble("Fork github.com/nulljosh/trippy first, so Samantha has a machine to run on.", stops: true) }
        struct Runs: Decodable { struct R: Decodable { let id: Int; let displayTitle: String; let status: String; let conclusion: String? }; let workflowRuns: [R] }
        struct Jobs: Decodable { struct J: Decodable { let id: Int }; let jobs: [J] }
        var run: Int?
        do {
            for _ in 0..<36 {   // 6 minutes
                try await Task.sleep(nanoseconds: 10_000_000_000)
                // One bad poll is not the end of a ten minute wait.
                guard let runs: Runs = try? await get(home + "/workflows/think.yml/runs?per_page=50"),
                      let r = runs.workflowRuns.first(where: { $0.displayTitle.hasSuffix(id) }) else { continue }
                run = r.id
                guard r.status == "completed" else { continue }
                guard r.conclusion == "success" else { throw Trouble("Samantha's GitHub machine stopped early (\(r.conclusion ?? "no reason given")).") }
                let jobs: Jobs = try await get(home + "/runs/\(r.id)/jobs")
                guard let j = jobs.jobs.first else { throw Trouble("Samantha finished without an answer.") }
                return try Self.answer(String(decoding: try await data("GET", home + "/jobs/\(j.id)/logs"), as: UTF8.self))
            }
        } catch {
            if Task.isCancelled, let run { _ = await Task.detached { try? await data("POST", home + "/runs/\(run)/cancel") }.value }
            throw error
        }
        if let run { _ = try? await data("POST", home + "/runs/\(run)/cancel") }
        throw Trouble("no answer in 6 minutes.")
    }

    static func answer(_ log: String) throws -> String {
        guard let m = log.matches(of: /ANSWER:([A-Za-z0-9+\/=]+)/).last, let d = Data(base64Encoded: String(m.output.1)) else { throw Trouble("Samantha finished without an answer.") }
        return String(decoding: d, as: UTF8.self)
    }

    /// The end of every failed job's log, or nil when GitHub no longer has one.
    public func failedLog(_ repo: String, run: String) async throws -> String? {
        struct Jobs: Decodable { struct J: Decodable { let id: Int; let name: String; let conclusion: String? }; let jobs: [J] }
        let jobs: Jobs = try await get("/repos/\(repo)/actions/runs/\(run)/jobs?per_page=100")
        var out = ""
        for j in jobs.jobs where ["failure", "timed_out"].contains(j.conclusion ?? "") {
            guard let d = try? await data("GET", "/repos/\(repo)/actions/jobs/\(j.id)/logs") else { continue }
            let lines = String(decoding: d, as: UTF8.self).split(separator: "\n").suffix(250)
            out += "===== job: \(j.name)\n" + lines.joined(separator: "\n") + "\n"
        }
        return out.isEmpty ? nil : out
    }

    /// Why a commit's checks are red.
    public enum Red: Equatable, Sendable {
        case broke(String)      // a job failed; the end of its log
        case dropped([Int])     // GitHub had no machine for a job, or stopped it. The runs to start again
        case waiting            // nothing to read yet
        case elsewhere          // no run of GitHub's own is red, so there is no log here
    }
    public func red(_ repo: String, sha: String) async throws -> Red {
        struct Runs: Decodable { struct R: Decodable { let id: Int; let status: String; let conclusion: String? }; let workflowRuns: [R] }
        let runs = try await get("/repos/\(repo)/actions/runs?head_sha=\(sha)&per_page=50", as: Runs.self).workflowRuns
        let bad = runs.filter { $0.status != "completed" || !["success", "skipped", "neutral"].contains($0.conclusion ?? "") }
        if bad.isEmpty { return runs.isEmpty ? .waiting : .elsewhere }
        var log = ""
        for r in bad { if let l = try await failedLog(repo, run: String(r.id)), !Self.unlucky(l) { log += l } }
        if !log.isEmpty { return .broke(log) }
        let gone = bad.filter { $0.status == "completed" }.map(\.id)
        return gone.isEmpty || gone.count < bad.count ? .waiting : .dropped(gone)
    }
    /// Every failed job in this log was stopped by its machine, so the code is not at fault and the same job passes on the next try.
    static func unlucky(_ log: String) -> Bool {
        let jobs = log.components(separatedBy: "===== job: ").dropFirst()
        return !jobs.isEmpty && jobs.allSatisfy { job in
            // GitHub's Mac had not listed its simulators yet. A list with real simulators in it is a real mismatch.
            job.contains("Unable to find a device matching the provided destination") && job.contains("Placeholder-iphonesimulator")
                && !job.contains(#/platform:iOS Simulator,[^}]*id:[0-9A-F]{8}-/#)
            // The simulator never started answering the test.
            || job.contains("Timed out waiting for AX loaded notification")
            // The pictures could not be sent for want of a network, and no step of the job itself failed.
            || job.contains("Failed to CreateArtifact") && job.contains("ENOTFOUND") && !job.contains("Process completed with exit code")
        }
    }
    public func rerun(_ repo: String, run: Int) async throws { _ = try await data("POST", "/repos/\(repo)/actions/runs/\(run)/rerun-failed-jobs") }

    /// The branch a pull request comes from, and whose it is.
    public func head(_ pr: URL) async throws -> (repo: String, branch: String, sha: String) {
        struct P: Decodable { struct H: Decodable { struct R: Decodable { let fullName: String }; let ref: String; let sha: String; let repo: R? }; let head: H }
        let h = try await get("/repos/\(Self.repo(of: pr))/pulls/\(Self.number(of: pr))", as: P.self).head
        return (h.repo?.fullName ?? "", h.ref, h.sha)
    }

    /// An open pull request in the same project that already fixes this issue, whoever wrote it.
    public func fixing(_ i: Issue) async throws -> URL? {
        struct R: Decodable {
            struct D: Decodable { let repository: Repo? }; struct Repo: Decodable { let issue: I? }; struct I: Decodable { let closedByPullRequestsReferences: L }
            struct L: Decodable { let nodes: [P] }; struct P: Decodable { let url: URL; let state: String; let isCrossRepository: Bool }
            let data: D?
        }
        let parts = i.repo.split(separator: "/"), q = "query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){issue(number:$n){closedByPullRequestsReferences(first:10,includeClosedPrs:false){nodes{url state isCrossRepository}}}}}"
        let d = try await data("POST", "/graphql", ["query": q, "variables": ["o": String(parts[0]), "r": String(parts[1]), "n": i.number]])
        return try JSONDecoder().decode(R.self, from: d).data?.repository?.issue?.closedByPullRequestsReferences.nodes.last { $0.state == "OPEN" && !$0.isCrossRepository && Self.repo(of: $0.url) == i.repo }?.url
    }

    public static func number(of pr: URL) -> Int { Int(pr.lastPathComponent) ?? 0 }
    public static func repo(of pr: URL) -> String { pr.pathComponents.dropFirst().prefix(2).joined(separator: "/") }

    public func status(_ pr: URL) async throws -> PullStatus {
        let parts = Self.repo(of: pr).split(separator: "/")
        let q = """
        query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){pullRequest(number:$n){state mergeable isDraft headRefOid \
        commits(last:1){nodes{commit{statusCheckRollup{state contexts(first:100){nodes{... on CheckRun{databaseId name conclusion checkSuite{app{slug}}}}}}}}}}}}
        """
        let d = try await data("POST", "/graphql", ["query": q, "variables": ["o": String(parts[0]), "r": String(parts[1]), "n": Self.number(of: pr)]])
        var (s, key) = try Self.parseStatus(d)
        guard s.checks == .passed else { return s }
        // Green so far only says that something on GitHub's machines went well. Whether that was a test is in the runs.
        do { if let sha = s.sha { let p = try await proof(Self.repo(of: pr), sha: sha, key: key); s.passes = p.passes; s.again = p.again } }
        catch let t as Trouble where !t.stops && [403, 404].contains(t.status ?? 0) {}   // a project whose runs can't be read has no tests to show
        if s.passes == 0 { s.checks = .none }
        return s
    }

    /// The key changes when any check runs again.
    static func parseStatus(_ d: Data) throws -> (status: PullStatus, key: String) {
        struct R: Decodable {
            struct D: Decodable { let repository: Repo? }
            struct Repo: Decodable { let pullRequest: PR? }
            struct PR: Decodable { let state: String; let mergeable: String; let isDraft: Bool?; let headRefOid: String?; let commits: Cs }
            struct Cs: Decodable { let nodes: [N] }
            struct N: Decodable { let commit: C }
            struct C: Decodable { let statusCheckRollup: S? }
            struct S: Decodable { let state: String; let contexts: Xs? }
            struct Xs: Decodable { let nodes: [X] }
            struct X: Decodable { struct Suite: Decodable { struct App: Decodable { let slug: String }; let app: App? }; let databaseId: Int?; let name: String?; let conclusion: String?; let checkSuite: Suite? }
            let data: D?
        }
        guard let p = try JSONDecoder().decode(R.self, from: d).data?.repository?.pullRequest else { throw Trouble("GitHub could not find that pull request.") }
        let checks: PullStatus.Checks
        let roll = p.commits.nodes.first?.commit.statusCheckRollup
        switch roll?.state {
        case nil: checks = .none
        // GitHub calls it a success when nothing failed, even if all there was is a review bot that skipped it. That is not a test,
        // and neither is the "changes" job, which only looks at which files changed.
        case "SUCCESS": checks = roll?.contexts?.nodes.contains { $0.conclusion == "SUCCESS" && $0.name != "changes" && $0.checkSuite?.app?.slug == "github-actions" } == true ? .passed : .none
        case "PENDING", "EXPECTED": checks = .running
        default: checks = .failed
        }
        var s = PullStatus(state: p.state, checks: checks, mergeable: p.mergeable); s.sha = p.headRefOid; s.draft = p.isDraft ?? false
        return (s, (roll?.contexts?.nodes ?? []).compactMap(\.databaseId).sorted().map(String.init).joined(separator: ","))
    }

    // MARK: writing

    public func openPR(_ repo: String, branch: String, base: String, title: String, body: String) async throws -> URL {
        struct R: Decodable { let htmlUrl: URL }
        return try Self.decoder.decode(R.self, from: await data("POST", "/repos/\(repo)/pulls", ["title": title, "head": branch, "base": base, "body": body])).htmlUrl
    }

    /// With `sha`, GitHub refuses when anything was pushed since that commit was read. Returns the commit it became on the main branch.
    @discardableResult public func merge(_ pr: URL, sha: String? = nil) async throws -> String? {
        struct R: Decodable { let sha: String? }
        let path = "/repos/\(Self.repo(of: pr))/pulls/\(Self.number(of: pr))/merge", pin: [String: Any] = sha.map { ["sha": $0] } ?? [:]
        let d: Data
        do { d = try await data("PUT", path, pin.merging(["merge_method": "squash"]) { $1 }) }
        catch let e as Trouble where e.text.lowercased().contains("not allowed") { d = try await data("PUT", path, pin.merging(["merge_method": "merge"]) { $1 }) }
        return (try? JSONDecoder().decode(R.self, from: d))?.sha
    }

    /// The change in a pull request, the way git would print it.
    public func diff(_ pr: URL) async throws -> String {
        struct F: Decodable { let filename: String; let status: String; let patch: String?; let previousFilename: String? }
        let files = try await get("/repos/\(Self.repo(of: pr))/pulls/\(Self.number(of: pr))/files?per_page=100", as: [F].self)
        return files.map { f in
            var s = "diff --git a/\(f.previousFilename ?? f.filename) b/\(f.filename)\n"
            if f.status == "added" { s += "new file\n" } else if f.status == "removed" { s += "deleted file\n" } else if let p = f.previousFilename { s += "rename from \(p)\n" }
            return s + (f.patch ?? "Binary files differ")
        }.joined(separator: "\n")
    }

    /// What a reviewer needs: the commit, its whole diff, and the names of the checks that passed on it.
    /// `unread` says why the diff is not the whole change, and then nothing may merge it unattended.
    public func review(_ pr: URL) async throws -> (sha: String, diff: String, checks: [String], unread: String?, part: Bool, files: [String]) {
        struct P: Decodable { struct H: Decodable { let sha: String }; let head: H; let body: String? }
        struct F: Decodable { let filename: String; let previousFilename: String?; let status: String; let patch: String?; let changes: Int }
        struct R: Decodable { struct C: Decodable { let name: String; let conclusion: String? }; let checkRuns: [C] }
        let repo = Self.repo(of: pr), path = "/repos/\(repo)/pulls/\(Self.number(of: pr))"
        let p = try await get(path, as: P.self), sha = p.head.sha
        let files = try await get(path + "/files?per_page=100", as: [F].self)
        let runs = try await get("/repos/\(repo)/commits/\(sha)/check-runs?per_page=100", as: R.self).checkRuns
        let diff = files.map { "--- \($0.filename) (\($0.status))\n\($0.patch ?? "(not text, or too long to show)")" }.joined(separator: "\n")
        // Also for fixes written on GitHub, which never went past this check on the way in.
        let unread = Self.refuse(files.flatMap { [$0.filename] + [$0.previousFilename].compactMap { $0 } }) ?? Self.unread(files.map { ($0.filename, $0.status, $0.patch != nil, $0.changes) }, size: diff.count)
            ?? Gate.weaker(files.map { ($0.filename, $0.previousFilename, $0.status, $0.patch ?? "") })
            ?? Gate.steers(files.map { ($0.filename, $0.previousFilename, $0.status, $0.patch ?? "") })
        return (sha, diff, runs.filter { $0.conclusion == "success" }.map(\.name), unread, p.body?.contains("Part of #") == true, files.filter { $0.status != "removed" }.map(\.filename))
    }

    /// Paths a model's change may never carry into a pull request: what runs by itself, on GitHub's machines or on whoever has the project
    /// open, and what holds a key.
    public static func refuse(_ files: [String]) -> String? {
        for f in files {
            let n = (f as NSString).lastPathComponent.lowercased(), low = f.lowercased(), folders = Set(low.split(separator: "/").dropLast().map(String.init))
            func within(_ all: Set<String>) -> Bool { !folders.isDisjoint(with: all) }
            if low.hasPrefix(".github/workflows/") { return "The fix edits a CI workflow (\(f)), so a person should make it." }
            // An action runs inside a workflow with its keys. The others are what other CI services read, and what Xcode Cloud runs.
            if low.hasPrefix(".github/actions/") || low.hasPrefix(".github/scripts/") || low == ".github/codeowners" || low.hasPrefix(".github/dependabot.") || ["action.yml", "action.yaml"].contains(n) || within([".circleci", ".buildkite", "ci_scripts"])
                || [".gitlab-ci.yml", ".travis.yml", "azure-pipelines.yml", "bitbucket-pipelines.yml", "jenkinsfile", "fastfile", "matchfile"].contains(n) { return "The fix edits what CI runs (\(f)), so a person should make it." }
            if within([".husky", ".githooks", ".git-hooks", ".vscode", ".devcontainer"]) || [".pre-commit-config.yaml", "lefthook.yml", ".lefthook.yml", ".envrc", ".gitmodules"].contains(n) { return "The fix edits what runs by itself on a developer's computer (\(f)), so a person should make it." }
            if within([".claude", ".cursor", ".codex", ".gemini"]) || n == ".mcp.json" { return "The fix edits agent settings (\(f)), so a person should make it." }
            if n == ".env" || n.hasPrefix(".env.") && n != ".env.example" || n == ".dev.vars" || n.hasPrefix(".dev.vars.") && n != ".dev.vars.example" || [".npmrc", ".yarnrc", ".yarnrc.yml", ".pypirc", ".netrc", ".git-credentials", "credentials.json", "secrets.json", "id_rsa", "id_ed25519", "id_ecdsa"].contains(n) || n.hasPrefix("service-account") && n.hasSuffix(".json") || within([".aws", ".ssh", ".gnupg"])
                || ["p8", "p12", "pem", "key", "mobileprovision", "provisionprofile", "pfx", "jks", "keystore", "ppk"].contains((n as NSString).pathExtension) { return "The fix touches a secret (\(f))." }
        }
        return nil
    }

    /// GitHub lists 100 files at most on a page and leaves out long patches and binary files. Only a plain rename hides nothing.
    static func unread(_ files: [(name: String, status: String, shown: Bool, changes: Int)], size: Int) -> String? {
        if files.count >= 100 { return "Too many files to read them all." }
        if let f = files.first(where: { !$0.shown && !($0.status == "renamed" && $0.changes == 0) }) { return "Could not read \(f.name)." }
        return size > 60_000 ? "Too long to read all of it." : nil
    }

    public func newIssue(_ repo: String, title: String, body: String) async throws -> Issue {
        let f = try Self.decoder.decode(Found.self, from: await data("POST", "/repos/\(repo)/issues", ["title": title, "body": body]))
        return Issue(repo: repo, number: f.number, title: f.title, body: f.body ?? "", labels: f.labels.map(\.name), author: f.user?.login ?? "", association: f.authorAssociation, updated: f.updatedAt)
    }

    /// Turns a pull request down, for a fix that no longer fits the main branch.
    public func close(pr: URL) async throws { _ = try await data("PATCH", "/repos/\(Self.repo(of: pr))/pulls/\(Self.number(of: pr))", ["state": "closed"]) }

    public func say(_ issue: Issue, _ text: String) async throws { _ = try await data("POST", "/repos/\(issue.repo)/issues/\(issue.number)/comments", ["body": text]) }
    public func close(_ issue: Issue) async throws {
        _ = try await data("PATCH", "/repos/\(issue.repo)/issues/\(issue.number)", ["state": "closed", "state_reason": "completed"])
    }

    /// Hand the issue to the fixer in GitHub Actions. This is how the iPhone fixes things: it has no git and no models.
    public func label(_ i: Issue, _ name: String, on: Bool) async throws {
        _ = try await data(on ? "POST" : "DELETE", "/repos/\(i.repo)/issues/\(i.number)/labels" + (on ? "" : "/\(name)"), on ? ["labels": [name]] : nil)
    }
    public func dispatch(_ issue: Issue, fixer: String) async throws {
        _ = try await data("POST", "/repos/\(fixer)/actions/workflows/fix.yml/dispatches",
                           ["ref": "main", "inputs": ["repo": issue.repo, "run_id": issue.failingRun ?? "", "issue": String(issue.number)]])
    }
}
