import SwiftUI

/// The App Store side of the board: what is live, what Apple turned down, and the issues that come out of it.
public extension Board {
    /// The person's own sign-in when there is one, the asc tool when there is not.
    var apple: AppleLine? {
        if isSample { return SampleLine() }
        if AppleSession.shared.person != nil { return AppleSignedIn(AppleSession.shared) }
        #if os(macOS)
        return AscLine()
        #else
        return nil
        #endif
    }
    var turned: [StoreApp] { apps.filter { $0.stage == .rejected } }
    /// Turned down, and the next word is yours. Once you have answered it is Apple's turn, until Apple writes again.
    var owed: [StoreApp] { turned.filter { rejections[$0.id]?.answered != true } }

    func loadApps(olderThan age: TimeInterval = 0) async {
        guard file != nil, !readingApps, Date().timeIntervalSince(appsAt ?? .distantPast) >= age else { return }
        readingApps = true; defer { readingApps = false; appsAt = Date() }
        if AppleSession.shared.known, !AppleSession.shared.checked {
            await AppleSession.shared.open()
            for _ in 0..<20 where !AppleSession.shared.checked { try? await Task.sleep(nanoseconds: 500_000_000) }
        }
        guard let apple else { return }
        do {
            let known = Dictionary(apps.map { ($0.id, $0.pulled) }) { a, _ in a }
            let fresh = await current(try await apple.apps()).map { a in var a = a; a.pulled = known[a.id] ?? nil; return a }
            apps = fresh; storeTrouble = nil
            await loadIcons(fresh, apple); saveApps()
            for a in fresh where homes[a.id] == nil { await findHome(a) }
            news(fresh)
            for a in turned { if let r = try? await apple.rejection(a.id) { rejections[a.id] = r } }
            rejections = rejections.filter { r in turned.contains { $0.id == r.key } }
            for n in apps.indices where apps[n].stage == .live {
                let a = apps[n]
                if let d = try? await apple.send("GET", "/v2/appAvailabilities/\(a.id)/territoryAvailabilities", [("limit", "200"), ("fields[territoryAvailabilities]", "available")], nil), let off = Self.pulled(d), apps.indices.contains(n), apps[n].id == a.id { apps[n].pulled = off }
            }
            appsAt = Date(); saveApps()
        } catch { storeTrouble = error.localizedDescription }
    }
    func saveApps() {
        if let appsFile { try? JSONEncoder().encode(SavedApps(at: appsAt ?? .distantPast, apps: apps, icons: icons, rejections: rejections)).write(to: appsFile, options: .atomic) }
    }
    /// Apple's own page can still list the apps you removed. The asc tool, when it is here for the same account, only knows the ones you have.
    func current(_ all: [StoreApp]) async -> [StoreApp] {
        #if os(macOS)
        guard AppleSession.shared.person != nil, let asc = AscLine(), let mine = try? await asc.apps() else { return all }
        return Self.current(all, mine: mine)
        #else
        return all
        #endif
    }
    nonisolated static func current(_ all: [StoreApp], mine: [StoreApp]) -> [StoreApp] {
        let ids = Set(mine.map(\.id)), kept = all.filter { ids.contains($0.id) }
        return !ids.isEmpty && kept.count == ids.count ? kept : all   // another account's key says nothing about these
    }

    /// The store's picture for what is on sale, and the newest build's for the rest.
    func loadIcons(_ all: [StoreApp], _ apple: AppleLine) async {
        if let u = URL(string: "https://itunes.apple.com/lookup?limit=200&id=" + all.map(\.id).joined(separator: ",")), let (d, _) = try? await URLSession.shared.data(from: u) { icons.merge(Self.icons(d)) { $1 } }
        for a in all where icons[a.id] == nil {
            if let d = try? await apple.send("GET", "/v1/builds", [("filter[app]", a.id), ("sort", "-uploadedDate"), ("limit", "1"), ("fields[builds]", "iconAssetToken")], nil) { icons[a.id] = Self.icon(build: d) }
        }
        await withTaskGroup(of: Void.self) { g in for u in all.compactMap({ icons[$0.id] }) { g.addTask { _ = await Pictures.shared.get(u) } } }
    }
    nonisolated static func icon(build d: Data) -> URL? {
        struct R: Decodable { struct B: Decodable { struct A: Decodable { struct T: Decodable { let templateUrl: String? }; let iconAssetToken: T? }; let attributes: A? }; let data: [B] }
        guard let t = (try? JSONDecoder().decode(R.self, from: d))?.data.first?.attributes?.iconAssetToken?.templateUrl else { return nil }
        return URL(string: t.replacingOccurrences(of: "{w}", with: "512").replacingOccurrences(of: "{h}", with: "512").replacingOccurrences(of: "{f}", with: "png"))
    }
    nonisolated static func icons(_ d: Data) -> [String: URL] {
        struct R: Decodable { struct A: Decodable { let trackId: Int; let artworkUrl100: URL? }; let results: [A] }
        return Dictionary(((try? JSONDecoder().decode(R.self, from: d))?.results ?? []).compactMap { a in a.artworkUrl100.map { (String(a.trackId), URL(string: $0.absoluteString.replacingOccurrences(of: "100x100", with: "512x512")) ?? $0) } }) { a, _ in a }
    }

