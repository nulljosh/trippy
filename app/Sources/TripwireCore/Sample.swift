import Foundation

/// Made-up issues for screenshots and for looking round before signing in.
@MainActor public extension Board {
    static func sample(sweeping: Bool = false) -> Board {
        let b = Board(store: nil); b.me = .init(login: "you", id: 1); b.session = .signedIn
        func add(_ r: String, _ n: Int, _ t: String, _ s: Stage, _ note: String = "", body: String = "", trusted: Bool = true) {
            let i = Issue(repo: "you/\(r)", number: n, title: t, body: body, labels: n == 12 ? ["bug"] : [], author: trusted ? "you" : "passerby", association: trusted ? "OWNER" : "NONE", updated: Date().addingTimeInterval(-Double(n * n) * 5000))
            b.issues.append(i); b.set(i) { $0.stage = s; $0.note = note }
        }
        add("harbour", 12, "Tide times are an hour out after the clocks change", .ready)
        add("harbour", 9, "Settings sheet cuts off its last row on a small phone", .pr)
        add("ferry", 31, "Search misses names with accents", .working)
        add("ferry", 28, "CI: Tests #204", .merged)
        add("harbour", 15, "Add Command R to refresh", .open, body: "Every other app on the Mac does this. Ours does nothing.")
        add("ferry", 33, "Crash when the list is empty", .open, trusted: false)
        add("lantern", 4, "Export button does nothing in Safari", .open)
        add("lantern", 2, "New App Store screenshots", .person, "Can the new pictures come from a simulator?")
        add("harbour", 3, "Pick a better name", .person, "Which name should the app have?")
        for i in b.issues where b.stage(i) == .person { b.set(i) { $0.options = i.number == 3 ? ["Keep Harbour", "Tideline", "You decide"] : ["Yes, use the simulator", "I took them, try again"] } }
        b.set(b.issues[0]) {
            $0.seconds = 140
            $0.patch = Patch(dir: "", files: ["Sources/Tides.swift"], diff: """
            diff --git a/Sources/Tides.swift b/Sources/Tides.swift
            @@ -18,7 +18,8 @@ struct Tides {
                 func next(after date: Date) -> Tide? {
            -        let offset = TimeZone.current.secondsFromGMT()
            +        // the station's offset on that day, not today's
            +        let offset = station.zone.secondsFromGMT(for: date)
                     return table.first { $0.time + offset > date }
                 }
            """, summary: "Tide times used today's clock offset for every date, so days after a clock change were an hour out. The offset now comes from the station's own time zone on that day. To check, open any day after the change.")
        }
        b.set(b.issues[2]) { $0.sent = Date().addingTimeInterval(-194) }
        b.set(b.issues[1]) { $0.pr = URL(string: "https://github.com/you/harbour/pull/16") }
        b.records["you/harbour#9"]?.ours = true
        b.pulls["you/harbour#9"] = PullStatus(state: "OPEN", checks: .passed, mergeable: "MERGEABLE")
        b.usage = Usage(five: .init(used: 0.42, resets: Date().addingTimeInterval(7800)), week: .init(used: 0.3, resets: Date().addingTimeInterval(500_000)))
        b.diffs["you/harbour#9"] = """
        diff --git a/Sources/Settings.swift b/Sources/Settings.swift
        @@ -31,7 +31,9 @@ struct Settings {
             var body: some View {
        -        VStack { rows }
        -            .frame(height: 420)
        +        ScrollView { VStack { rows } }
        +            .frame(maxHeight: .infinity)
             }
        """
        b.logs["you/ferry#31"] = ["Getting the code", "Read Sources/Search.swift", "Edited Sources/Search.swift"]
        if sweeping {
            b.sweeping = "every repo"; b.progress = "2 fixed, 1 asked something, 4 in progress, 5 waiting"
            b.logs["you/ferry#31"] = ["Getting the code", "Picked 3 files: Sources/Search.swift, Sources/Index.swift, Tests/SearchTests.swift", "Read Sources/Index.swift", "Edited Sources/Search.swift", "Opus 5.6 is checking it"]
            b.total = 12; b.done = ["you/ferry#28", "you/harbour#9", "you/lantern#2"]
            for (id, step, ago, at) in [("you/ferry#31", "Opus 5.6 is checking it", 194.0, Live.Step.check), ("you/harbour#15", "Read Sources/Menu.swift", 62, .write), ("you/lantern#4", "Edited web/export.js", 735, .write), ("you/harbour#3", "Getting the code", 3, .code)] {
                guard let i = b.issues.first(where: { $0.id == id }) else { continue }
                b.set(i) { $0.stage = .working; $0.note = "" }; if id != "you/ferry#31" { b.logs[id] = [step] }
                var l = Live(began: Date().addingTimeInterval(-ago)); l.step = at; l.stepBegan = Date().addingTimeInterval(-min(ago, 40)); b.live[id] = l
            }
            b.live["you/ferry#31"]?.diff = """
            diff --git a/Sources/Search.swift b/Sources/Search.swift
            @@ -41,7 +41,10 @@ struct Search {
                 func matches(_ name: String, _ query: String) -> Bool {
            -        name.lowercased().contains(query.lowercased())
            +        // "Jose" finds "José": accents and capitals do not count
            +        let how: String.CompareOptions = [.diacriticInsensitive, .caseInsensitive]
            +        return name.range(of: query, options: how) != nil
                 }
            """
        }
        func test(_ r: String, _ name: String, _ n: Int, _ s: Build.State, _ hours: Double) {
            b.builds.append(Build(repo: "you/\(r)", name: name, workflow: b.builds.count, run: n, number: n, state: s, at: Date().addingTimeInterval(-hours * 3600), url: URL(string: "https://github.com/you/\(r)/actions")!))
        }
        test("lantern", "Tests", 88, .failed, 2); test("harbour", "Release", 14, .failed, 26); test("ferry", "Tests", 206, .running, 0.1)
        test("harbour", "Tests", 131, .passed, 3); test("ferry", "Site", 40, .passed, 30); test("lantern", "Links", 12, .passed, 70)
        b.builds[2].queued = true
        b.streak = Streak.after(nil, b.builds)
        b.everyRepo = ["lantern", "harbour", "ferry", "pebble", "almanac"].map { "you/\($0)" }
        test("pebble", "Tests", 61, .passed, 9)
        b.redPulls = [RedPull(repo: "you/harbour", number: 9, title: "Fix: Remember the window size", url: URL(string: "https://github.com/you/harbour/pull/9")!, sha: "", branch: "", conflicts: false, own: true)]
        b.buildsAt = Date()
        #if os(macOS)
        b.mac.pace.take(Load(mine: 0.06, others: 0.2))
        if sweeping { b.greening = true; b.greenNote = Board.goingOn; b.pullQueue = b.redPulls }
        #endif
        func app(_ id: String, _ name: String, _ v: [(String, String, String, Double)]) {
            b.apps.append(StoreApp(id: id, name: name, bundle: "com.you.\(name.lowercased())", versions: v.enumerated().map { n, x in StoreVersion(id: "\(id)-\(n)", platform: x.0, number: x.1, state: x.2, at: Date().addingTimeInterval(-x.3 * 86_400)) }))
            b.homes[id] = "you/\(name.lowercased())"
        }
        app("1", "Harbour", [("IOS", "2.4", "REJECTED", 1), ("MAC_OS", "2.4", "READY_FOR_DISTRIBUTION", 3)])
        app("2", "Ferry", [("IOS", "1.9", "WAITING_FOR_REVIEW", 2)]); app("3", "Lantern", [("IOS", "3.0", "READY_FOR_DISTRIBUTION", 20), ("MAC_OS", "3.1", "PREPARE_FOR_SUBMISSION", 1)])
        b.rejections["1"] = Rejection(thread: "", version: "2.4", platform: "IOS", rules: ["5.1.1 Legal: Privacy - Data Collection and Storage"], said: "Guideline 5.1.1(ii) - Legal - Privacy\n\nThe purpose string for location does not say how the app uses it.\n\nUpdate it to explain how the app will use the data and give an example.", at: Date(), answered: false)
        b.loadedAt = Date()
        // Eight days of it getting less, faster at the end, with a slow night and a few new ones coming in.
        let now = Date(), hour = Calendar.current.dateInterval(of: .hour, for: now)!.start, busy: (Double) -> Double = { h in pow(max(0, h) / 192, 0.8) }
        for h in stride(from: 192, through: 0, by: -1) {
            let t = h == 0 ? now : hour.addingTimeInterval(-Double(h - 1) * 3600), left = busy(Double(h)), wave = h == 0 ? 0 : (h * 7) % 5
            b.tallies.append(Tally(at: t, issues: 8 + Int(left * 120) + wave / 2, pulls: 1 + Int(left * 31) + wave, closed: 400 - Int(left * 260), merged: 240 - Int(left * 170), tests: 2 + Int(left * 9), apps: 3 + Int(left * 5)))
        }
        return b
    }
}

