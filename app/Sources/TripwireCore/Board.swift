import Foundation
import SwiftUI

/// Everything on screen: the issues, what has happened to each, and the sweep that works through them.
@MainActor public final class Board: ObservableObject {
    @Published public var issues: [Issue] = []
    @Published public var records: [String: Record] = [:]
    @Published public var logs: [String: [String]] = [:]
    @Published public var live: [String: Live] = [:]   // the issues being worked on right now
    /// Oldest first, the one order for the list, the live view and the menu bar, so rows do not jump about.
    public var going: [String] { live.sorted { $0.value.began != $1.value.began ? $0.value.began < $1.value.began : $0.key < $1.key }.map(\.key) }
    @Published public var done: [String] = []          // what this sweep has finished, newest first
    @Published public var total = 0                    // how many it set out to try
    @Published public var pulls: [String: PullStatus] = [:]
    @Published public var loading = false
    @Published public var trouble: String?
    @Published public var me: GitHub.User?
    @Published public var sweeping: String?        // the scope's name while a sweep runs
    @Published public var progress = ""
    @Published public var loadedAt: Date?
    @Published public internal(set) var usage: Usage?     // how full the Claude plan is, once it is known
    @Published public internal(set) var resting: String?  // the sweep waits, for a limit to reset or for this Mac
    @Published public internal(set) var builds: [Build] = []   // the tests on each project's main branch
    @Published public internal(set) var readingBuilds = false
    public internal(set) var buildsAt: Date?
    var buildsRead = false                                          // the last look got an answer
    @Published public internal(set) var streak: Streak?             // how long every main branch has been green
    @Published public internal(set) var everyRepo: [String] = []    // each project on the account, with or without tests
    @Published public internal(set) var redPulls: [RedPull] = []    // open pull requests whose tests failed
    var goingPulls: Set<String> = []                                // the ones whose tests have not finished
    @Published public internal(set) var pullNotes: [String: String] = [:]   // why Trippy could not correct one
    /// Fix all was pressed on the Tests page: it goes on until nothing is failing, also after the app was closed.
    @Published public internal(set) var greening = false { didSet { if file != nil, greening != oldValue { UserDefaults.standard.set(greening, forKey: "greening") } } }
    @Published public internal(set) var greenNote = ""
    #if os(macOS)
    public let mac = MacWatch()
    var greenTask: Task<Void, Never>?, greenSweep = false, pullQueue: [RedPull] = [], pullTries: [String: Int] = [:], reruns: [String: Int] = [:]
    var filed: [String: Date] = [:]   // when a red run was last seen to have an issue, or was started again
    var told: Set<String> = []        // the red runs that have had their issue
    #endif
    @Published public internal(set) var apps: [StoreApp] = []   // everything on the App Store account
    @Published public internal(set) var rejections: [String: Rejection] = [:]
    @Published public internal(set) var icons: [String: URL] = [:]
    @Published public internal(set) var readingApps = false
    @Published public internal(set) var storeTrouble: String?
    public internal(set) var appsAt: Date?
    var lastID: Int?   // whose history is kept while nobody is signed in
    @Published public internal(set) var tallies: [Tally] = []   // how much was open, over time: the Progress page
    var talliedAt: Date?, tallying = false
    var talliesFile: URL? { file?.deletingLastPathComponent().appendingPathComponent("progress.json") }
    @Published public var sampleWords: String?   // the film types with this
    var homes = (UserDefaults.standard.dictionary(forKey: "appHomes") as? [String: String] ?? [:]).filter { !$0.value.isEmpty && !$0.value.hasSuffix(".github.io") }   // app to project; empty means none was found
    @Published public var diffs: [String: String] = [:]   // the code in a pull request that was not written on this device

    @Published public var session = Session.checking
    @Published public var signInNote: String?     // why the sign-in screen is up, when there is a reason
    @Published public var busy: Set<String> = []  // issues whose pull request is being opened right now

    public var github: GitHub?
    var token = ""
    /// Where the sign-in is kept, and how to ask the GitHub command line tool for its own. Both nil in previews.
    public var tokens: TokenStore?
    public var cli: (() async -> String?)?
    var connecting = false
    var signing = 0       // sign-in screens that are in the middle of signing someone in
    var stayOut = false   // signed out on purpose, so nothing signs back in by itself
    var refused = ""      // the last sign-in GitHub turned down, so it is not sent again every minute
    /// Stop was pressed. Running in the background leaves the list alone until someone starts it again.
    @Published public internal(set) var paused = false { didSet { if file != nil, paused != oldValue { UserDefaults.standard.set(paused, forKey: "paused") } } }
    let file: URL?
    /// The list as it was last time, so a launch shows it at once and only asks GitHub what changed.
    struct Saved: Codable { var login: String, id: Int, at: Date, full: Date, issues: [Issue] }
    var listFile: URL? { file?.deletingLastPathComponent().appendingPathComponent("issues.json") }
    /// The App Store side of the same: apps, icons and what Apple said, from last time.
    struct SavedApps: Codable { var at: Date, apps: [StoreApp], icons: [String: URL], rejections: [String: Rejection] }
    var appsFile: URL? { file?.deletingLastPathComponent().appendingPathComponent("apps.json") }
    var readAll: Date?   // when the whole list was last read, not only the changes

    /// `store` nil keeps nothing on disk (tests, previews).
    public init(store: URL? = Board.defaultStore) {
        file = store
        paused = store != nil && UserDefaults.standard.bool(forKey: "paused")
        if store != nil { noMac = Set(UserDefaults.standard.stringArray(forKey: "noMac") ?? []) }
        #if os(macOS)
        if store != nil {
            usage = UserDefaults.standard.data(forKey: "usage").flatMap { try? JSONDecoder().decode(Usage.self, from: $0) }
            weak var me = self
            Engine.heard = { [weak me] u in Task { @MainActor [weak me] in me?.hear(u) } }
        }
        #endif
        // Keep a copy of a file we cannot read, so the next save cannot destroy it.
        if let store, let d = try? Data(contentsOf: store), (try? JSONDecoder().decode([String: Record].self, from: d)) == nil {
            try? FileManager.default.copyItem(at: store, to: store.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
        }
        if let store, let d = try? Data(contentsOf: store), let r = try? JSONDecoder().decode([String: Record].self, from: d) {
            records = r.mapValues { r in
                var r = r
                // The app quit mid-fix. If that was a second try, the first fix is still good: its exact files are in the checkout's git.
                if r.stage == .queued || (r.stage == .working && r.sent == nil) { r.stage = r.patch?.tree != nil ? .ready : .open }
                if r.stage == .ready, !FileManager.default.fileExists(atPath: r.patch?.dir ?? "") { r.stage = .open; r.patch = nil }
                // Older versions set these aside without trying them.
                if r.stage == .person, r.again == nil, r.done == nil, r.options == nil, r.asked == nil, !["You turned", "Its pull request", "No pull request"].contains(where: r.note.hasPrefix) { r.stage = .open; r.later = true; r.note = "" }
                return r
            }
        }
        if let listFile, let d = try? Data(contentsOf: listFile), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            issues = s.issues; me = .init(login: s.login, id: s.id); loadedAt = s.at; readAll = s.full
        }
        if let appsFile, let d = try? Data(contentsOf: appsFile), let s = try? JSONDecoder().decode(SavedApps.self, from: d) {
            apps = s.apps; icons = s.icons; rejections = s.rejections; appsAt = s.at
        }
        if let talliesFile, let d = try? Data(contentsOf: talliesFile), let t = try? JSONDecoder().decode([Tally].self, from: d) { tallies = t }
        if let streakFile { streak = Streak.read(streakFile) }
    }

