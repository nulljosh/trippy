import SwiftUI

/// What is known about getting the apps seen and paid for. The last answers are shown at once and read again behind them.
@MainActor public final class LaunchBook: ObservableObject {
    public static let shared = LaunchBook()
    @Published public private(set) var pitches: [Pitch] = []
    @Published public private(set) var steps: [Step] = []
    @Published public private(set) var cache = LaunchCache()
    @Published var reading = false
    @Published var allowing = false      // Product Hunt is open in the browser
    @Published var trouble: String?
    @Published var hacker = UserDefaults.standard.string(forKey: "hackerName") ?? ""
    /// The apps that stay free, by Apple's number. Nobody is told to sell something in them.
    @Published public private(set) var free = Set(UserDefaults.standard.stringArray(forKey: "freeOnPurpose") ?? [])
    private let keys = KeychainStore("producthunt")
    private var at = Date.distantPast, shown = false

    /// The page's own task ends when you look at another page. The reading goes on in one of its own, or it would stop halfway and count as read.
    public func load(_ board: Board, force: Bool = false) async { await Task { await read(board, force: force) }.value }

    private func read(_ board: Board, force: Bool) async {
        if board.isSample { return await fill(board) }
        if !shown { shown = true; if let c = LaunchCache.read() { cache = c } }
        build(board)
        guard !reading, force || Date().timeIntervalSince(at) > 600 else { return }
        reading = true; trouble = nil
        defer { reading = false; at = trouble == nil ? Date() : .distantPast }   // what went wrong is tried again the next time the page opens
        if board.apps.isEmpty { await board.loadApps(olderThan: 3600) }
        build(board)
        if let g = board.github {
            let repos = Set(board.apps.compactMap { board.home($0) } + board.everyRepo).sorted()
            do { cache.kits = try await g.kits(repos) } catch { trouble = error.localizedDescription }
            build(board); keep()
        }
        await readHunt()
        if !hacker.isEmpty, let k = await Hacker.karma(of: hacker) { cache.karma = k }
        await MoneyBook.shared.load(sample: false)   // the downloads; it has its own last numbers until then
        build(board); keep()
        // What Apple sells inside each app changes rarely and takes a question for each app, so once a day unless asked or an app is new.
        let ids = board.apps.filter { $0.pulled != true }.map(\.id)
        if let apple = board.apple, !ids.isEmpty, force || ids.contains(where: { cache.plans[$0] == nil }) || Date().timeIntervalSince(cache.plansAt ?? .distantPast) > 86_400 {
            let got = await apple.plans(for: ids, known: cache.plans)
            if !got.isEmpty { cache.plans = got; cache.plansAt = Date() }
        }
        cache.at = Date(); build(board); keep()
    }

    func build(_ board: Board) {
        var homes: [String: String] = [:]
        for a in board.apps { if let h = board.home(a) { homes[a.id] = h } }
        let all = Launch.pitches(apps: board.apps, homes: homes, sales: MoneyBook.shared.sales, plans: cache.plans, kits: cache.kits, hunts: cache.hunts, free: free)
        var seen = all
        // Apple has not been asked about these yet, which is not the same as nothing to buy.
        if !board.isSample { for i in seen.indices where seen[i].selling != .free && seen[i].app.map({ cache.plans[$0.id] == nil }) == true { seen[i].selling = .unread } }
        let next = Launch.steps(seen, hunted: cache.hunted)
        if seen != pitches { pitches = seen }
        if next != steps { steps = next }
    }

    func keepFree(_ app: String, _ on: Bool, _ board: Board) {
        if on { free.insert(app) } else { free.remove(app) }
        if !board.isSample { UserDefaults.standard.set(free.sorted(), forKey: "freeOnPurpose") }
        build(board)
    }
    private func keep() { cache.write() }

    private func readHunt() async {
        guard let t = keys.read(), !t.isEmpty else { cache.hunts = []; cache.maker = ""; cache.hunted = false; return }
        do { let r = try await ProductHunt(t).posts(); cache.hunts = r.posts; cache.maker = r.maker; cache.hunted = true } catch { trouble = error.localizedDescription }
    }

    func connectHunt(_ token: String, _ board: Board) async {
        if board.isSample { return }
        keys.write(token.trimmingCharacters(in: .whitespacesAndNewlines)); trouble = nil
        await readHunt()
        if token.isEmpty { cache.hunted = false } else if !cache.hunted { keys.write("") }   // a token that did not work is not kept
        pitches = []; build(board); keep()
    }