/// Fix and Merge do something in the sample tour too, so looking round shows what they are for. Nothing leaves the device.
@MainActor extension Board {
    func sampleMerge(_ i: Issue) { set(i) { $0.stage = .merged }; pulls[i.id] = PullStatus(state: "MERGED", checks: .passed) }
    func sampleFix(_ i: Issue, after: Double = 4) async {
        set(i) { $0.stage = .working; $0.sent = Date(); $0.note = "This is a sample. With your own account, GitHub Actions writes the fix." }
        try? await Task.sleep(nanoseconds: UInt64(after * 1e9))
        guard stage(i) == .working else { return }
        diffs[i.id] = """
        diff --git a/Sources/Menu.swift b/Sources/Menu.swift
        @@ -12,6 +12,7 @@ struct Menu {
             Button("New") { add() }.keyboardShortcut("n")
        +    Button("Refresh") { load() }.keyboardShortcut("r")
         }
        """
        pulls[i.id] = PullStatus(state: "OPEN", checks: .passed, mergeable: "MERGEABLE")
        set(i) { $0.stage = .pr; $0.ours = true; $0.pr = URL(string: "https://github.com/\(i.repo)/pull/\(i.number + 20)"); $0.note = "This is a sample pull request." }
    }
}

@MainActor public extension Board {
    /// The same, as full as a busy account gets: thirty projects and a few hundred issues.
    static func crowd() -> Board {
        let b = sample(sweeping: true)
        let names = "anchor basil cedar dune ember fjord garnet hazel inlet juniper kelp larch maple nettle orchard pebble quartz reed sable tundra umber violet willow yarrow zephyr cove brook".split(separator: " ").map(String.init)
        let titles = ["Dark mode flashes white when a page opens", "(Note \"Ideas\") Landing page: one short film at the top, and fewer words under it", "Export keeps the old name after a rename", "[tripwire] CI failing: Tests #41", "Remember the window size", "Search does not find words with accents in them, only plain ones"]
        for (n, r) in names.enumerated() {
            for k in 0..<(12 - n / 3) {
                let i = Issue(repo: "you/\(r)", number: k + 1, title: titles[(n + k) % titles.count], body: "", author: "you", updated: Date().addingTimeInterval(-Double(k) * 90_000))
                b.issues.append(i); let s: [Stage] = [.open, .pr, .open, .person, .merged, .pr]; b.set(i) { $0.stage = s[(n + k) % 6]; if $0.stage == .person { $0.note = "Needs a real phone" } }
                if b.stage(i) == .pr { b.records[i.id]?.ours = true; b.pulls[i.id] = PullStatus(state: "OPEN", checks: [.running, .passed, .failed][k % 3], mergeable: "MERGEABLE") }
            }
        }
        return b
    }
}

