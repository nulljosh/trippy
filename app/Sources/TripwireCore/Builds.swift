import SwiftUI

/// Where one workflow stands on a project's main branch, from its newest run that says anything.
public struct Build: Identifiable, Hashable, Codable, Sendable {
    public enum State: String, Codable, Sendable, CaseIterable {
        case failed, stopped, running, passed
        public var words: String {
            switch self { case .failed: "Failing"; case .stopped: "Stopped by GitHub"; case .running: "Under way"; case .passed: "Passing" }
        }
    }
    public let repo: String, name: String, workflow: Int, run: Int, number: Int
    public var state: State
    public let at: Date, url: URL
    public var queued = false   // GitHub has not found it a machine yet
    public var again = false    // red, and a newer run that may turn it green has not finished
    var broke: Date?, mended: Date?   // the last time it was red: when that began, and the first pass after it
    var from: Date?, cut = false      // the oldest run GitHub gave, and whether there are older ones it did not
    static let page = 60
    public var id: String { "\(repo)/\(workflow)" }
    public var project: String { repo.split(separator: "/").last.map(String.init) ?? repo }
    /// The watcher files red workflows under the same words, so one failure never gets two issues.
    var title: String { "[tripwire] CI failing: \(name) #" }

    struct Run: Decodable {
        let id: Int; let name: String?; let workflowId: Int; let runNumber: Int; let status: String; let conclusion: String?
        let event: String; let createdAt: Date; let htmlUrl: URL; var path: String? = nil
    }

    /// `runs` come newest first. A run someone started by hand only counts when it passed: red, it went to whoever pressed the button.
    /// One that was cut short says nothing when an older one has an answer.
    /// Red stays red until a newer run has passed: a run can wait hours for a Mac, and the project is broken all that time.
    /// Dependabot's own runs are not the project's tests.
    static func latest(_ repo: String, _ runs: [Run]) -> [Build] {
        var order: [Int] = [], by: [Int: [Run]] = [:]
        for r in runs where (r.event != "workflow_dispatch" || r.conclusion == "success") && r.path?.contains("dependabot") != true {
            if by[r.workflowId] == nil { order.append(r.workflowId) }
            by[r.workflowId, default: []].append(r)
        }
        return order.compactMap { id in
            let all = by[id]!, said = ["success", "failure", "timed_out", "startup_failure"]
            let pick: (Run, State)
            let last = all.first { said.contains($0.conclusion ?? "") }, going = all[0].status != "completed"
            if going, last == nil || last?.conclusion == "success" { pick = (all[0], .running) }
            else if let r = last { pick = (r, r.conclusion == "success" ? .passed : .failed) }
            else if let r = all.first(where: { $0.conclusion == "cancelled" }) { pick = (r, .stopped) }
            else { return nil }
            let (r, s) = pick
            var out = Build(repo: repo, name: r.name ?? "Tests", workflow: id, run: r.id, number: r.runNumber, state: s, at: r.createdAt, url: r.htmlUrl, queued: going && all[0].status != "in_progress", again: going && s == .failed)
            let answers = all.filter { said.contains($0.conclusion ?? "") }
            if let newest = answers.firstIndex(where: { $0.conclusion != "success" }) {
                var first = newest
                while first + 1 < answers.count, answers[first + 1].conclusion != "success" { first += 1 }
                out.broke = answers[first].createdAt
                out.mended = newest > 0 ? answers[newest - 1].createdAt : nil
            }
            out.from = runs.last?.createdAt; out.cut = runs.count >= page
            return out
        }
    }
}

extension GitHub {
    /// The main branch of every project this account owns. Forks and archived ones are left out.
    public func builds() async throws -> (repos: [String], builds: [Build]) {
        struct Repo: Decodable, Sendable { let fullName: String; let archived: Bool; let fork: Bool; let defaultBranch: String }
        var repos: [Repo] = []
        for page in 1...10 {
            let part = try await get("/user/repos?affiliation=owner&sort=pushed&per_page=100&page=\(page)", as: [Repo].self)
            repos += part; if part.count < 100 { break }
        }
        let mine = repos.filter { !$0.archived && !$0.fork }
        var left = mine[...], out: [Build] = []
        try await withThrowingTaskGroup(of: [Build].self) { group in
            func next() { if let r = left.popFirst() { group.addTask { try await builds(r.fullName, r.defaultBranch) } } }
            for _ in 0..<6 { next() }
            while let part = try await group.next() { out += part; next() }
        }
        return (mine.map(\.fullName), out.sorted { $0.at > $1.at })
    }