    public nonisolated static var defaultStore: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tripwire")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("state.json")
    }

    func save() { if let file { try? JSONEncoder().encode(records).write(to: file, options: .atomic) } }

    public func record(_ i: Issue) -> Record { records[i.id] ?? Record(fingerprint: i.fingerprint) }
    public func stage(_ i: Issue) -> Stage { records[i.id]?.stage ?? .open }
    public func set(_ i: Issue, _ change: (inout Record) -> Void) {
        var r = record(i); let old = r; change(&r); r.close(from: old.stage)
        guard records[i.id] != r else { return }   // most news is no news, and a change is drawn and the whole file written
        records[i.id] = r; save()
        if let end = r.past?.last?.end, old.past?.last?.end == nil, let was = old.past?.last?.at, was == r.past?.last?.at {
            // From "ready" it was a person who turned it down.
            tell(i, r.redone ?? 0 > old.redone ?? 0 ? .moved : end == .person && old.stage == .ready ? .closed : Go.Fate(rawValue: end.rawValue)!, pr: old.pr ?? r.pr)
        }
    }
    public func log(_ id: String, _ line: String) { logs[id, default: []].append(line) }

    // MARK: loading

    /// Reads the changes since last time when it can. The whole list is read once an hour, when a person presses Refresh, and for one repo.
    public func load(_ scope: String? = nil, all: Bool = false) async {
        guard let github, let me, !loading else { return }
        loading = true; defer { loading = false }
        do {
            let s = scope ?? me.login, began = Date(), old = issues
            // Search runs a little behind, so each look overlaps the one before it.
            let since = scope == nil && !all && began.timeIntervalSince(readAll ?? .distantPast) < 3600 ? loadedAt?.addingTimeInterval(-300) : nil
            @Sendable func list() async throws -> [Issue] {
                guard let since else { return try await github.issues(s) }
                let (open, gone) = try await github.changes(s, since: since)
                let moved = Set(open.map(\.id)).union(gone)
                return (open + old.filter { !moved.contains($0.id) }).sorted { $0.updated > $1.updated }
            }
            async let a = list()
            async let b = github.openFixes(s)
            async let c = github.others(s)
            let (fresh, fixes, others) = try await (a, b, c)
            guard self.me?.id == me.id else { return }  // signed out while it was reading
            // An issue that was fixed this session stays visible, so a merge does not just vanish.
            if issues != fresh { issues = fresh }
            var parked = 0
            for i in fresh {
                if let r = records[i.id], r.fingerprint != i.fingerprint, ![.working, .queued, .ready].contains(r.stage) { records[i.id] = nil }
                if let pr = fixes[i.id], records[i.id]?.left != pr { set(i) { if $0.pr != pr { $0.unread() }; $0.stage = .pr; $0.pr = pr; $0.ours = true } }
                else if let o = others[i.id], [.open, .person, .failed].contains(stage(i)) {
                    // Someone else's to correct and merge. Trippy only waits for it, and goes on with the rest of the issue after.
                    set(i) { $0.stage = .pr; $0.pr = o.pr; $0.partial = o.part; $0.patch = nil; $0.ours = nil; $0.shared = nil; $0.unsent = nil; $0.unread(); $0.note = "" }
                }
                else if let r = records[i.id], r.stage == .pr, r.undo != nil { continue }   // a fix being taken back: checkPulls sees how that ends
                else if let r = records[i.id], let shut = r.closed, began.timeIntervalSince(shut) < 900 { continue }   // GitHub's list runs a little behind
                else if let r = records[i.id], r.stage == .merged, Self.more(r) { nextPart(i) }
                else if let r = records[i.id], let pr = r.pr, r.stage == .pr || r.stage == .person && r.note == Self.oldParked && parked < 20 {
                    if r.stage == .person { parked += 1 }   // up to 2.9 these were left for good; a few each time, so GitHub is not asked a hundred things at once
                    guard let landed = await self.landed(pr) else { continue }   // still open, or GitHub did not answer
                    if landed, Self.more(r) { nextPart(i) }   // someone merged it by hand, alone or together with others
                    else {
                        set(i) { if landed { $0.landed() }; $0.stage = .person; $0.note = r.closed != nil ? "Its issue was opened again after Trippy closed it." : landed ? "Its pull request is merged and the issue is still open." : "Its pull request was closed without merging." }
                    }
                } else if let r = records[i.id], r.stage == .pr || r.stage == .merged {
                    // The issue is open with no open fix: the pull request was merged without closing it.
                    set(i) { $0.stage = .person; $0.note = r.closed != nil ? "Its issue was opened again after Trippy closed it." : "Its pull request is merged and the issue is still open." }
                } else if let r = records[i.id], r.stage == .working, let sent = r.sent, began.timeIntervalSince(sent) > 3600 {
                    set(i) { $0.stage = .person; $0.sent = nil; $0.note = "No pull request came back within an hour. The issue on GitHub says why." }
                }
            }
            wake(began); trouble = nil; loadedAt = began
            if scope == nil {
                if since == nil { readAll = began }
                if let listFile, since == nil || old != fresh {
                    try? JSONEncoder().encode(Saved(login: me.login, id: me.id, at: began, full: readAll ?? began, issues: fresh)).write(to: listFile, options: .atomic)
                }
            }
        } catch {
            if Self.unusable(error) { leave(error.localizedDescription) } else { trouble = error.localizedDescription }
        }
    }

    /// Nothing is left for good. An issue with a question is tried again without an answer too: a day later when something broke, a week later when it was stuck, then less and less often.
    func wake(_ now: Date) {
        for i in issues { if let r = records[i.id], [.person, .failed].contains(r.stage), let t = r.again, t <= now { set(i) { $0.stage = .open; $0.later = true; $0.again = nil } } }
    }
    nonisolated static func nextTry(_ tries: Int, broke: Bool, now: Date = Date()) -> Date { now.addingTimeInterval((broke ? 1 : 7) * 86_400 * pow(2, Double(min(max(tries, 1), 4) - 1))) }

    // MARK: views of the list

    /// How far the sweep is, counting the steps of the issues in hand, 0 to 1.
    public func share(_ now: Date) -> Double { total == 0 ? 0 : min(1, (Double(done.count) + live.values.reduce(0) { $0 + $1.whole(now) }) / Double(total)) }
    public var share: Double { share(Date()) }

    public var repos: [(repo: String, count: Int)] {
        Dictionary(grouping: issues, by: \.repo).map { ($0.key, $0.value.filter { stage($0) != .merged }.count) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
    }
    /// The projects with an issue in hand and what is going on in each, the one started first on top.
    public var hands: [(repo: String, work: [Live])] {
        var out: [(repo: String, work: [Live])] = []
        for id in going {
            guard let l = live[id], let cut = id.lastIndex(of: "#") else { continue }
            let repo = String(id[..<cut])
            if let n = out.firstIndex(where: { $0.repo == repo }) { out[n].work.append(l) } else { out.append((repo, [l])) }
        }
        return out
    }
    /// How much of each project has a fix, 0 to 1.
    public var shares: [String: Double] {
        Dictionary(grouping: issues, by: \.repo).mapValues { l in Double(l.filter { [.ready, .pr, .merged].contains(stage($0)) }.count) / Double(l.count) }
    }
    public func issues(in repo: String?) -> [Issue] { repo == nil ? issues : issues.filter { $0.repo == repo } }
    /// What a sweep would take: everything, with the hard ones last.
    /// GitHub lends an account a handful of machines. Once this many fixes of one project wait for them, another only makes the line longer
    /// and goes stale in it, so the project's other issues wait for one to land. Red tests and rejections go ahead.
    /// The machines are shared by every project, so there is a limit on the whole line too.
    nonisolated static let mostWaiting = 3, mostInLine = 20
    /// Projects whose pull requests are tested without a Mac, as far as seen. Their fixes are through in minutes, so they are written first.
    var noMac: Set<String> = [] { didSet { if file != nil, noMac != oldValue { UserDefaults.standard.set(noMac.sorted(), forKey: "noMac") } } }
    func inLine() -> [String: Int] {
        Dictionary(grouping: issues.filter { stage($0) == .pr && pulls[$0.id]?.checks == .running && record($0).pr != nil }, by: \.repo).mapValues { Set($0.compactMap { record($0).pr }).count }
    }
    /// Counts the line once and answers for any number of issues.
    func jam() -> (Issue) -> Bool {
        #if os(macOS)
        if autoMerge {
            // Finished fixes go out together, so the machines no longer decide what may be written. What lies waiting does: it goes stale.
            let kept = Dictionary(grouping: unsent(in: nil), by: \.repo).mapValues(\.count), quick = noMac, all = kept.filter { !quick.contains($0.key) }.values.reduce(0, +)
            return { !Self.urgent($0) && (all >= Self.mostKeptInAll && !quick.contains($0.repo) || kept[$0.repo, default: 0] >= Self.mostKept) }
        }
        #endif
        let line = inLine(), full = line.values.reduce(0, +) >= Self.mostInLine
        return { $0.failingRun == nil && !$0.title.hasPrefix("[tripwire] App Store:") && (full || line[$0.repo, default: 0] >= Self.mostWaiting) }
    }
    func jammed(_ i: Issue) -> Bool { jam()(i) }

    public func waiting(in repo: String?) -> [Issue] {
        let all = issues(in: repo).filter { stage($0) == .open && $0.trusted && !$0.blocked }
        func quickFirst(_ l: [Issue]) -> [Issue] { l.filter { noMac.contains($0.repo) } + l.filter { !noMac.contains($0.repo) } }
        let now = all.filter { record($0).answered == true }, rest = all.filter { record($0).answered != true }
        return now + quickFirst(rest.filter { !hard($0) }) + quickFirst(rest.filter(hard))
    }
    func unsent(in repo: String?) -> [Issue] {
        issues(in: repo).filter { stage($0) == .ready && record($0).unsent == true && record($0).patch?.tree != nil && $0.trusted && !$0.blocked }
    }
    func hard(_ i: Issue) -> Bool { records[i.id]?.later == true || i.labels.contains { $0.lowercased() == "blocked" } }
    /// Pull requests nobody has merged yet.
    public var openPulls: Int { issues.filter { stage($0) == .pr }.count }
    public var openIssues: Int { issues.filter { stage($0) != .merged }.count }

    /// What one press may merge: Trippy's own fixes whose tests passed and that nobody holds. Anything else takes a press of its own.
    func sure(_ i: Issue) -> Bool { stage(i) == .pr && mine(i) && pulls[i.id]?.tested == true && record(i).held == nil }
    public var mergeable: Int { issues.filter(sure).count }
    /// Pull requests that could be merged by hand but that the button leaves alone.
    public var leftOut: Int { issues.filter { stage($0) == .pr && pulls[$0.id]?.canMerge == true && !sure($0) }.count }
    public var leftOutWords: String? { leftOut == 0 ? nil : "\(leftOut) left out: held, not tested or not Trippy's" }

    public func checkPulls(in repo: String? = nil) async {
        guard let github else { return }
        var tended = Set<URL>()
        for i in issues(in: repo) {
            guard stage(i) == .pr, let pr = record(i).pr, !tended.contains(pr), let s = try? await github.status(pr) else { continue }
            if pulls[i.id] != s { pulls[i.id] = s }
            #if os(macOS)
            if record(i).undo != nil { tended.insert(pr); await tendUndo(issues.filter { stage($0) == .pr && record($0).pr == pr }, pr, s); continue }
            let all = together(pr)
            if !all.isEmpty, s.state != "CLOSED", let engine = engineNow?() {
                tended.insert(pr); all.forEach { pulls[$0.id] = s }
                await tend(all, pr, s, engine: engine); continue
            }
            #endif
            if s.state == "MERGED" { set(i) { $0.stage = .merged } }
            let mine = mine(i)   // anyone else's pull request is left to whoever wrote it
            if s.state == "CLOSED", !mine { pulls[i.id] = nil; set(i) { $0.stage = .open; $0.pr = nil } }
            #if os(macOS)
            if autoMerge, mine, !s.draft, !record(i).stays, let engine = engineNow?(), !full(engine) {
                let no = record(i).held != nil && s.sha != nil && record(i).reviewed == s.sha   // read already, and the answer was no
                if s.state == "OPEN", s.mergeable == "CONFLICTING" { await redo(i, pr, engine: engine) }
                else if s.state == "OPEN", s.checks == .failed || no { await mend(i, pr, s, engine: engine) }
                else if ripe(i.id, s) { await settle([i], pr, engine: engine) }
            }
            #endif
        }
        #if os(macOS)
        await watchLanded()
        if let engine = engineNow?() { await sendKept(in: repo, engine: engine) }
        #endif
    }

    #if os(macOS)
    /// The engine picked in Settings, for work nobody pressed a button for.
    public var engineNow: (() -> Engine)?
    private var settling: Set<String> = []
    var answers: ((String) async throws -> String)?, heard: [String] = []   // stands in for the last reader in tests, and what it was asked
    var lagging: Set<String> = []   // commits that lack something from the main branch and wait for their turn
    var tending: Set<URL> = [], packing = false   // shared pull requests being looked at, and one being made

    // MARK: the plan's limits

    /// Where a sweep stops by itself, in percent of each limit. Settings can move it; 0 there means automatic.
    public nonisolated static let stops = (five: 85, week: 95)
    static func stop(_ key: String, _ usual: Int) -> Int { let n = UserDefaults.standard.integer(forKey: key); return n > 0 ? n : usual }
    /// On automatic, a week that is running out early gets the smaller models first.
    var thrifty: Bool { UserDefaults.standard.integer(forKey: "stopWeek") == 0 && usage?.ahead() == true }
    var room: Usage.Room { usage?.room(five: Self.stop("stopFive", Self.stops.five), week: Self.stop("stopWeek", Self.stops.week)) ?? .full }

    var measure: (Engine) async -> Usage? = { await $0.measure() }   // a test answers for Claude here
    func hear(_ u: Usage) {
        usage = usage?.merged(with: u) ?? u
        if file != nil, let d = try? JSONEncoder().encode(usage) { UserDefaults.standard.set(d, forKey: "usage") }
    }
    func spent(_ engine: Engine) -> Bool { if engine.usesPlan, case .none = room { return true }; return false }
    /// This Mac's limit for an engine. A model on GitHub's machines costs this one little, so only heat and memory can stop it.
    func macRoom(_ engine: Engine) -> Load.Room {
        guard engine.onGitHub else { return mac.pace.room }
        var l = mac.pace.load ?? Load(); l.mine = 0; l.others = 0
        if case .none(let why) = l.room(.all) { return .none(why) }
        return .full
    }
    /// Nothing nobody asked for is started when the plan is this full or the Mac this busy.
    func full(_ engine: Engine) -> Bool { hold(engine) != nil }
    /// Why nothing new is started right now, for the top of the list and in full. Nil when there is room.
    func hold(_ engine: Engine) -> (short: String, full: String)? {
        if case .none(let why) = macRoom(engine) { return ("Waiting for this Mac", "\(why) Carrying on when there is room.") }
        if engine.usesPlan, case .none(let until, let why) = room { return ("Resting until \(until.clock)", "\(why) Carrying on at \(until.clock).") }
        return nil
    }

    /// How many fixes may go on at once right now, up to `want`. Zero means wait.
    func allowed(_ engine: Engine, _ want: Int) async -> Int {
        let most = macRoom(engine).most(want)
        guard engine.usesPlan, most > 0 else { return most }   // asking about the plan starts a program too
        // The plan is shared with everything else that uses it, so a number that has been lying around is asked for again.
        if Date().timeIntervalSince(usage?.at ?? .distantPast) > 600, let u = await measure(engine) { hear(u) }
        switch room { case .full: return most; case .one: return 1; case .none: return 0 }
    }

    /// Waits until a limit has reset or the Mac has room again, or until someone moves the stop in Settings.
    /// A limit can also be reset early, so while it is the plan that is full, Claude is asked again every half hour.
    func rest(_ engine: Engine) async {
        defer { resting = nil }
        var asked = usage?.at ?? Date()
        while !Task.isCancelled, let h = hold(engine) {
            resting = h.short; progress = h.full
            if Date().timeIntervalSince(asked) > 1800, macRoom(engine).most(1) > 0, spent(engine) {
                asked = Date()
                if let u = await measure(engine) { hear(u); continue }
            }
            try? await Task.sleep(nanoseconds: 10_000_000_000)
        }
    }

    /// Merges a tested fix once it has been read and every rule in `judge` holds. A no stays on the list with its reason.
    func settle(_ all: [Issue], _ pr: URL, engine: Engine) async {
        guard let i = all.first, !record(i).stays, !settling.contains(i.id) else { return }
        settling.insert(i.id); defer { settling.remove(i.id) }
        do {
            switch try await judge(all, pr, engine: engine) {
            case .wait: return
            case .no(let why, let kind): hold(all, why, correctable: kind == .mistake)
            case .merged:
                if record(i).undo != nil { tookBack(all); return }
                for i in all { set(i) { $0.stage = .merged; $0.note = "" }; pulls[i.id] = PullStatus(state: "MERGED", checks: .passed) }
            }
        } catch { trouble = "\(i.id): \(error.localizedDescription)" }
    }

    /// Three corrections to a pull request, and then it waits for a person.
    nonisolated static let mends = 3
    var claimed: Set<String> = []      // issues an attempt has started on, before it shows as running
    var looked: [String: Date] = [:]   // when a red pull request was last looked into; GitHub only answers so many questions an hour

    /// A pull request that can't merge is not left lying there. A red check or a no from the reader is corrected on its own branch,
    /// and checks that never got a machine are started again. It then has to pass the checks and the reader like any other.
    func mend(_ i: Issue, _ pr: URL, _ s: PullStatus, engine: Engine, now: Date = Date()) async {
        let r = record(i), tried = r.mended ?? 0
        guard let github, let me, let sha = s.sha, i.trusted, !i.blocked, !r.stays, r.undo == nil, live[i.id] == nil, singles.isEmpty, tried < Self.mends,
              now.timeIntervalSince(looked[i.id] ?? .distantPast) > 600 else { return }
        looked[i.id] = now
        // The first go is Sonnet's at least. After that it is Opus's.
        let engine = engine.proof?.engine ?? (tried > 0 ? engine.top : engine.at(max(2, r.level ?? 2), thrifty: thrifty))
        guard engine.kind != .ollama else { return }
        do {
            var failing: String?
            if s.checks == .failed {
                switch try await github.red(i.repo, sha: sha) {
                case .waiting, .elsewhere: return
                case .dropped(let runs):
                    guard r.reran ?? 0 < 3 else { return }
                    for run in runs { try? await github.rerun(i.repo, run: run) }
                    set(i) { $0.reran = ($0.reran ?? 0) + 1 }; return
                case .broke(let log): failing = log
                }
            }
            let head = try await github.head(pr)
            guard head.sha == sha, Fixer.ours(head.branch, head.repo, i), singles.isEmpty, live[i.id] == nil else { return }
            let fixer = Fixer(github: github, token: token, me: me, engine: engine), id = i.id, objection = failing == nil ? r.held : nil, log = failing
            logs[id] = []; live[id] = Live(steps: [.code, .write, .send])
            singles[id] = Task {
                defer { singles[id] = nil; live[id] = nil }
                do {
                    let why = try await billed([i]) { try await fixer.mend(pr, branch: head.branch, sha: sha, for: i, failing: log, objection: objection, step: { s in Task { @MainActor in self.live[id]?.step = s } }) { l in Task { @MainActor in self.log(id, l) } } }
                    set(i) {
                        if let why { $0.mended = Self.mends; $0.held = $0.held ?? why; $0.correctable = nil; $0.reviewed = sha; $0.note = "Held: \($0.held ?? why)" }
                        else { $0.mended = tried + 1; $0.held = nil; $0.correctable = nil; $0.reviewed = nil; $0.note = ""; $0.reran = nil }   // the count stays, whatever the next reading says
                    }
                    if why == nil { pulls[id] = nil; green[id] = nil }
                } catch {
                    if Task.isCancelled || (error as? Trouble)?.stops == true { return }   // the plan or the setup, not this fix
                    set(i) { $0.mended = tried + 1 }; self.log(id, error.localizedDescription)
                }
            }
        } catch { trouble = "\(i.id): \(error.localizedDescription)" }
    }

    /// The main branch moved under this fix, so it is written again on top of it. Twice at most, one at a time.
    func redo(_ i: Issue, _ pr: URL, engine: Engine) async {
        guard let github, singles.isEmpty, i.trusted, record(i).redone ?? 0 < 2 else { return }
        do { try await github.close(pr: pr) } catch { trouble = error.localizedDescription; return }
        let n = (record(i).redone ?? 0) + 1
        pulls[i.id] = nil; set(i) { $0.stage = .open; $0.pr = nil; $0.redone = n }
        fixOne(i, engine: engine, openPR: true)
    }
    #endif

    /// Off until a person turns it on: merge a fix by itself once its tests pass.
    public var autoMerge: Bool { UserDefaults.standard.bool(forKey: "autoMerge") }
    var green: [String: Date] = [:]   // when the checks were first seen green
    /// Green on two looks a minute apart, because a slow check may not have signed up yet at the first one. That is one pass, seen twice:
    /// `judge` asks for the second.
    func ripe(_ id: String, _ s: PullStatus, now: Date = Date()) -> Bool {
        guard s.tested else { green[id] = nil; return false }
        guard let first = green[id] else { green[id] = now; return false }
        return now.timeIntervalSince(first) >= 60
    }

    /// What 2.9 and before wrote on every issue whose pull request a person had merged or closed.
    nonisolated static let oldParked = "Its pull request is closed and the issue is still open."
    /// The fix that landed said it was only a part, and there is still a go left.
    nonisolated static func more(_ r: Record) -> Bool { (r.patch?.part ?? r.partial) == true && (r.rounds ?? 0) < 4 }
    func nextPart(_ i: Issue) {
        set(i) { $0.landed(); $0.stage = .open; $0.later = true; $0.rounds = ($0.rounds ?? 0) + 1; $0.patch = nil; $0.pr = nil; $0.reviewed = nil; $0.ours = nil; $0.partial = nil; $0.note = ""; $0.options = nil; $0.asked = nil }
    }
    /// Did it reach the main branch, by itself or inside another one? Nil while it is open, or when GitHub did not answer.
    func landed(_ pr: URL) async -> Bool? {
        guard let github, let state = try? await github.status(pr).state else { return nil }
        if state == "MERGED" { return true }
        guard state == "CLOSED", let said = try? await github.comments(Issue(repo: GitHub.repo(of: pr), number: GitHub.number(of: pr), title: "", body: "")) else { return nil }
        // Several put together by hand: each one is closed with "Merged as part of #12."
        guard let n = said.reversed().lazy.compactMap({ $0.firstMatch(of: /Merged as part of #(\d+)/)?.output.1 }).first,
              let whole = URL(string: "https://github.com/\(GitHub.repo(of: pr))/pull/\(n)") else { return false }
        guard let its = try? await github.status(whole).state else { return nil }
        return its == "OPEN" ? nil : its == "MERGED"
    }

    /// Did Trippy write the pull request on this issue?
    func mine(_ i: Issue) -> Bool { record(i).patch != nil || record(i).ours == true }

    /// Every one the button counted, one at a time, re-checked before each. What it left out is merged by hand, one by one.
    public func mergeAll(in repo: String? = nil) async {
        for i in issues(in: repo) where sure(i) {
            #if os(macOS)
            // With auto-merge off nothing has read the files yet: a fix written on GitHub could carry a workflow or a key.
            guard let github, let pr = record(i).pr else { await merge(i, alone: false); continue }
            do {
                let r = try await github.review(pr)
                if let unread = r.unread { hold([i], unread, correctable: false); continue }
                await merge(i, alone: false, only: r.sha)
            } catch { trouble = error.localizedDescription }
            #else
            await merge(i, alone: false)
            #endif
        }
    }

    /// `alone` is a person who picked this very one, and then it may also be one without tests.
    public func merge(_ i: Issue, alone: Bool = true, only: String? = nil) async {
        if isSample, github == nil { sampleMerge(i); return }
        guard let github, let pr = record(i).pr else { return }
        do {
            let s = try await github.status(pr)  // look again: the checks may have changed since the button was drawn
            pulls[i.id] = s
            guard alone ? s.canMerge : s.tested, only == nil || only == s.sha else { trouble = "\(i.id): \(s.words)"; return }
            try await github.merge(pr, sha: s.sha)
            #if os(macOS)
            if record(i).undo != nil { tookBack(issues.filter { record($0).pr == pr }); return }
            landed(together(pr))
            #endif
            set(i) { $0.stage = .merged }
            pulls[i.id] = PullStatus(state: "MERGED", checks: s.checks)
        } catch { trouble = error.localizedDescription }
    }

    #if os(macOS)
    public struct Plan: Sendable {
        public var repo: String?
        public var limit: Int           // pull requests (or ready fixes) to stop after
        public var width: Int           // fixes at once
        public var openPRs: Bool        // false holds each fix for a look first
        public var only: Set<String>?   // just these issues, for a Fix on the Tests page
        public init(repo: String?, only: Set<String>? = nil, limit: Int = .max, width: Int = 1, openPRs: Bool = true) { self.repo = repo; self.only = only; self.limit = limit; self.width = width; self.openPRs = openPRs }
    }

    var sweep: Task<Void, Never>?
    var singles: [String: Task<Void, Never>] = [:]

    public func start(_ plan: Plan, engine: Engine) {
        guard sweeping == nil, sweep == nil else { return }
        greenSweep = false
        paused = false; sweeping = plan.repo ?? "every repo"   // said here and not in the task, or a second call in the same moment starts a second sweep
        sweep = Task {
            await Shell.$yielding.withValue(plan.only == nil) { await run(plan, engine: engine) }   // a sweep waits its turn, a click does not
            // An answer given meanwhile about an issue this sweep was not for.
            if trouble == nil, !Task.isCancelled, !paused, !quitting { workOnAnswers(engine, openPR: plan.openPRs) }
        }
    }

    /// Whether running in the background should take up what is waiting. After a sweep it rests a little, and longer after trouble,
    /// so a used-up plan or a broken setup is not hammered.
    public func shouldCarryOn(now: Date = Date()) -> Bool {
        session == .signedIn && sweeping == nil && !paused && !quitting && now >= rest && !waiting(in: nil).allSatisfy(jam())
    }
    var rest = Date.distantPast
    public func carryOn() { paused = false; rest = .distantPast }

    /// A sweep cut off by quitting the app, so it can carry on at the next launch. Finishing or pressing Stop clears it.
    static let unfinished = "unfinishedSweep"
    public static func leftOver() -> (repo: String?, limit: Int)? {
        guard let a = UserDefaults.standard.array(forKey: unfinished) as? [String], a.count == 2, let n = Int(a[1]), n > 0 else { return nil }
        return (a[0].isEmpty ? nil : a[0], n)
    }
    func remember(_ plan: Plan, fixed: Int) { if plan.only == nil { UserDefaults.standard.set([plan.repo ?? "", String(plan.limit == .max ? .max : plan.limit - fixed)], forKey: Self.unfinished) } }

    /// For quitting: everything in hand is let go, and the sweep is remembered so the next launch carries on with it.
    public func pause() async {
        quitting = true; greenTask?.cancel(); let all = [sweep].compactMap { $0 } + Array(singles.values)
        all.forEach { $0.cancel() }
        for t in all { await t.value }
    }
    private var quitting = false

    public func stop() { paused = true; greening = false; greenTask?.cancel(); halt() }
    /// Lets go of everything without it counting as a person pressing Stop.
    func halt() { UserDefaults.standard.removeObject(forKey: Self.unfinished); sweep?.cancel(); singles.values.forEach { $0.cancel() }; if sweeping != nil { progress = "Stopping" } }

    public func fixOne(_ i: Issue, engine: Engine, openPR: Bool) {
        guard singles[i.id] == nil, !busy.contains(i.id), stage(i) != .working else { return }
        singles[i.id] = Task {
            let why = await engine.missing()
            var bad: Trouble?
            if let why { trouble = why } else { bad = await attempt(i, engine: engine, openPR: openPR).1 }
            singles[i.id] = nil
            // An answered one that could not start keeps its place, so going on here would only try it again at once.
            if why == nil, bad?.stops != true, !Task.isCancelled { workOnAnswers(engine, openPR: openPR) }
        }
    }

    /// Send a fix back with a note saying what is wrong with it.
    public func again(_ i: Issue, note: String, engine: Engine) {
        guard singles[i.id] == nil, !busy.contains(i.id), stage(i) == .ready, let patch = record(i).patch, let github, let me else { return }
        singles[i.id] = Task {
            defer { singles[i.id] = nil; live[i.id] = nil }
            if let why = await engine.missing() { trouble = why; return }
            logs[i.id] = []; live[i.id] = Live(steps: [.write]); live[i.id]?.step = .write; let id = i.id
            let watch = follow(i); defer { watch.cancel() }
            set(i) { $0.stage = .working; $0.note = ""; $0.unsent = nil }   // someone is looking at it now, so it is theirs to send
            do {
                let out = try await billed([i]) { try await Fixer(github: github, token: token, me: me, engine: engine.top).again(patch, for: i, note: note) { l in Task { @MainActor in self.log(id, l) } } }
                set(i) {
                    $0.stage = .ready
                    switch out { case .ready(let p): $0.patch = p; case .person(let why), .done(let why): $0.note = "The fix is as it was. \(Ask(why).question)" }
                }
            } catch { set(i) { $0.stage = .ready; $0.note = Task.isCancelled ? "" : error.localizedDescription } }
        }
    }

    /// Sort a batch, fix what code can settle, take the next batch, until the list or the limit runs out.
    public func run(_ plan: Plan, engine: Engine) async {
        sweeping = plan.repo ?? "every repo"; trouble = nil; done = []; total = 0
        defer { rest = Date().addingTimeInterval(trouble == nil ? 300 : 1800); sweeping = nil; sweep = nil }
        if let why = await engine.missing() { trouble = why; progress = ""; return }
        if plan.repo == nil, plan.only == nil { progress = "Looking for red tests and rejections"; await gather() }
        var fixed = 0, failures = 0, stop = false
        func line() -> [Issue] { let j = jam(); return waiting(in: plan.repo).filter { plan.only?.contains($0.id) ?? !j($0) } }   // one picked by hand always goes
        remember(plan, fixed: 0); defer { if !quitting { UserDefaults.standard.removeObject(forKey: Self.unfinished) } }
        let width = engine.onGitHub ? max(4, plan.width) : max(1, plan.width)   // her machines are GitHub's, so several can think at once
        // Fixes that were finished but never got out, because GitHub was down or the push failed.
        if plan.openPRs, autoMerge { if plan.only == nil { await sendKept(in: plan.repo, engine: engine) } }
        else if plan.openPRs {
            for i in unsent(in: plan.repo) where plan.only == nil && !Task.isCancelled && fixed < plan.limit {
                progress = "Sending a fix again"
                if await openPR(i, engine: engine) == nil, stage(i) == .pr { fixed += 1; remember(plan, fixed: fixed) }
            }
        }
        await writeQuestions(engine)
        var seen = Set<String>()
        while !stop, fixed < plan.limit, !Task.isCancelled {
            if line().contains(where: { !seen.contains($0.id) }), await allowed(engine, 1) == 0 { await rest(engine); continue }
            let batch = Array(line().filter { !seen.contains($0.id) }.prefix(40))
            if batch.isEmpty { break }
            batch.forEach { seen.insert($0.id) }
            progress = "Sorting \(batch.count) issues"
            do { try await sort(batch, engine: engine) } catch {
                if Task.isCancelled { break }
                if (error as? Trouble)?.stops == true { trouble = error.localizedDescription; break }
                // Sorting only saves money. Without it every issue is tried.
            }
            // The hard ones go back in line until every easy one has had its turn.
            let easy = batch.filter { !hard($0) }
            var queue = easy.isEmpty ? batch : easy
            if !easy.isEmpty { batch.filter(hard).forEach { seen.remove($0.id) } }
            await withTaskGroup(of: (Issue, Bool, Trouble?).self) { group in
                var busy = 0
                while true {
                    let most = queue.isEmpty ? width : await allowed(engine, width)
                    if most == 0, busy == 0, !stop, !Task.isCancelled, fixed < plan.limit { await rest(engine); continue }
                    // What you just answered goes next, also when it was tried earlier in this sweep.
                    for a in line() where record(a).answered == true { queue.removeAll { $0 == a }; queue.insert(a, at: 0); seen.insert(a.id) }
                    while busy < most, !stop, !Task.isCancelled, fixed + busy < plan.limit, !queue.isEmpty {
                        let i = queue.removeFirst(); if plan.only == nil, jammed(i) { seen.remove(i.id); continue }; busy += 1
                        group.addTask { let (ok, bad) = await self.attempt(i, engine: engine, openPR: plan.openPRs, keep: plan.only == nil); return (i, ok, bad) }
                    }
                    // Everything that has come back counts here, so the line moves whenever an issue does.
                    let left = line().filter { !seen.contains($0.id) }.count + queue.count
                    total = done.count + min(left + busy, plan.limit - fixed)
                    let back = batch.map { stage($0) }, yours = back.filter { $0 == .person }.count, broke = back.filter { $0 == .failed }.count
                    progress = ["\(fixed) fixed", yours > 0 ? "\(yours) asked something" : "", broke > 0 ? "\(broke) did not work" : "", "\(busy) in progress", "\(left) waiting"].filter { !$0.isEmpty }.joined(separator: ", ")
                    guard busy > 0, let (i, ok, bad) = await group.next() else { break }
                    busy -= 1
                    if ok { fixed += 1; remember(plan, fixed: fixed) }
                    if let bad, bad.stops, spent(engine) {
                        // The plan ran out in the middle of this one. It goes back in line and waits with the rest.
                        done.removeAll { $0 == i.id }; if stage(i) == .open { queue.insert(i, at: 0) }
                    } else if let bad {
                        failures += 1
                        // Three failures in a row means the setup is broken, not the issues.
                        if bad.stops || failures >= 3 { stop = true; trouble = "Sweep stopped: \(bad.text)" }
                    } else { failures = 0 }
                }
            }
        }
        progress = Task.isCancelled ? "Stopped. \(fixed) fixed." : "Done. \(fixed) fixed, \(line().count) left to try, \(waitingForMachines(in: plan.repo))\(issues(in: plan.repo).filter { stage($0) == .person }.count) with a question."
    }

    func waitingForMachines(in repo: String?) -> String { let n = waiting(in: repo).filter(jam()).count; return n == 0 ? "" : "\(n) waiting for GitHub's machines, " }

    public func sort(_ batch: [Issue], engine: Engine) async throws {
        // A red workflow is always worth a look, and an issue sorted before keeps its answer.
        let new = batch.filter { (!record($0).sorted || (engine.picks && record($0).level == nil)) && $0.failingRun == nil }
        guard !new.isEmpty else { return }
        // Sorting is reading, so the proofreader does it when there is one: seconds instead of minutes.
        let verdicts = Brief.readSort(try await (engine.proof?.engine ?? engine).ask(Brief.sort(new)), count: new.count)
        for (n, v) in verdicts {
            set(new[n]) { $0.sorted = true; $0.level = v.level; if !v.fixable { $0.later = true; $0.level = $0.level ?? 2 } }
        }
    }

    /// Reads the change out of the checkout every few seconds, so the code shows up as it is written.
    func follow(_ i: Issue) -> Task<Void, Never> {
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard let l = live[i.id], l.step == .write || l.step == .check, let d = await Fixer.soFar(i), !Task.isCancelled else { continue }
                if live[i.id]?.diff != d { live[i.id]?.diff = d }
            }
        }
    }

    /// Returns whether it produced a fix, and the trouble if something broke. Parked is neither.
    func attempt(_ i: Issue, engine: Engine, openPR: Bool, keep: Bool = false) async -> (Bool, Trouble?) {
        guard live[i.id] == nil, claimed.insert(i.id).inserted else { return (false, nil) }   // two at once would share one folder
        defer { claimed.remove(i.id) }
        guard let github, let me else { return (false, Trouble("Not signed in to GitHub.", stops: true)) }
        let first = record(i).answered
        set(i) { $0.answered = nil; $0.options = nil; $0.asked = nil }
        // Someone is on it already: a fix that waits for its tests, or several fixes sent together. A second one would only be in the way.
        if record(i).redone == nil, let pr = try? await github.fixing(i) {
            set(i) { $0.stage = .pr; $0.pr = pr; $0.patch = nil; $0.ours = nil; $0.partial = nil; $0.note = "" }; pulls[i.id] = try? await github.status(pr)
            return (false, nil)
        }
        let began = Date(), id = i.id
        logs[i.id] = []
        set(i) { $0.past = ($0.past ?? []).suffix(19) + [Try(at: began)] }
        set(i) { $0.stage = .working; $0.note = ""; $0.patch = nil; $0.unsent = nil; $0.unread(); $0.mended = nil; $0.reran = nil; $0.most = nil; $0.packs = nil; $0.shared = nil }
        live[id] = Live(began: began, steps: Live.Step.allCases.filter { ($0 != .check || engine.proof != nil) && ($0 != .send || openPR) })
        let watch = follow(i)
        defer { watch.cancel(); live[id] = nil; if sweeping != nil { done.insert(id, at: 0) } }
        var engine = engine.at(record(i).level ?? (i.failingRun == nil ? nil : 3), thrifty: thrifty); engine.runner = github
        let fixer = Fixer(github: github, token: token, me: me, engine: engine, facts: facts(i.repo))
        do {
            defer { set(i) { if let n = $0.past?.indices.last { $0.past![n].seconds = Date().timeIntervalSince(began) } } }
            let out = try await billed([i]) { try await fixer.work(i, step: { s in Task { @MainActor in self.live[id]?.step = s } }) { line in Task { @MainActor in self.log(id, line) } } }
            switch out {
            case .person(let why):
                park(i, why, broke: false); let kept = Fixer.takeKept(at: Fixer.folder(i))
                set(i) { $0.seconds = Date().timeIntervalSince(began); if let kept { $0.kept = kept } }
                return (false, nil)
            case .done(let why):
                // Closing is for a person, unless they already let Trippy merge by itself.
                guard autoMerge else { set(i) { $0.stage = .person; $0.done = why; $0.note = "It looks done already. \(why)" }; return (false, nil) }
                await finish(i, why)
                return (stage(i) == .merged, nil)
            case .ready(var patch):
                if patch.by == nil, engine.kind == .claude { patch.by = engine.label }
                set(i) { [patch] in $0.stage = .ready; $0.patch = patch; $0.kept = nil; $0.seconds = Date().timeIntervalSince(began) }
                if openPR, keep, autoMerge, !Self.urgent(i) {
                    set(i) { $0.unsent = true }; live[id] = nil   // finished, so it can go out with the others
                    await sendKept(in: i.repo, engine: engine)
                    return (true, nil)
                }
                live[id]?.step = .send
                if openPR { if let bad = await self.openPR(i, engine: engine) { return (false, bad) } }
                return (true, nil)
            }
        } catch {
            if Task.isCancelled || error is CancellationError { set(i) { $0.stage = .open; $0.answered = first }; return (false, nil) }
            let t = error as? Trouble ?? Trouble(error.localizedDescription)
            if t.stops { set(i) { $0.stage = .open; $0.note = t.text; $0.answered = first } } else { park(i, t.text, broke: true) }
            return (false, t)
        }
    }

    func park(_ i: Issue, _ why: String, broke: Bool) {
        let ask = Ask(why)
        set(i) { let n = ($0.tries ?? 0) + 1; $0.stage = broke ? .failed : .person; $0.note = broke ? why : ask.question; $0.options = broke || ask.options.isEmpty ? nil : ask.options; $0.asked = nil; $0.tries = n; $0.again = Self.nextTry(n, broke: broke) }
    }

    /// Closes an issue that was settled before anyone got to it, saying what shows that.
    public func finish(_ i: Issue, _ why: String) async {
        guard let github else { return }
        do {
            try await github.say(i, "This is already done. \(why)\n\nClosed by [Trippy](https://trippy.jaybulb.com) after two looks at the code. Open it again if that is wrong.")
            try await github.close(i)
            set(i) { $0.stage = .merged; $0.done = why; $0.closed = Date(); $0.note = "Already done. \(why)" }
        } catch { park(i, "It looks done already, but closing it failed: \(error.localizedDescription)", broke: true) }
    }

    @discardableResult
    public func openPR(_ i: Issue, engine: Engine) async -> Trouble? {
        guard let github, let me, var patch = record(i).patch else { return Trouble("There is no fix to send.") }
        guard !busy.contains(i.id), stage(i) == .ready else { return nil }  // already on its way
        busy.insert(i.id); defer { busy.remove(i.id) }
        do {
            log(i.id, "Opening the pull request")
            let url = try await Fixer(github: github, token: token, me: me, engine: engine).open(patch, for: i)
            patch.dir = ""
            set(i) { $0.stage = .pr; $0.pr = url; $0.patch = patch; $0.unsent = nil; $0.note = "" }
            log(i.id, url.absoluteString)
            pulls[i.id] = try? await github.status(url)
            return nil
        } catch {
            let t = error as? Trouble ?? Trouble(error.localizedDescription)
            set(i) { $0.note = t.text; $0.unsent = true }   // stays "ready", so nothing is lost and the next sweep sends it again
            return t
        }
    }

    public func discard(_ i: Issue) {
        guard !busy.contains(i.id) else { return }
        if let d = record(i).patch?.dir, d.hasPrefix(Fixer.workRoot + "/") { try? FileManager.default.removeItem(atPath: d) }
        set(i) { $0.stage = .person; $0.patch = nil; $0.note = "You turned this fix down." }
    }

    /// The GitHub CLI's sign-in, so there is nothing to set up on a Mac that already uses it.
    public static func ghToken() async -> String? {
        guard let r = try? await Shell.run("gh", ["auth", "token"], timeout: 20), r.code == 0 else { return nil }
        return r.out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    #endif

    /// Reads the list again every minute, so issues closed anywhere else drop off it. `then` runs after each look.
    public func keepFresh(every gap: Double = 60, then: (() -> Void)? = nil) async {
        while !Task.isCancelled {
            await loadBuilds(olderThan: 900)
            #if os(macOS)
            await loadApps(olderThan: 900)
            await tally(olderThan: 300)
            #endif
            try? await Task.sleep(nanoseconds: UInt64(gap * 1e9))
            if !Task.isCancelled, session == .out { await askAgain() }  // signed out by a slow start, not by a person
            if !Task.isCancelled, session != .out, !loading { await refresh() }  // offline tries to sign in again
            if !Task.isCancelled { then?() }
        }
    }
    /// Reads the code of a pull request that was written somewhere else, so nobody has to merge one unseen.
    public func readDiff(_ i: Issue) async {
        guard let github, let pr = record(i).pr, record(i).patch == nil, diffs[i.id] == nil else { return }
        if let d = try? await github.diff(pr) { diffs[i.id] = d }
    }
    /// iPhone: hand it to GitHub Actions and watch for the pull request.
    public func dispatch(_ i: Issue, fixer: String) async {
        if isSample, github == nil { await sampleFix(i); return }
        guard let github else { return }
        do { try await github.dispatch(i, fixer: fixer); set(i) { $0.stage = .working; $0.sent = Date(); $0.note = "Sent to GitHub Actions. The pull request shows up here." } }
        catch { trouble = error.localizedDescription }
    }
    /// The label the iPhone puts on an issue to ask Trippy on the Mac to fix it.
    public static let macLabel = "trippy-fix"
    /// iPhone: ask the Mac, which has the Claude or Codex sign-in, so the phone needs none.
    public func askMac(_ i: Issue) async {
        if isSample, github == nil { await sampleFix(i); return }
        guard let github else { return }
        do { try await github.label(i, Self.macLabel, on: true); set(i) { $0.stage = .queued; $0.note = "Waiting for Trippy on your Mac." } }
        catch { trouble = error.localizedDescription }
    }
    /// Start and Stop on the iPhone are for the whole loop on the Mac: issues, tests, the App Store, and merging when that is allowed there.
    /// The phone has no line to the Mac, so it leaves a label on one issue of yours, and the Mac takes it off again.
    public static let startLabel = "trippy-start", stopLabel = "trippy-stop"
    /// Only on your own projects, so nobody you share a project with can start your Mac.
    nonisolated static func mine(_ i: Issue, _ login: String?) -> Bool { i.trusted && login.map { i.repo.lowercased().hasPrefix($0.lowercased() + "/") } == true }
    /// iPhone: true when the label is on GitHub.
    public func askLoop(_ on: Bool) async -> Bool {
        if isSample, github == nil { if on, let i = waiting(in: nil).first { Task { await sampleFix(i) } }; return true }
        guard let github, let i = issues.first(where: { Self.mine($0, me?.login) }) else { trouble = "Trippy needs one open issue in a project of yours to reach your Mac."; return false }
        do { try await github.label(i, on ? Self.startLabel : Self.stopLabel, on: true) } catch { trouble = error.localizedDescription; return false }
        for l in issues where l.id == i.id && l.labels.contains(on ? Self.stopLabel : Self.startLabel) { try? await github.label(l, on ? Self.stopLabel : Self.startLabel, on: false) }
        return true
    }
    #if os(macOS)
    /// Mac: what the phone's Start or Stop asked for, nil when it asked nothing. Stop wins.
    public func takeSwitch() async -> Bool? {
        guard let github else { return nil }
        var on: Bool?
        for i in issues where Self.mine(i, me?.login) {
            for l in [Self.startLabel, Self.stopLabel] where i.labels.contains(l) {
                do { try await github.label(i, l, on: false) } catch { continue }   // still there next time, so do nothing yet
                on = l == Self.stopLabel ? false : on ?? true
            }
        }
        return on
    }
    /// Mac: what the phone asked for. The label comes off first, so one ask is one try.
    public func takeAsked(width: Int, openPRs: Bool, engine: Engine) async {
        guard let github, sweep == nil, sweeping == nil else { return }
        var ids = Set<String>()
        for i in issues where i.trusted && i.labels.contains(Self.macLabel) {
            do { try await github.label(i, Self.macLabel, on: false) } catch { continue }
            if [.pr, .merged, .working].contains(stage(i)) { continue }
            if stage(i) != .open { putBack(i) }
            ids.insert(i.id)
        }
        if !ids.isEmpty { start(.init(repo: nil, only: ids, width: width, openPRs: openPRs), engine: engine) }
    }
    #endif
    public func newIssue(_ repo: String, title: String, body: String) async -> Issue? {
        guard let github else { return nil }
        do { let i = try await github.newIssue(repo, title: title, body: body); issues.insert(i, at: 0); return i }
        catch { trouble = error.localizedDescription; return nil }
    }
    public func putBack(_ i: Issue) { set(i) { $0.stage = .open; $0.sorted = true; $0.again = nil; $0.note = "" } }
}