    #if os(macOS)
    /// Asked for when Trippy was opened, so the page may not have been looked at yet.
    public func connect(_ board: Board) async {
        await readHunt()
        if !cache.hunted { await openHunt(board) }
        say("Product Hunt", cache.hunted, trouble)
    }
    func openHunt(_ board: Board) async {
        guard !allowing, !board.isSample else { return }
        allowing = true; trouble = nil; defer { allowing = false }
        do { await connectHunt(try await HuntSignIn.go(), board) } catch { trouble = error.localizedDescription }
    }
    #endif

    func setHacker(_ name: String, _ board: Board) async {
        hacker = name.trimmingCharacters(in: .whitespaces)
        UserDefaults.standard.set(hacker, forKey: "hackerName")
        cache.karma = hacker.isEmpty ? nil : await Hacker.karma(of: hacker)
        if !hacker.isEmpty, cache.karma == nil { trouble = "Hacker News knows nobody called \(hacker)." } else { trouble = nil }
        keep()
    }

    /// Made-up apps, for the pictures and for anyone who has not signed in.
    private func fill(_ board: Board) async {
        guard pitches.isEmpty else { return }
        await MoneyBook.shared.load(sample: true)
        var c = LaunchCache()
        free = ["3"]
        c.plans = ["1": [Plan(name: "Pro Monthly", product: "harbour.pro.monthly", state: "APPROVED", period: "ONE_MONTH"), Plan(name: "Pro Yearly", product: "harbour.pro.yearly", state: "APPROVED", period: "ONE_YEAR")],
                   "2": [Plan(name: "Pro Monthly", product: "ferry.pro.monthly", state: "READY_TO_SUBMIT", period: "ONE_MONTH")], "3": []]
        c.kits = ["you/harbour": Kit(hunt: "Name: Harbour\nTagline: Tide times for sailors, on your wrist\nDescription: Harbour shows the next high and low water for any port, the current, and the hours it is safe to leave. It works with no signal.\nTopics: Sailing, Weather, iOS\n## First comment\nI sail a small boat out of a harbour that dries. I built Harbour because I kept working out the tide on paper.\n\nPost: https://www.producthunt.com/posts/harbour",
                                         reddit: "# r/sailing\nTitle: I made a tide app for harbours that dry out\nBody: I sail a small boat out of a harbour that dries, and I kept doing the sums on paper. So I made an app that shows when it is safe to leave.\n\nPost: https://www.reddit.com/r/sailing/comments/1abcd/tides/ (2026-11-02)", places: [], more: []),
                  "you/ferry": Kit(hunt: "Name: Ferry\nTagline: Every crossing, one timetable\nDescription: Ferry puts the timetables of every operator on one page. One payment, no subscription.\n## First comment\nI missed a boat because two timetables disagreed.", reddit: nil, places: [], more: []),
                  "you/lantern": Kit(hunt: "Post: https://www.producthunt.com/posts/lamplight", reddit: nil, places: [], more: [])]
        c.hunts = [Hunt(id: "1", name: "Harbour", slug: "harbour", tagline: "Tide times for sailors", url: URL(string: "https://www.producthunt.com/posts/harbour"), votes: 212, comments: 18, day: Date().addingTimeInterval(-40 * 86_400)),
                   Hunt(id: "2", name: "Lamplight", slug: "lamplight", tagline: "A reading light for your screen", url: URL(string: "https://www.producthunt.com/posts/lamplight"), votes: 37, comments: 4, day: Date().addingTimeInterval(-200 * 86_400))]
        c.maker = "you"; c.hunted = true; c.karma = 12; c.at = Date()
        cache = c; hacker = "sailor"
        build(board)
    }
}