    func builds(_ repo: String, _ branch: String) async throws -> [Build] {
        struct Runs: Decodable { let workflowRuns: [Build.Run] }
        struct Flow: Decodable { let state: String }
        let b = branch.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? branch
        do {
            var all = Build.latest(repo, try await get("/repos/\(repo)/actions/runs?branch=\(b)&per_page=\(Build.page)", as: Runs.self).workflowRuns)
            // A workflow that was deleted or switched off can never go green, so its last red run is not news.
            for x in all where x.state != .passed {
                let on = (try? await get("/repos/\(repo)/actions/workflows/\(x.workflow)", as: Flow.self).state == "active") ?? false
                if !on { all.removeAll { $0.id == x.id } }
            }
            return all
        } catch let t as Trouble where !t.stops && [403, 404].contains(t.status ?? 0) { return [] }   // no Actions there
    }
}

public extension Board {
    var red: [Build] { builds.filter { $0.state == .failed } }

    /// Reads them again when they are older than `age` seconds. It asks GitHub once per project, so not with every look at the issues.
    func loadBuilds(olderThan age: TimeInterval = 0) async {
        guard let github, let me, !readingBuilds, Date().timeIntervalSince(buildsAt ?? .distantPast) >= age else { return }
        readingBuilds = true; defer { readingBuilds = false }
        do {
            async let a = github.builds(), b = github.redPulls(me.login)
            let (all, red) = try await (a, b)
            if self.me?.id == me.id { everyRepo = all.repos; builds = all.builds; redPulls = red.red; goingPulls = red.going; buildsAt = Date(); buildsRead = true; countGreen() }
        } catch { trouble = error.localizedDescription; buildsAt = Date(); buildsRead = false }
    }

    /// The open issue about this failure, whoever filed it.
    func issue(for b: Build) -> Issue? { issues.first { $0.repo == b.repo && $0.title.hasPrefix(b.title) && stage($0) != .merged } }

    /// Files the failure as an issue when there is none yet. From there it is fixed, checked and merged like any other.
    func report(_ b: Build) async -> Issue? {
        if let i = issue(for: b) { return i }
        guard !busy.contains(b.id) else { return nil }
        busy.insert(b.id); defer { busy.remove(b.id) }
        return await newIssue(b.repo, title: "\(b.title)\(b.number)", body: "[\(b.name) #\(b.number)](\(b.url.absoluteString)) failed on the main branch.\n\nFiled from Trippy's Tests page.")
    }

    func runAgain(_ b: Build) async {
        guard let github, !busy.contains(b.id) else { return }
        busy.insert(b.id); defer { busy.remove(b.id) }
        do { try await github.rerun(b.repo, run: b.run); if let n = builds.firstIndex(where: { $0.id == b.id }) { builds[n].state = .running } }
        catch { trouble = "\(b.project): \(error.localizedDescription)" }
    }
}

/// One workflow, with what can be done about it.
public struct BuildRow: View {
    @ObservedObject var board: Board
    let b: Build, height: CGFloat, fix: () -> Void, open: (Issue) -> Void
    @Environment(\.openURL) private var openURL
    public init(board: Board, _ b: Build, height: CGFloat = 28, fix: @escaping () -> Void, open: @escaping (Issue) -> Void) { self.board = board; self.b = b; self.height = height; self.fix = fix; self.open = open }

    static let icons: [Build.State: String] = [.failed: "xmark.circle.fill", .stopped: "pause.circle", .running: "circle.dotted", .passed: "checkmark.circle.fill"]
    static let tints: [Build.State: Color] = [.failed: Look.bad, .stopped: Look.sub, .running: Look.wait, .passed: Look.live]

    public var body: some View {
        let i = b.state == .failed ? board.issue(for: b) : nil, s = i.map { board.stage($0) }, waiting = board.busy.contains(b.id)
        HStack(spacing: 8) {
            Button { if let i { open(i) } else { openURL(b.url) } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: b.queued && !b.again ? "clock" : Self.icons[b.state]!).foregroundColor(Self.tints[b.state]!).font(.callout).frame(width: 18).accessibilityLabel(b.state.words)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(b.project).lineLimit(1)
                        Text([b.name, s.map { $0 == .working ? "being fixed" : $0.words.lowercased() } ?? (b.again ? "running again" : b.queued ? "waiting for a machine" : ""), s == nil ? b.at.ago : ""].filter { !$0.isEmpty }.joined(separator: ", ")).font(.caption).foregroundColor(Look.sub).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(i == nil ? "Open the run on GitHub" : "Open its issue")
            if b.state == .failed || b.state == .stopped {
                Group {
                    Button { Task { await board.runAgain(b) } } label: { Image(systemName: "arrow.clockwise").frame(width: height, height: height).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundColor(Look.sub).help("Run it again").accessibilityLabel("Run \(b.project) again")
                    if b.state == .failed, s == nil || [.open, .person, .failed].contains(s!) { Button("Fix", action: fix).buttonStyle(QuietButton(height: height)).accessibilityLabel("Fix \(b.project)") }
                }.disabled(waiting).opacity(waiting ? 0.4 : 1).fixedSize()
            }
        }.foregroundColor(Look.text)
        .contextMenu {
            if b.state == .failed || b.state == .stopped { Button("Run It Again") { Task { await board.runAgain(b) } } }
            Button("Open on GitHub") { openURL(b.url) }
        }
    }
}
