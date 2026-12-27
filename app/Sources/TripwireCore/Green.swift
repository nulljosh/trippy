import Foundation

/// An open pull request whose tests failed, whoever wrote it.
public struct RedPull: Identifiable, Hashable, Sendable {
    public let repo: String, number: Int, title: String, url: URL
    let sha: String, branch: String
    let conflicts: Bool   // tests can't run on it until someone settles that
    let own: Bool         // a branch in the project itself, by someone who may push there, that no other agent is on
    public var id: String { "\(repo)#\(number)" }
}

/// A project and everything its tests say: the main branch, and the pull requests that wait for it.
public struct Project: Identifiable, Sendable {
    public enum Pile: String, CaseIterable, Sendable { case failing = "Failing", stopped = "Stopped by GitHub", running = "Under way", passing = "Passing", none = "No tests" }
    public let repo: String, builds: [Build], pulls: [RedPull]
    public var id: String { repo }
    public var name: String { repo.split(separator: "/").last.map(String.init) ?? repo }
    public var red: [Build] { builds.filter { $0.state == .failed } }
    public var pile: Pile {
        if !red.isEmpty || !pulls.isEmpty { return .failing }
        if builds.isEmpty { return .none }
        if builds.contains(where: { $0.state == .stopped }) { return .stopped }
        return builds.contains { $0.state == .running } ? .running : .passing
    }
    /// What is failing, or what there is.
    public var what: String {
        guard pile == .failing else { return builds.isEmpty ? "Nothing runs on GitHub" : builds.map(\.name).joined(separator: ", ") }
        let pr = pulls.isEmpty ? [] : [pulls.count == 1 ? "pull request #\(pulls[0].number)" : "\(pulls.count) pull requests"]
        let all = (red.map(\.name) + pr).joined(separator: ", ")
        return all.prefix(1).uppercased() + all.dropFirst()
    }
}

extension GitHub {
    /// Open pull requests with failed tests, and the names of those that are still being tested. Drafts are held on purpose, so they are left out.
    func redPulls(_ login: String) async throws -> (red: [RedPull], going: Set<String>) {
        struct R: Decodable {
            struct D: Decodable { let search: S }
            struct S: Decodable { let pageInfo: Info; let nodes: [P] }
            struct Info: Decodable { let hasNextPage: Bool; let endCursor: String? }
            struct P: Decodable {
                struct Repo: Decodable { let nameWithOwner: String }; struct Who: Decodable { let login: String }
                struct Ls: Decodable { struct L: Decodable { let name: String }; let nodes: [L] }
                struct Cs: Decodable { struct N: Decodable { struct C: Decodable { struct Roll: Decodable { let state: String }; let statusCheckRollup: Roll? }; let commit: C }; let nodes: [N] }
                let number: Int, title: String, url: URL, mergeable: String, headRefName: String, headRefOid: String, isCrossRepository: Bool, authorAssociation: String
                let author: Who?, repository: Repo, labels: Ls?, commits: Cs
            }
            let data: D?
        }
        let q = """
        query($q:String!,$after:String){search(query:$q,type:ISSUE,first:50,after:$after){pageInfo{hasNextPage endCursor} nodes{... on PullRequest{number title url mergeable \
        headRefName headRefOid isCrossRepository authorAssociation author{login} repository{nameWithOwner} labels(first:20){nodes{name}} commits(last:1){nodes{commit{statusCheckRollup{state}}}}}}}}
        """
        var out: [RedPull] = [], going = Set<String>(), after: String?
        for _ in 1...20 {
            let d = try await data("POST", "/graphql", ["query": q, "variables": ["q": "user:\(login) is:pr is:open draft:false archived:false", "after": after as Any? ?? NSNull()] as [String: Any]])
            guard let s = try JSONDecoder().decode(R.self, from: d).data?.search else { throw Trouble("GitHub did not list the pull requests.") }
            for p in s.nodes {
                let state = p.commits.nodes.first?.commit.statusCheckRollup?.state ?? ""
                if ["PENDING", "EXPECTED"].contains(state) { going.insert("\(p.repository.nameWithOwner)#\(p.number)") }
                guard ["FAILURE", "ERROR"].contains(state) else { continue }
                let taken = p.labels?.nodes.contains { $0.name.hasPrefix("claude-pr-steward") } == true
                out.append(RedPull(repo: p.repository.nameWithOwner, number: p.number, title: p.title, url: p.url, sha: p.headRefOid, branch: p.headRefName, conflicts: p.mergeable == "CONFLICTING",
                                   own: !taken && !p.isCrossRepository && Self.ours(p.authorAssociation, p.author?.login)))
            }
            guard s.pageInfo.hasNextPage, let next = s.pageInfo.endCursor else { break }
            after = next
        }
        return (out, going)
    }
}

