import Foundation

public struct Trouble: LocalizedError, Sendable {
    public let text: String
    /// True when every later issue would fail the same way (signed out, out of usage), so a sweep stops.
    public let stops: Bool
    public init(_ text: String, stops: Bool = false) { self.text = text; self.stops = stops }
    public var errorDescription: String? { text }
}

public struct PullStatus: Sendable, Equatable {
    public enum Checks: String, Sendable { case passed, failed, running, none }
    public var state = "OPEN"
    public var checks = Checks.none
    public var mergeable = "UNKNOWN"
    public var canMerge: Bool { state == "OPEN" && mergeable == "MERGEABLE" && (checks == .passed || checks == .none) }
    public var words: String {
        if state == "MERGED" { return "Merged" }
        if state == "CLOSED" { return "Closed without merging" }
        if mergeable == "CONFLICTING" { return "Conflicts with the main branch" }
        switch checks {
        case .passed: return "Checks passed"
        case .failed: return "Checks failed"
        case .running: return "Checks running"
        case .none: return "No checks on this repo"
        }
    }
}

public struct GitHub: Sendable {
    let token: String
    public init(token: String) { self.token = token }

    // MARK: plumbing

    func data(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> Data {
        var r = URLRequest(url: URL(string: path.hasPrefix("http") ? path : "https://api.github.com" + path)!, timeoutInterval: 60)
        r.httpMethod = method
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.setValue("tripwire", forHTTPHeaderField: "User-Agent")
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (d, res) = try await URLSession.shared.data(for: r)
        let code = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            struct E: Decodable { let message: String }
            let why = (try? JSONDecoder().decode(E.self, from: d))?.message ?? "no reason given"
            throw Trouble("GitHub said \(code): \(why)", stops: code == 401 || why.lowercased().contains("rate limit"))
        }
        return d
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
        let repositoryUrl: String, number: Int, title: String, body: String?, labels: [Label], user: User?, authorAssociation: String, updatedAt: Date, htmlUrl: String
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
        return try await search(q + " is:issue is:open archived:false").map {
            Issue(repo: $0.repo, number: $0.number, title: $0.title, body: $0.body ?? "", labels: $0.labels.map(\.name),
                  author: $0.user?.login ?? "", association: $0.authorAssociation, updated: $0.updatedAt)
        }.filter { seen.insert($0.id).inserted }
    }

    /// Open Tripwire pull requests, keyed by the issue each one fixes.
    public func openFixes(_ scope: String) async throws -> [String: URL] {
        let q = scope.contains("/") ? "repo:\(scope)" : "user:\(scope)"
        var out: [String: URL] = [:]
        for p in try await search(q + " is:pr is:open head:tripwire/") {
            for m in (p.body ?? "").matches(of: /Fixes #(\d+)/) { out["\(p.repo)#\(m.output.1)"] = URL(string: p.htmlUrl) }
        }
        return out
    }

    /// Notes left on the issue by people who can push to the repo. Anyone else's words never reach the model.
    public func comments(_ issue: Issue) async throws -> [String] {
        struct C: Decodable { let body: String; let authorAssociation: String }
        let all: [C] = try await get("/repos/\(issue.repo)/issues/\(issue.number)/comments?per_page=50")
        return all.filter { ["OWNER", "MEMBER", "COLLABORATOR"].contains($0.authorAssociation) && !$0.body.hasPrefix("tripwire ") }.map(\.body)
    }

    public func defaultBranch(_ repo: String) async throws -> String {
        struct R: Decodable { let defaultBranch: String }
        return try await get("/repos/\(repo)", as: R.self).defaultBranch
    }

    /// The end of every failed job's log, or nil when GitHub no longer has one.
    public func failedLog(_ repo: String, run: String) async throws -> String? {
        struct Jobs: Decodable { struct J: Decodable { let id: Int; let name: String; let conclusion: String? }; let jobs: [J] }
        let jobs: Jobs = try await get("/repos/\(repo)/actions/runs/\(run)/jobs")
        var out = ""
        for j in jobs.jobs where ["failure", "timed_out"].contains(j.conclusion ?? "") {
            guard let d = try? await data("GET", "/repos/\(repo)/actions/jobs/\(j.id)/logs") else { continue }
            let lines = String(decoding: d, as: UTF8.self).split(separator: "\n").suffix(250)
            out += "===== job: \(j.name)\n" + lines.joined(separator: "\n") + "\n"
        }
        return out.isEmpty ? nil : out
    }

    public static func number(of pr: URL) -> Int { Int(pr.lastPathComponent) ?? 0 }
    public static func repo(of pr: URL) -> String { pr.pathComponents.dropFirst().prefix(2).joined(separator: "/") }

    public func status(_ pr: URL) async throws -> PullStatus {
        let parts = Self.repo(of: pr).split(separator: "/")
        let q = """
        query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){pullRequest(number:$n){state mergeable \
        commits(last:1){nodes{commit{statusCheckRollup{state}}}}}}}
        """
        let d = try await data("POST", "/graphql", ["query": q, "variables": ["o": String(parts[0]), "r": String(parts[1]), "n": Self.number(of: pr)]])
        return try Self.parseStatus(d)
    }

    static func parseStatus(_ d: Data) throws -> PullStatus {
        struct R: Decodable {
            struct D: Decodable { let repository: Repo? }
            struct Repo: Decodable { let pullRequest: PR? }
            struct PR: Decodable { let state: String; let mergeable: String; let commits: Cs }
            struct Cs: Decodable { let nodes: [N] }
            struct N: Decodable { let commit: C }
            struct C: Decodable { let statusCheckRollup: S? }
            struct S: Decodable { let state: String }
            let data: D?
        }
        guard let p = try JSONDecoder().decode(R.self, from: d).data?.repository?.pullRequest else { throw Trouble("GitHub could not find that pull request.") }
        let checks: PullStatus.Checks
        switch p.commits.nodes.first?.commit.statusCheckRollup?.state {
        case nil: checks = .none
        case "SUCCESS": checks = .passed
        case "PENDING", "EXPECTED": checks = .running
        default: checks = .failed
        }
        return PullStatus(state: p.state, checks: checks, mergeable: p.mergeable)
    }

    // MARK: writing

    public func openPR(_ repo: String, branch: String, base: String, title: String, body: String) async throws -> URL {
        struct R: Decodable { let htmlUrl: URL }
        return try Self.decoder.decode(R.self, from: await data("POST", "/repos/\(repo)/pulls", ["title": title, "head": branch, "base": base, "body": body])).htmlUrl
    }

    public func merge(_ pr: URL) async throws {
        let path = "/repos/\(Self.repo(of: pr))/pulls/\(Self.number(of: pr))/merge"
        do { _ = try await data("PUT", path, ["merge_method": "squash"]) }
        catch let e as Trouble where e.text.lowercased().contains("not allowed") { _ = try await data("PUT", path, ["merge_method": "merge"]) }
    }

    public func close(_ issue: Issue) async throws {
        _ = try await data("PATCH", "/repos/\(issue.repo)/issues/\(issue.number)", ["state": "closed", "state_reason": "completed"])
    }

    /// Hand the issue to the fixer in GitHub Actions. This is how the iPhone fixes things: it has no git and no models.
    public func dispatch(_ issue: Issue, fixer: String) async throws {
        _ = try await data("POST", "/repos/\(fixer)/actions/workflows/fix.yml/dispatches",
                           ["ref": "main", "inputs": ["repo": issue.repo, "run_id": issue.failingRun ?? "", "issue": String(issue.number)]])
    }
}