    /// True when no country sells it. Nil when the answer says nothing.
    nonisolated static func pulled(_ d: Data) -> Bool? {
        struct R: Decodable { struct T: Decodable { struct A: Decodable { let available: Bool? }; let attributes: A }; let data: [T] }
        guard let all = (try? JSONDecoder().decode(R.self, from: d))?.data.compactMap(\.attributes.available), !all.isEmpty else { return nil }
        return !all.contains(true)
    }

    /// The list in piles, the most pressing first, and what you took off sale last.
    var shelves: [(name: String, apps: [StoreApp])] {
        func off(_ a: StoreApp) -> Bool { a.stage == .live && a.pulled == true }
        // One you have answered has its own pile, so "Rejected" counts what the badge counts: the ones waiting on you.
        func answered(_ a: StoreApp) -> Bool { a.stage == .rejected && rejections[a.id]?.answered == true }
        var piles = StoreVersion.Stage.allCases.map { s in (s.words, apps.filter { $0.stage == s && !off($0) && !answered($0) }) }
        piles.insert(("Answered, waiting for Apple", apps.filter(answered)), at: 1)
        return (piles + [("Off sale", apps.filter(off))]).filter { !$0.1.isEmpty }
    }
    /// What you call the app. The store often makes a name longer because the short one is taken: "Pan Graphing" is made in pan, so it is Pan.
    func short(_ a: StoreApp) -> String { Self.short(a.name, home: home(a)) }
    nonisolated static func short(_ name: String, home: String?) -> String {
        let first = name.split(separator: " ").first.map(String.init) ?? name
        return home?.split(separator: "/").last.map { $0.lowercased() == first.lowercased() } == true ? first : name
    }

    // MARK: which project an app is made in

    func home(_ a: StoreApp) -> String? { homes[a.id].flatMap { $0.isEmpty ? nil : $0 } }
    func apps(in repo: String) -> [StoreApp] { apps.filter { homes[$0.id] == repo } }
    /// "Bugles" is made in bugle, "Co-Stanza" in costanza, "Pan Graphing" in pan.
    nonisolated static func named(_ app: String, in repos: Set<String>) -> String? {
        func plain(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let first = plain(app.split(separator: " ").first.map(String.init) ?? ""), tries = [plain(app), first, first.hasSuffix("s") ? String(first.dropLast()) : first]
        let names = Dictionary(repos.sorted().map { (plain($0.split(separator: "/").last.map(String.init) ?? ""), $0) }) { a, _ in a }
        return tries.lazy.filter { !$0.isEmpty }.compactMap { names[$0] }.first
    }
    /// By name when that is plain, otherwise by the bundle id in the code. GitHub only answers ten code searches a minute, so the answer is kept.
    func findHome(_ a: StoreApp) async {
        if let r = Self.named(a.name, in: Set(issues.map(\.repo) + builds.map(\.repo))) { homes[a.id] = r }
        else if let github, let me, !a.bundle.isEmpty {
            do { homes[a.id] = try await github.repo(holding: a.bundle, of: me.login) ?? "" } catch { return }   // asked again next time
            try? await Task.sleep(nanoseconds: 6_500_000_000)
        }
        UserDefaults.standard.set(homes, forKey: "appHomes")
    }

    /// For whoever fixes an issue in this project: what the store says, which the code cannot show.
    func facts(_ repo: String) -> String? { let s = apps(in: repo).map(\.facts).joined(separator: "\n"); return s.isEmpty ? nil : s }

    /// A version went live or was turned down, so the parked issues that were waiting for the store get another look.
    func news(_ fresh: [StoreApp]) {
        let old = UserDefaults.standard.dictionary(forKey: "appStates") as? [String: String] ?? [:], now = Dictionary(uniqueKeysWithValues: fresh.map { ($0.id, $0.facts) })
        UserDefaults.standard.set(now, forKey: "appStates")
        let moved = Set(now.filter { old[$0.key] != $0.value }.keys.compactMap { homes[$0] })
        for i in issues where stage(i) == .person && moved.contains(i.repo) && Self.aboutStore(i.title + " " + i.body.prefix(2000) + " " + record(i).note) { putBack(i) }
    }
    nonisolated static func aboutStore(_ s: String) -> Bool { s.range(of: #"app ?store|testflight|\bapple\b|app review|in review|store (listing|page|screenshots)|\basc\b"#, options: [.regularExpression, .caseInsensitive]) != nil }

    // MARK: rejections

    nonisolated static func title(_ a: StoreApp, _ v: StoreVersion) -> String { "[tripwire] App Store: \(a.name) \(v.number) for \(v.device) was rejected" }
    func issue(for a: StoreApp) -> Issue? {
        guard let v = a.latest.first(where: { $0.stage == .rejected }) else { return nil }
        let t = Self.title(a, v); return issues.first { $0.title == t }
    }
    /// Files what Apple asked for as an issue in the app's project. From there it is fixed, checked and merged like any other.
    func report(_ a: StoreApp) async -> Issue? {
        if let i = issue(for: a) { return i }
        guard let home = home(a), let v = a.latest.first(where: { $0.stage == .rejected }), !busy.contains(a.id) else { return nil }
        busy.insert(a.id); defer { busy.remove(a.id) }
        if rejections[a.id] == nil, let apple { rejections[a.id] = try? await apple.rejection(a.id) }
        guard let r = rejections[a.id] else { trouble = "\(a.name): Apple's message could not be read. Sign in with your Apple account and try again."; return nil }
        let i = await newIssue(home, title: Self.title(a, v), body: """
            Apple turned this version down. What it asks for:

            \(r.asks)

            Change what this project's code, texts and listing files can settle. A new build and the answer to Apple come after that, from Trippy's App Store page.
            """)
        if i != nil { UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey: "filedRejections") ?? []).suffix(200) + [Self.mark(v, r)], forKey: "filedRejections") }
        return i
    }
    nonisolated static func mark(_ v: StoreVersion, _ r: Rejection) -> String { "\(v.id) \(Int(r.at.timeIntervalSince1970))" }
    /// A fixed rejection stays red at Apple until the next build is in. It gets one issue, and another only when Apple says no again.
    func waitsForBuild(_ a: StoreApp) -> Bool {
        guard issue(for: a) == nil, let v = a.latest.first(where: { $0.stage == .rejected }), let r = rejections[a.id] else { return false }
        return UserDefaults.standard.stringArray(forKey: "filedRejections")?.contains(Self.mark(v, r)) == true
    }