/// App Store Connect for the made-up apps.
struct SampleLine: AppleLine {
    let name = "sample"
    func send(_ method: String, _ path: String, _ query: [(String, String)], _ body: Data?) async throws -> Data {
        Data((path.hasSuffix("appInfos") ? #"{"data":[],"included":[{"type":"appInfoLocalizations","id":"n","attributes":{"locale":"en-US","name":"Harbour","subtitle":"Tide times for sailors"}},{"type":"appInfoLocalizations","id":"f","attributes":{"locale":"fr-FR","name":"Harbour","subtitle":"Horaires des marées"}}]}"#
            : #"{"data":[{"type":"appStoreVersionLocalizations","id":"1","attributes":{"locale":"en-US","keywords":"tide, times, boat, sailing,boat,harbour"}},{"type":"appStoreVersionLocalizations","id":"2","attributes":{"locale":"fr-FR","keywords":"marée,bateau,voile,port,mer,navigation,météo,vent,côte,plage,pêche,surf,phare,ancre,nœuds,lune,houle"}}]}"#).utf8)
    }
    func rejection(_ app: String) async throws -> Rejection? { nil }
}

public extension DeviceLogin.Code {
    static let sample = DeviceLogin.Code(deviceCode: "", userCode: "WDJB-MJHT", verificationUri: URL(string: "https://github.com/login/device")!, expiresIn: 900, interval: 5)
}