/// Where each app can be found, what there is to buy in it, and what to do next.
public struct LaunchPage: View {
    @ObservedObject var board: Board
    @ObservedObject var book = LaunchBook.shared
    @ObservedObject var money = MoneyBook.shared
    var under = false
    /// Shows one app on the App Store page. Without it the button opens App Store Connect.
    var show: ((StoreApp) -> Void)?
    /// Files the issues that rewrite stale launch words, and starts on them. False when one could not be filed.
    var rewrite: (([Pitch]) async -> Bool)?
    public init(board: Board, under: Bool = false, open: String? = nil, show: ((StoreApp) -> Void)? = nil, rewrite: (([Pitch]) async -> Bool)? = nil) { self.board = board; self.under = under; self.show = show; self.rewrite = rewrite; _open = State(initialValue: open) }
    @State private var filing: Set<String> = []
    @State private var open: String?      // the app whose words are showing
    @State private var every = false      // all the steps, not the first few
    @State private var token = ""
    @State private var name = ""
    @State private var copied: String?
    @Environment(\.openURL) private var openURL
    static let few = 5
    #if os(macOS)
    static let opensMany = true
    #else
    static let opensMany = false   // an iPhone leaves for the first page it opens
    #endif

    public var body: some View {
        GeometryReader { g in page(narrow: g.size.width < 620) }
            .foregroundColor(Look.text)
            .task { await book.load(board) }
            .refreshable { await book.load(board, force: true) }
    }