    // MARK: something to buy

    nonisolated static func sellTitle(_ name: String) -> String { "Add a subscription to \(name)" }
    /// Files the work of giving an app something to buy. One open issue for each app, however often it is asked.
    public func sell(_ p: Pitch) async -> Issue? {
        guard let home = p.repo else { return nil }
        let t = Self.sellTitle(p.name)
        if let i = issues.first(where: { $0.repo == home && $0.title == t }) { return i }
        return await newIssue(home, title: t, body: """
            \(p.name) has nothing to pay for. Add the code for an optional subscription, keeping what is free today free.

            The price, and the name of what is sold, are the owner's to decide. Do not choose them: ask.

            Filed from Trippy's Money page.
            """)
    }

    // MARK: launch words gone stale

    nonisolated static func rewriteTitle(_ name: String) -> String { "Rewrite \(name)'s launch words" }
    /// Files the work of bringing an app's launch words up to date. One open issue for each app, like `sell`.
    public func rewrite(_ p: Pitch) async -> Issue? {
        guard let home = p.repo else { return nil }
        let t = Self.rewriteTitle(p.name)
        if let i = issues.first(where: { $0.repo == home && $0.title == t }) { return i }
        return await newIssue(home, title: t, body: """
            The launch words in this project's `launch` folder still promise one payment or no subscription, and \(p.name) has a subscription set up in App Store Connect: \(p.plans.map { "\($0.name) (\($0.state.lowercased().replacingOccurrences(of: "_", with: " ")))" }.joined(separator: ", ")).

            Rewrite those words, for Product Hunt and for Reddit, to match how the app is sold now. Do not say a subscription is on sale unless it is approved. Keep every `Post:` line.

            Do not rename the app or choose a price. Leave out any price the project does not state. Write nothing for Hacker News, whose rules ban words written by AI.

            Filed from Trippy's Launch page.
            """)
    }

    /// Everything red joins the line before a sweep of every project: failing tests, and versions Apple turned down.
    func gather() async {
        guard !UserDefaults.standard.bool(forKey: "gatherOff") else { return }
#if os(macOS)
        for b in red where !Task.isCancelled { _ = await take(b) }
#else
        for b in red where !Task.isCancelled { _ = await report(b) }
#endif
        for a in turned where !Task.isCancelled && rejections[a.id]?.answered != true && !waitsForBuild(a) { _ = await report(a) }
    }
}

extension GitHub {
    /// The person's project whose code names this bundle id.
    func repo(holding bundle: String, of login: String) async throws -> String? {
        struct R: Decodable { struct I: Decodable { struct P: Decodable { let fullName: String }; let repository: P }; let items: [I] }
        let q = "\"\(bundle)\" user:\(login)".addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return try await get("/search/code?per_page=5&q=\(q)", as: R.self).items.map(\.repository.fullName).first { !$0.hasSuffix(".github.io") }   // a portfolio names every app
    }
}

#if os(macOS)   // the models run on a Mac
public extension Engine {
    /// Better search words for one language. The answer is checked again here, whatever the model says.
    func improve(_ w: SearchWords) async throws -> String {
        guard let s = SearchWords.answer(try await ask(SearchWords.ask(w), careful: true)) else { throw Trouble("No useful words came back. Try again.") }
        return s
    }
}
#endif
public extension Board { var isSample: Bool { file == nil } }