public extension Board {
    /// Every project, by name. A repo that only shows up through a run or a pull request counts too.
    var projects: [Project] {
        let b = Dictionary(grouping: builds, by: \.repo), p = Dictionary(grouping: redPulls, by: \.repo)
        return Set(everyRepo).union(b.keys).union(p.keys).map { Project(repo: $0, builds: b[$0] ?? [], pulls: p[$0] ?? []) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

#if os(macOS)
/// Fix all tests: a round every minute until nothing is failing, or until what is left needs a person.
/// A red main branch goes through an issue and a pull request like any other fix. A red pull request gets a commit on its own branch.
public extension Board {
    func startGreen(width: Int, openPRs: Bool) {
        guard !greening else { return }
        pullTries = [:]; reruns = [:]; pullNotes = [:]; filed = [:]; told = []; putBackParked(red); goGreen(width, openPRs)
    }
    /// The app was closed in the middle of it.
    func resumeGreen(width: Int, openPRs: Bool) { if session == .signedIn, !greening, UserDefaults.standard.bool(forKey: "greening") { goGreen(width, openPRs) } }

    func stopGreen() {
        greening = false; greenNote = ""; greenTask?.cancel(); pullQueue = []; singles[Self.pullWork]?.cancel()
        if greenSweep, sweeping != nil { sweep?.cancel(); progress = "Stopping" }
    }

    /// The Fix button on one project: one go at everything that is red there.
    func fixTests(in repo: String, width: Int, openPRs: Bool) {
        for p in redPulls where p.repo == repo { pullTries[p.id] = nil; pullNotes[p.id] = nil }
        let bad = red.filter { $0.repo == repo }
        bad.forEach { filed[Self.mark($0)] = nil; reruns[Self.mark($0)] = nil; told.remove(Self.mark($0)) }; putBackParked(bad)
        Task { await round(repo, width, openPRs) }
    }

    func fixing(_ p: Project) -> Bool {
        p.pulls.contains { live[$0.id] != nil || pullQueue.contains($0) } || p.red.contains { b in busy.contains(b.id) || issue(for: b).map { live[$0.id] != nil } == true }
    }
    func canFix(_ p: Project) -> Bool {
        p.pulls.contains { !$0.conflicts && $0.own && (pullTries[$0.id] ?? 0) < Self.mends || pullNotes[$0.id] != nil && $0.own }
            || p.red.contains { b in !b.again && (issue(for: b).map { [.open, .person, .failed].contains(stage($0)) } ?? true) }
    }
    /// What is being done about a failing project, or what stands in the way.
    func standing(_ p: Project) -> String? {
        if fixing(p) { return "Being fixed" }
        let its = p.red.compactMap { b in issue(for: b).map { record($0) } }
        if let r = its.first(where: { [.person, .failed].contains($0.stage) }) { return r.note.isEmpty ? "Stuck" : r.note }
        if let why = p.pulls.lazy.compactMap({ self.pullNotes[$0.id] }).first { return why }
        if its.contains(where: { $0.stage == .pr || $0.stage == .ready }) { return "A fix is waiting for its tests" }
        if p.red.contains(where: \.again) { return "Running again" }
        if let c = p.pulls.first(where: \.conflicts) { return "#\(c.number) conflicts with the main branch" }
        if p.pulls.contains(where: { !$0.own }) { return "Left to whoever wrote it" }
        return nil
    }
}

extension Board {
    static let pullWork = "red pulls", goingOn = "Going on until nothing is failing"
    static func mark(_ b: Build) -> String { "\(b.id)#\(b.number)" }
    func putBackParked(_ all: [Build]) { for b in all { if let i = issue(for: b), [.person, .failed].contains(stage(i)) { putBack(i) } } }

    private func goGreen(_ width: Int, _ openPRs: Bool) {
        greening = true; greenNote = Self.goingOn
        greenTask?.cancel()
        greenTask = Task {
            while greening, !Task.isCancelled {
                await round(nil, width, openPRs)
                if Task.isCancelled { return }
                if let end = verdict() { greening = false; greenNote = end; return }
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    /// Why the loop is over, or nil while there is still something to do or to wait for.
    func verdict(now: Date = Date()) -> String? {
        guard buildsRead, singles[Self.pullWork] == nil, pullQueue.isEmpty else { return nil }
        // A fix that just went in, or a run started again, shows up on GitHub a moment later.
        func soon(_ b: Build) -> Bool { filed[Self.mark(b)].map { now.timeIntervalSince($0) < 1800 } ?? true }
        let stopped = builds.filter { $0.state == .stopped }
        let waits = red.contains { b in
            if b.again { return true }
            guard let i = issue(for: b) else { return soon(b) }
            return i.trusted && !i.blocked && ![.person, .failed].contains(stage(i)) && !(stage(i) == .ready && record(i).unsent != true)   // ready and not on its way: held for a look
        } || redPulls.contains(where: workable) || stopped.contains(where: soon)
            // What Trippy touched has to come back green before this is over.
            || pullTries.keys.contains(where: goingPulls.contains) || builds.contains { $0.state == .running && filed[Self.mark($0)] != nil }
        if waits { return nil }
        return red.isEmpty && redPulls.isEmpty && stopped.isEmpty ? "Nothing is failing" : "What is left is stuck"
    }
    func workable(_ p: RedPull) -> Bool { p.own && !p.conflicts && pullNotes[p.id] == nil && (pullTries[p.id] ?? 0) < Self.mends }

    /// One look at everything that is red, and a start on whatever nobody is on yet.
    func round(_ repo: String?, _ width: Int, _ openPRs: Bool) async {
        guard let engine = engineNow?() else { return }
        if let why = await engine.missing() { trouble = why; if repo == nil { greening = false; greenNote = "" }; return }
        await loadBuilds(olderThan: 240)
        // An issue is only filed on news: a fix that went in a moment ago may have turned it green.
        if red.contains(where: fresh) { await loadBuilds(olderThan: 30) }
        guard buildsRead, !Task.isCancelled else { return }

        for b in builds where b.state == .stopped && (repo == nil || b.repo == repo) { await startAgain(b) }
        var ids = Set<String>()
        for b in red where repo == nil || b.repo == repo {
            if Task.isCancelled { return }
            if let i = await take(b), stage(i) == .open, !b.again, i.trusted, !i.blocked { ids.insert(i.id) }
        }
        if !ids.isEmpty, sweeping == nil { start(.init(repo: nil, only: ids, width: width, openPRs: openPRs), engine: engine); greenSweep = true }
        for p in redPulls where (repo == nil || p.repo == repo) && workable(p) && !pullQueue.contains(p) && live[p.id] == nil { pullQueue.append(p) }
        if let words = hold(engine)?.full {   // the plan is full or the Mac is busy, so say so and wait
            if greening { greenNote = words } else { trouble = words }
        } else if greening { greenNote = Self.goingOn }
        workPulls()
    }

    func fresh(_ b: Build) -> Bool { !b.again && issue(for: b) == nil && !told.contains(Self.mark(b)) }
    /// The issue for a red run, filed when it is news. A run no machine ever took is started again instead: the code is not at fault.
    func take(_ b: Build) async -> Issue? {
        let m = Self.mark(b)
        if let i = issue(for: b) { filed[m] = Date(); told.insert(m); return i }
        guard fresh(b) else { return nil }
        if await neverRan(b) { await startAgain(b); return nil }
        filed[m] = Date(); told.insert(m)   // also when filing fails, so that is not tried every minute
        return await report(b)
    }

    func startAgain(_ b: Build) async {
        let m = Self.mark(b)
        guard reruns[m, default: 0] < Self.mends else { return }
        reruns[m, default: 0] += 1; filed[m] = Date(); await runAgain(b)
    }
    /// It is red, but no job left a log that says anything is wrong with the code. No answer from GitHub is not a yes.
    func neverRan(_ b: Build) async -> Bool {
        guard let github else { return false }
        do { return try await github.failedLog(b.repo, run: String(b.run)).map(GitHub.unlucky) ?? true } catch { return false }
    }

    /// Red pull requests are corrected one at a time.
    func workPulls() {
        guard singles[Self.pullWork] == nil, !pullQueue.isEmpty else { return }
        singles[Self.pullWork] = Task {
            defer { singles[Self.pullWork] = nil }
            while !Task.isCancelled, let engine = engineNow?(), !pullQueue.isEmpty {
                if full(engine) { await rest(engine); continue }   // what was asked for is kept until there is room
                await Shell.$yielding.withValue(greening) { await correct(pullQueue.removeFirst(), engine: engine) }
            }
            pullQueue = []   // the next round finds what is left
        }
    }

    /// Starts tests again that never got a machine, or adds a commit to the branch that makes them pass. Merging stays as it was.
    func correct(_ p: RedPull, engine: Engine) async {
        let its = issues.filter { record($0).pr == p.url }
        guard let github, let me, p.own, !p.conflicts, its.allSatisfy({ live[$0.id] == nil && record($0).undo == nil }), tending.insert(p.url).inserted else { return }
        defer { tending.remove(p.url) }
        let tried = pullTries[p.id] ?? 0
        do {
            let log: String
            switch try await github.red(p.repo, sha: p.sha) {
            case .waiting: return
            case .elsewhere: pullNotes[p.id] = "The failing check does not run on GitHub Actions"; return
            case .dropped(let runs):
                pullTries[p.id] = tried + 1
                for run in runs { try await github.rerun(p.repo, run: run) }
                redPulls.removeAll { $0.id == p.id }; goingPulls.insert(p.id); return
            case .broke(let l): log = l
            }
            // The first go is Sonnet's at least. After that it is Opus's.
            let engine = engine.proof?.engine ?? (tried > 0 ? engine.top : engine.at(2, thrifty: thrifty))
            guard engine.kind != .ollama else { pullNotes[p.id] = "Correcting a pull request needs Claude"; return }
            // Never the main branch, never someone else's copy, and never on top of a commit nobody looked at.
            let head = try await github.head(p.url), main = try await github.defaultBranch(p.repo)
            guard head.sha == p.sha, head.repo == p.repo, head.branch != main, try await github.status(p.url).state == "OPEN" else { return }
            let i = Issue(repo: p.repo, number: p.number, title: p.title, body: "Make the failing tests of this pull request pass without changing what it is for.", author: me.login, updated: Date()), id = p.id
            pullTries[id] = tried + 1; logs[id] = []; live[id] = Live(steps: [.code, .write, .send]); defer { live[id] = nil }
            let why = try await billed(its, on: i) { try await Fixer(github: github, token: token, me: me, engine: engine).mend(p.url, branch: head.branch, sha: p.sha, for: i, failing: log, objection: nil,
                step: { s in Task { @MainActor in self.live[id]?.step = s } }) { l in Task { @MainActor in self.log(id, l) } } }
            if let why { pullNotes[id] = why; return }
            redPulls.removeAll { $0.id == id }; goingPulls.insert(id)
            for x in its { set(x) { if !$0.stays { $0.unread(); $0.note = "" }; $0.reran = nil }; pulls[x.id] = nil; green[x.id] = nil }
        } catch {
            if Task.isCancelled { return }
            if (error as? Trouble)?.stops == true { trouble = error.localizedDescription; pullQueue = []; return }   // the plan or the setup, not this one
            log(p.id, error.localizedDescription)
            pullTries[p.id] = max(tried + 1, pullTries[p.id] ?? 0)
            if tried + 1 >= Self.mends { pullNotes[p.id] = error.localizedDescription }
        }
    }
}
#endif