    func page(narrow: Bool) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            #if os(macOS)
                            Text("Launch").font(.title.weight(.bold))   // the iPhone has it in the bar
                            #endif
                            Text("Where people can find your apps, what there is to buy, and what to do next.").font(.callout).foregroundColor(Look.sub)
                            if let t = book.cache.at, !board.isSample { Text("Read \(t.formatted(date: Calendar.current.isDateInToday(t) ? .omitted : .abbreviated, time: .shortened))").font(.caption).foregroundColor(Look.sub) }
                        }
                        Spacer(minLength: 16)
                        if book.reading { ProgressView().controlSize(.small).accessibilityLabel("Reading") }
                        #if os(macOS)
                        Button("Refresh") { Task { await book.load(board, force: true) } }.buttonStyle(QuietButton(height: 28)).disabled(book.reading)
                        #endif
                    }
                    if let t = book.trouble { Text(t).foregroundColor(Look.wait).textSelection(.enabled) }
                    tiles(narrow)
                    let says = Launch.says(book.pitches)
                    if !says.isEmpty { VStack(alignment: .leading, spacing: 4) { ForEach(says, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) } } }
                    next(reader, narrow)
                    apps(narrow)
                    places(narrow)
                }.padding(24).padding(.top, under ? 20 : 0).frame(maxWidth: 1100, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: the numbers

    func tiles(_ narrow: Bool) -> some View {
        let all = book.pitches.filter { $0.app != nil }, live = all.filter { $0.live && $0.selling != .free }, unread = all.contains { $0.selling == .unread }, sells = live.filter { $0.selling == .onSale || $0.selling == .once }
        let waiting = live.filter { [.notSent, .unfinished, .withApple, .turnedDown].contains($0.selling) }.count, free = all.filter { $0.selling == .free }.count, out = all.filter(\.live).count
        let pages = book.pitches.filter(\.onHunt).count, votes = book.cache.hunts.reduce(0) { $0 + $1.votes }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: narrow ? 2 : 4), spacing: 12) {
            // The apps listed here, so this agrees with the lines under it.
            tile("Downloads, 30 days", money.sales == nil || all.isEmpty ? nil : all.reduce(0) { $0 + $1.lately }.formatted(), money.sales == nil ? MoneyPage.elsewhere : "\(out) \(out == 1 ? "app" : "apps") on the App Store")
            tile("Each 100 downloads made", money.sales.flatMap { Launch.perHundred($0, rates: money.rates) }.map { $0.formatted(.currency(code: Cash.home)) },
                 money.sales.map { $0.downloads >= 100 ? "\($0.downloads.formatted()) downloads so far" : "Once 100 people have an app" } ?? MoneyPage.elsewhere)
            tile("Something to buy", live.isEmpty || unread ? nil : "\(sells.count) of \(live.count) apps", unread ? "Asking Apple" : waiting > 0 ? "\(waiting) more on the way" : free > 0 ? "\(free) free on purpose" : live.isEmpty ? nil : sells.count == live.count ? "In every app" : "The rest have nothing")
            tile("Product Hunt", book.cache.hunted ? "\(votes.formatted()) \(votes == 1 ? "vote" : "votes")" : pages > 0 ? "\(pages) \(pages == 1 ? "page" : "pages")" : nil,
                 book.cache.hunted ? "\(pages) \(pages == 1 ? "page" : "pages")" : pages > 0 ? "From your launch notes" : "Connect it below")
        }
    }

    func tile(_ name: String, _ value: String?, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.callout).foregroundColor(Look.sub).lineLimit(1).minimumScaleFactor(0.8)
            Text(value ?? "–").font(.system(size: 24, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            Text(note ?? " ").font(.callout).foregroundColor(Look.sub).lineLimit(1)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Look.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).accessibilityElement(children: .combine)
    }

    // MARK: what to do

    static let marks: [Step.Kind: (String, Color)] = [.turnedDown: ("xmark.circle.fill", Look.bad), .notSent: ("paperplane.fill", Look.wait), .unfinished: ("exclamationmark.circle.fill", Look.wait),
        .oldWords: ("pencil.circle.fill", Look.wait), .oldName: ("pencil.circle.fill", Look.wait), .nothing: ("cart.badge.plus", Look.accent), .noPage: ("megaphone.fill", Look.accent)]

    @ViewBuilder func next(_ reader: ScrollViewProxy, _ narrow: Bool) -> some View {
        let shown = every ? book.steps : Array(book.steps.prefix(Self.few))
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Do next").font(.headline)
                Spacer(minLength: 8)
                refresh
            }.padding(.bottom, 8)
            if book.steps.isEmpty {
                Text(book.pitches.isEmpty ? (book.reading ? "Reading your apps." : "No apps here yet.") : "Nothing stands out. Every app people get has something to buy and a page.").foregroundColor(Look.sub)
            }
            ForEach(shown) { s in
                Divider()
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: Self.marks[s.kind]!.0).foregroundColor(Self.marks[s.kind]!.1).frame(width: 18).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                        Text(s.why).font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
                        if narrow { act(s, reader).padding(.top, 6) }
                    }
                    Spacer(minLength: 12)
                    if !narrow { act(s, reader) }
                }.padding(.vertical, 8)
            }
            if book.steps.count > Self.few {
                Divider()
                Button(every ? "Show fewer" : "Show all \(book.steps.count)") { withAnimation(.easeOut(duration: 0.15)) { every.toggle() } }.buttonStyle(.plain).font(.callout).foregroundColor(Look.sub).frame(minHeight: 32)
            }
        }
    }

    func filed(_ p: Pitch) -> Bool { board.issues.contains { $0.repo == p.repo && $0.title == Board.rewriteTitle(p.name) } }

    func file(_ all: [Pitch]) {
        guard let rewrite else { return }
        filing.formUnion(all.map(\.id))
        Task {
            if await !rewrite(all) { book.trouble = board.trouble ?? "The issue could not be filed." }
            filing.subtract(all.map(\.id))
        }
    }

    /// One press for every post gone stale: old words are rewritten, and a page under an old name is opened to be changed there.
    @ViewBuilder var refresh: some View {
        if rewrite != nil {
            let words = book.pitches.filter { $0.oldWords && $0.repo != nil && !filed($0) }
            let pages = book.pitches.compactMap { $0.oldName == nil ? nil : $0.hunt?.url }
            if !words.isEmpty || !pages.isEmpty {
                Button("Refresh Posts") {
                    for u in pages { openURL(u) }
                    if !words.isEmpty { file(words) }
                }.buttonStyle(QuietButton(height: 28)).disabled(!filing.isEmpty || board.isSample)
                    .help("Files an issue to rewrite old launch words and starts on it. Opens each Product Hunt page that has an old name.")
            }
        }
    }

    /// The one button a step has: what solves it, the words to change, or the app whose subscription it is about.
    @ViewBuilder func act(_ s: Step, _ reader: ScrollViewProxy) -> some View {
        if let p = book.pitches.first(where: { $0.id == s.pitch }) {
            if s.kind == .oldWords, rewrite != nil, p.repo != nil {
                if filed(p) { Text("Issue filed").font(.callout).foregroundColor(Look.sub) }
                else { Button(filing.contains(p.id) ? "Filing" : "Rewrite the Words") { file([p]) }.buttonStyle(QuietButton(height: 28)).disabled(filing.contains(p.id) || board.isSample) }
            }
            else if s.kind == .oldName, let u = p.hunt?.url { Button("Open Its Page") { openURL(u) }.buttonStyle(QuietButton(height: 28)) }
            else if s.kind == .noPage, Self.opensMany, !p.launchDoors.isEmpty {
                // The row opens too, so the words are there to copy.
                Button("Post It") { withAnimation(.easeOut(duration: 0.2)) { open = p.id; reader.scrollTo(p.id, anchor: .top) }; for d in p.launchDoors { openURL(d.url) } }.buttonStyle(QuietButton(height: 28))
                    .help("Opens \(p.launchDoors.map(\.name).joined(separator: " and ")). Nothing is posted until you press the button there.")
            }
            else if [.oldWords, .oldName, .noPage].contains(s.kind) { Button("Show the Words") { withAnimation(.easeOut(duration: 0.2)) { open = p.id; reader.scrollTo(p.id, anchor: .top) } }.buttonStyle(QuietButton(height: 28)) }
            else if let a = p.app { Button(show == nil ? "Open App Store Connect" : "Show the App") { store(a) }.buttonStyle(QuietButton(height: 28)) }
        }
    }

    func store(_ a: StoreApp) {
        if let show { show(a) } else if let u = URL(string: "https://appstoreconnect.apple.com/apps/\(a.id)/distribution/subscriptions") { openURL(u) }
    }

    // MARK: each app

    static let colours: [Selling: Color] = [.turnedDown: Look.bad, .onSale: Look.live, .withApple: Look.wait, .notSent: Look.wait, .unfinished: Look.wait, .once: Look.live, .nothing: Look.sub, .free: Look.sub, .unread: Look.sub]

    func apps(_ narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Apps").font(.headline); Spacer()
                Group {
                    if !narrow { Text("30 days").frame(width: 70, alignment: .trailing) }
                    Text("To buy").frame(width: 124, alignment: .leading).padding(.leading, 16)
                    if !narrow { Text("Product Hunt").frame(width: 110, alignment: .leading); Text("Also on").frame(width: 100, alignment: .leading) }
                }.font(.callout).foregroundColor(Look.sub)
                Color.clear.frame(width: 16, height: 1)
            }.padding(.bottom, 8)
            ForEach(book.pitches) { p in
                Divider()
                Button { withAnimation(.easeOut(duration: 0.15)) { open = open == p.id ? nil : p.id } } label: {
                    HStack {
                        AppPicture(p.app.flatMap { board.icons[$0.id] }, name: p.name, size: 24)
                        Text(p.name).lineLimit(1)
                        Spacer(minLength: 8)
                        if !narrow { Text(p.lately > 0 ? p.lately.formatted() : "–").monospacedDigit().frame(width: 70, alignment: .trailing) }
                        Group {
                            if p.app == nil { Text("–").foregroundColor(Look.sub) }
                            else { HStack(spacing: 6) { Circle().fill(Self.colours[p.selling]!).frame(width: 8, height: 8); Text(p.selling.words).lineLimit(1) } }
                        }.frame(width: 124, alignment: .leading).padding(.leading, 16)
                        if !narrow {
                            hunt(p).frame(width: 110, alignment: .leading)
                            Text(Place.allCases.filter { $0 != .hunt && !p.kit.links($0).isEmpty }.map(\.words).joined(separator: ", ")).font(.callout).foregroundColor(Look.sub).lineLimit(1).frame(width: 100, alignment: .leading)
                        }
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundColor(Look.sub).rotationEffect(.degrees(open == p.id ? 90 : 0)).frame(width: 16)
                    }.frame(minHeight: 36).contentShape(Rectangle())
                }.buttonStyle(.plain).id(p.id).accessibilityHint("Shows its launch words")
                if open == p.id { words(p, narrow).padding(.bottom, 12) }
            }
        }
    }

    @ViewBuilder func hunt(_ p: Pitch) -> some View {
        if let h = p.hunt {
            HStack(spacing: 4) { Image(systemName: "arrowtriangle.up.fill").font(.caption2); Text(h.votes.formatted()).monospacedDigit(); if p.oldName != nil { Text("old name").font(.callout) } }
                .foregroundColor(p.oldName != nil ? Look.wait : Look.text).accessibilityElement(children: .ignore).accessibilityLabel("\(h.votes) votes on Product Hunt" + (p.oldName != nil ? ", under an old name" : ""))
        } else if p.onHunt { Text("Posted").foregroundColor(Look.sub) }
        else { Text(p.kit.written ? "Words ready" : "–").foregroundColor(Look.sub) }
    }

    /// The words to post, each with a button that copies it, and where they went.
    func words(_ p: Pitch, _ narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if p.oldWords { Label("These words still promise one payment or no subscription. The app has \(p.selling == .onSale ? "a subscription now" : "one set up").",systemImage: "exclamationmark.triangle.fill").foregroundColor(Look.wait).fixedSize(horizontal: false, vertical: true) }
            if let old = p.oldName { Label("Product Hunt still calls it \(old).", systemImage: "exclamationmark.triangle.fill").foregroundColor(Look.wait) }
            #if os(macOS)
            everywhere(p)   // an iPhone leaves for the first page it opens, so this is for the Mac
            #endif
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Product Hunt").fontWeight(.semibold)
                    if let h = p.hunt { Text("\(h.votes.formatted()) votes, \(h.comments.formatted()) comments" + (h.day.map { ", \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "")).font(.callout).foregroundColor(Look.sub).lineLimit(1) }
                    Spacer(minLength: 8)
                    let page = p.hunt?.url ?? p.kit.links(.hunt).first?.url
                    Button(page == nil ? "Open Product Hunt" : "Open Its Page") { if let u = page ?? URL(string: "https://www.producthunt.com/posts/new") { openURL(u) } }.buttonStyle(QuietButton(height: 28))
                }
                if p.kit.written {
                    field(p, "Name", p.kit.name.isEmpty ? p.name : p.kit.name, 40, narrow)
                    field(p, "Tagline", p.kit.tagline, 60, narrow)
                    field(p, "Description", p.kit.about, 260, narrow)
                    field(p, "Topics", p.kit.topics, nil, narrow)
                    field(p, "First comment", p.kit.comment, nil, narrow)
                } else {
                    Text("No words for Product Hunt yet." + (p.repo.map { " Trippy reads them from launch/producthunt.md in \($0.components(separatedBy: "/").last ?? $0): a line each for Name, Tagline and Description, then a First comment heading." } ?? " Trippy found no project of yours for this app."))
                        .font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !p.kit.threads.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Reddit").fontWeight(.semibold)
                    ForEach(p.kit.threads) { t in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) { Text("r/\(t.place)").font(.callout).foregroundColor(Look.sub); Text(t.title).lineLimit(2).textSelection(.enabled) }
                            Spacer(minLength: 8)
                            if !narrow { copy(p.id + t.place + "title", "Copy Title", t.title); copy(p.id + t.place + "body", "Copy Text", t.body) }
                            Button("Open") { if let u = t.link { openURL(u) } }.buttonStyle(QuietButton(height: 28)).accessibilityLabel("Open a new post in r/\(t.place)")
                        }
                    }
                    Text("Reddit's page opens with the words in it, and nothing is posted until you press its button. Many places ban posts written by AI, so say it your own way first.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !p.kit.posted.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Posted").fontWeight(.semibold)
                    ForEach(p.kit.posted, id: \.self) { l in
                        Link(destination: l.url) { Text(l.place.words + (l.note.isEmpty ? "" : ", \(l.note)")).lineLimit(1) }.foregroundColor(Look.accent)
                    }
                }
            }
            if let a = p.app {
                HStack(alignment: .firstTextBaseline) {
                    if p.selling == .nothing || p.selling == .free {
                        Toggle("Free on purpose", isOn: Binding(get: { book.free.contains(a.id) }, set: { book.keepFree(a.id, $0, board) })).toggleStyle(.switch).controlSize(.small).fixedSize()
                    }
                    Text(p.selling == .unread ? "Subscriptions not read yet." : p.plans.isEmpty ? "No subscription in App Store Connect." :p.plans.map { "\($0.name): \($0.state.lowercased().replacingOccurrences(of: "_", with: " "))" }.joined(separator: ". ") + ".").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(show == nil ? "Open App Store Connect" : "Show the App") { store(a) }.buttonStyle(QuietButton(height: 28))
                }
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Look.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// One press opens every place this app has no post yet. The last press on each stays with a person.
    @ViewBuilder func everywhere(_ p: Pitch) -> some View {
        let doors = p.doors
        if !doors.isEmpty {
            let filled = doors.filter(\.filled).map(\.name)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Button("Post Everywhere") { for d in doors { openURL(d.url) } }.buttonStyle(QuietButton(height: 28))
                Text("Opens \(doors.map(\.name).joined(separator: ", ")). " + (filled.isEmpty ? "" : "The words are filled in for \(filled.joined(separator: " and ")). ")
                     + "Copy them from below for the rest, and write your own for Hacker News. Nothing is posted until you press the button there.")
                    .font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func field(_ p: Pitch,_ label: String, _ words: String, _ most: Int?, _ narrow: Bool) -> some View {
        Group {
            if !words.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if !narrow { Text(label).font(.callout).foregroundColor(Look.sub).frame(width: 104, alignment: .leading) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(words).lineLimit(label == "First comment" ? 4 : nil).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        if let most { Text("\(words.count) of \(most)").font(.caption.monospacedDigit()).foregroundColor(words.count > most ? Look.bad : Look.sub) }
                    }
                    Spacer(minLength: 8)
                    copy(p.id + label, "Copy", words).accessibilityLabel("Copy the \(label.lowercased())")
                }
            }
        }
    }

    func copy(_ key: String, _ title: String, _ words: String) -> some View {
        Button(copied == key ? "Copied" : title) {
            #if os(macOS)
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(words, forType: .string)
            #else
            UIPasteboard.general.string = words
            #endif
            copied = key
        }.buttonStyle(QuietButton(height: 28)).disabled(words.isEmpty)
    }

    // MARK: where to post

    func places(_ narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Where to post").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: narrow ? 1 : 3), spacing: 12) {
                card("Product Hunt") {
                    if book.cache.hunted {
                        Text("Signed in as \(book.cache.maker.isEmpty ? "you" : "@" + book.cache.maker), with \(book.cache.hunts.count) \(book.cache.hunts.count == 1 ? "page" : "pages").")
                        if !board.isSample { Button("Disconnect") { Task { await book.connectHunt("", board) } }.buttonStyle(QuietButton(height: 28)) }
                    } else {
                        #if os(macOS)
                        Text(book.allowing ? "Product Hunt is open in your browser. Press Authorize there." : "It opens in your browser, where you are signed in. Trippy reads every page you made and its votes, and can not post.")
                        Button("Connect Product Hunt") { Task { await book.openHunt(board) } }.buttonStyle(QuietButton(height: 28)).disabled(book.allowing)
                        #else
                        Text("Press Create Token on Product Hunt, then paste it here to see every page you made, its votes, and names that went stale. It only reads, and it stays in the Keychain here.")
                        HStack { SecureField("Token", text: $token).textFieldStyle(.roundedBorder); Button("Connect") { let t = token; token = ""; Task { await book.connectHunt(t, board) } }.buttonStyle(QuietButton(height: 28)).disabled(token.isEmpty) }
                        Link("Make a token on Product Hunt", destination: URL(string: "https://www.producthunt.com/v2/oauth/applications")!).foregroundColor(Look.accent)
                        #endif
                    }
                    Text("A launch lasts one day and starts at 12:01 at night in California. Product Hunt lets apps read and never post, so Trippy gets the words ready and you press the button there.").foregroundColor(Look.sub)
                }
                card("Reddit") {
                    Text("Most places want karma before a first post, and many ban posts written by AI. Read the rules of the place, then say it your own way.")
                    Text("Two posts about your own apps on one day tend to be taken down, so several apps go in one post. Reddit shows nothing to an app that is not signed in, so Trippy only knows the links in your launch notes.").foregroundColor(Look.sub)
                }
                card("Hacker News") {
                    if let k = book.cache.karma, !book.hacker.isEmpty { Text("\(book.hacker) has \(k.formatted()) karma.") }
                    HStack { TextField(book.hacker.isEmpty ? "Your name there" : book.hacker, text: $name).textFieldStyle(.roundedBorder); Button("Save") { let n = name; name = ""; Task { await book.setHacker(n, board) } }.buttonStyle(QuietButton(height: 28)).disabled(name.isEmpty || board.isSample) }
                    Text("Show HN is closed to new names until they have taken part for a while, and its rules ban words written or edited by AI. Trippy writes nothing for it.").foregroundColor(Look.sub)
                }
                card("More places") {
                    ForEach([Place.x, .alternativeTo, .betaList, .uneed, .indieHackers], id: \.self) { Link($0.words, destination: $0.start).foregroundColor(Look.accent) }
                    Text("Add a Post: line with the link to your launch notes once an app is up, and Trippy stops opening that place for it.").foregroundColor(Look.sub)
                }
            }
        }
    }

    func card<V: View>(_ title: String, @ViewBuilder _ body: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).fontWeight(.semibold)
            Group { body() }.font(.callout).fixedSize(horizontal: false, vertical: true)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Look.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
