import SwiftUI
import TripwireCore

/// One app on the App Store: where it stands, what Apple wants, its search words, and everything else App Store Connect does.
public struct StorePage: View {
    @ObservedObject var board: Board
    let app: StoreApp, engine: Engine, fix: (StoreApp) -> Void, open: (Issue) -> Void
    @State private var tab = Self.first
    static var first = Tab.overview
    public static var opensOnWords: Bool { get { first == .words } set { first = newValue ? .words : .overview } }   // for the pictures
    public init(board: Board, app: StoreApp, engine: Engine, fix: @escaping (StoreApp) -> Void, open: @escaping (Issue) -> Void) { self.board = board; self.app = app; self.engine = engine; self.fix = fix; self.open = open }

    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview", words = "Search Words", versions = "Versions", metadata = "Listing", media = "Pictures", builds = "Builds", testflight = "TestFlight", reviews = "Reviews"
        case submissions = "Submissions", purchases = "Purchases", events = "Events", cloud = "Xcode Cloud", timeline = "Timeline"
        var id: String { rawValue }
    }
    var asc: ASCApp { ASCApp(id: app.id, name: app.name, bundleId: app.bundle) }

    public var body: some View {
        Group {
            switch tab {
            case .overview: Overview(board: board, app: app, engine: engine, fix: fix, open: open)
            case .words: WordsPage(board: board, app: app, engine: engine)
            default: if Shell.find("asc") == nil { Blank("This part needs the asc tool", "It is free. Install it, sign in once, and the rest of App Store Connect shows up here.") } else { more }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    StoreIcon(board: board, app: app, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name).font(.title2.weight(.bold)).lineLimit(1)
                        Text(board.home(app) ?? app.bundle).font(.callout).foregroundColor(Look.sub).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button("Open") { NSWorkspace.shared.open(app.page) }.buttonStyle(QuietButton(height: 28)).help("Open in App Store Connect").fixedSize()
                }.padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 8)
                GeometryReader { g in tabs(Self.fitting(g.size.width)) }.frame(height: 28).padding(.horizontal, 16).padding(.bottom, 8)
            }.background(Look.bg)
        }
        .font(.body).foregroundColor(Look.text).tint(Look.accent)
    }

    /// How many tabs go beside each other, worked out from their words. ViewThatFits built every row to measure it, and each More menu it threw
    /// away made the window lay itself out again, which built them all again.
    static func fitting(_ width: CGFloat) -> Int {
        let font = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .semibold)
        let each = Tab.allCases.map { ceil(($0.rawValue as NSString).size(withAttributes: [.font: font]).width) + 16 }
        return [13, 9, 7, 5].first { n in
            let more = each.dropFirst(n).max().map { $0 + 16 } ?? -4   // the menu can hold any of the names it hides, and has an arrow
            return each.prefix(n).reduce(0) { $0 + $1 + 4 } + more <= width
        } ?? 3
    }

    func tabs(_ n: Int) -> some View {
        let shown = Tab.allCases.prefix(n), rest = Array(Tab.allCases.dropFirst(n))
        return HStack(spacing: 4) {
            ForEach(shown) { t in
                Button { tab = t } label: { name(t.rawValue, on: tab == t) }.buttonStyle(.plain).accessibilityAddTraits(tab == t ? .isSelected : [])
            }
            if !rest.isEmpty {
                Menu { ForEach(rest) { t in Button(t.rawValue) { tab = t } } } label: { Text(rest.contains(tab) ? tab.rawValue : "More").font(.callout.weight(rest.contains(tab) ? .semibold : .regular)) }
                    .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 8).frame(height: 28).background(rest.contains(tab) ? Look.raised : .clear, in: Capsule())
            }
        }.fixedSize()
    }
    func name(_ s: String, on: Bool) -> some View {
        Text(s).font(.callout.weight(on ? .semibold : .regular)).foregroundColor(on ? Look.text : Look.sub).padding(.horizontal, 8).frame(height: 28).background(on ? Look.raised : .clear, in: Capsule()).contentShape(Capsule())
    }

    @ViewBuilder var more: some View {
        switch tab {
        case .versions: VersionsView(app: asc)
        case .metadata: MetadataView(app: asc)
        case .media: MediaView(app: asc)
        case .builds: BuildsView(app: asc)
        case .testflight: TestFlightView(app: asc)
        case .reviews: ReviewsView(app: asc)
        case .submissions: SubmissionsView(app: asc)
        case .events: EventsView(app: asc)
        case .purchases: PurchasesTab(app: asc)
        case .cloud: XcodeCloudView(app: asc)
        case .timeline: TimelineView(app: asc)
        case .overview, .words: EmptyView()
        }
    }
}

public struct StoreIcon: View {
    @ObservedObject var board: Board
    let app: StoreApp, size: CGFloat
    public init(board: Board, app: StoreApp, size: CGFloat) { self.board = board; self.app = app; self.size = size }
    public var body: some View {
        AppPicture(board.icons[app.id], name: app.name, size: size)
    }
}

public struct StageDot: View {
    let s: StoreVersion.Stage
    public init(_ s: StoreVersion.Stage) { self.s = s }
    public static let looks: [StoreVersion.Stage: (String, Color)] = [.rejected: ("xmark.circle.fill", Look.bad), .review: ("clock", Look.wait), .draft: ("circle", Look.sub), .live: ("checkmark.circle.fill", Look.live)]
    public var body: some View { Image(systemName: Self.looks[s]!.0).foregroundColor(Self.looks[s]!.1).font(.callout).frame(width: 18).accessibilityLabel(s.words) }
}

struct Overview: View {
    @ObservedObject var board: Board
    let app: StoreApp, engine: Engine, fix: (StoreApp) -> Void, open: (Issue) -> Void
    @State private var answering = false
    @State private var all = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(app.latest) { v in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            StageDot(v.stage)
                            Text("\(v.device) \(v.number)").fontWeight(.medium)
                            Text(v.stage == .live ? v.stage.words : Theme.words(v.state)).foregroundColor(Look.sub)
                            Spacer(minLength: 0)
                            Text(v.at.ago).font(.caption.monospacedDigit()).foregroundColor(Look.sub)
                        }
                    }
                }
                if app.stage == .rejected { rejected }
                if Shell.find("asc") != nil, !board.isSample { ChecklistSection(app: ASCApp(id: app.id, name: app.name, bundleId: app.bundle)); SalesSection(app: ASCApp(id: app.id, name: app.name, bundleId: app.bundle)) }
            }.frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading).padding(24)
        }
        .sheet(isPresented: $answering) { ResolveView(store: .shared, only: [app.id]) { answering = false } }
    }

    @ViewBuilder var rejected: some View {
        let r = board.rejections[app.id], i = board.issue(for: app)
        VStack(alignment: .leading, spacing: 12) {
            Text("What Apple wants").font(.headline)
            if let r {
                ForEach(r.rules, id: \.self) { Text($0).fontWeight(.medium) }
                let words = r.asks
                Text(all || words.count < 700 ? words : words.prefix(600) + "...").textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if words.count >= 700 { Button(all ? "Show Less" : "Show All") { all.toggle() }.buttonStyle(.plain).foregroundColor(Look.accent) }
                if r.answered { Text("You answered. The next word is Apple's.").foregroundColor(Look.wait) }
            } else { Text("Apple's message could not be read. Sign in with your Apple account to see it.").foregroundColor(Look.sub) }
            HStack(spacing: 8) {
                if let i { Button("Open Its Issue") { open(i) }.buttonStyle(QuietButton()) }
                else { Button("Fix") { fix(app) }.buttonStyle(MainButton()).disabled(board.busy.contains(app.id) || board.home(app) == nil).help(board.home(app) == nil ? "No project of yours names this app" : "Turn it into an issue and fix it") }
                if Shell.find("asc") != nil, r?.answered != true {
                    Button("Answer Apple") {
                        Writer.ask = { [engine] in try await engine.ask($0, careful: true) }; Facts.owner = board.me?.login ?? ""
                        if let h = board.home(app) { UserDefaults.standard.set(h, forKey: "repo." + app.id) }
                        Store.shared.take(board.apps, icons: board.icons); answering = true
                    }.buttonStyle(QuietButton())
                }
            }
            if board.waitsForBuild(app) { Text("Its fix is done. Apple needs a new build next.").foregroundColor(Look.wait) }
            if board.home(app) == nil { Text("Trippy found no project of yours with the bundle id \(app.bundle).").font(.callout).foregroundColor(Look.sub) }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Look.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// The words people type to find the app, checked and improved.
struct WordsPage: View {
    @ObservedObject var board: Board
    let app: StoreApp, engine: Engine
    @State private var version: StoreVersion?
    @State private var words: [SearchWords] = []
    @State private var saved: [String: String] = [:]
    @State private var busy: Set<String> = []
    @State private var note: String?
    @State private var asking: SearchWords?

    var body: some View {
        let pick = version ?? app.latest.first { $0.editable } ?? app.latest.first
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Apple searches the name, the subtitle and these words.").foregroundColor(Look.sub)
                    Spacer(minLength: 8)
                    if app.latest.count > 1 { Picker("", selection: Binding(get: { pick }, set: { version = $0 })) { ForEach(app.latest) { v in Text("\(v.device) \(v.number)").tag(Optional(v)) } }.labelsHidden().fixedSize() }
                }
                if let v = pick, !v.editable { Text("\(v.number) is \(v.stage == .live ? "live" : "with Apple"), so new words go out with the next version.").foregroundColor(Look.wait) }
                if words.isEmpty, note == nil { ProgressView().frame(maxWidth: .infinity).padding(24) }
                ForEach($words) { $w in card($w, editable: pick?.editable == true) }
                if let note { Text(note).foregroundColor(Look.sub).textSelection(.enabled) }
            }.frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading).padding(24)
        }
        .task(id: pick?.id) { if let pick { await load(pick) } }
        .onChange(of: board.sampleWords) { new in if let new, !words.isEmpty { words[0].field = new } }
        .confirmationDialog("Save these search words to App Store Connect?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { w in
            Button("Save") { Task { await save(w) } }
        } message: { w in Text("\(app.name), \(w.locale):\n\(w.field)") }
    }

    func card(_ w: Binding<SearchWords>, editable: Bool) -> some View {
        let v = w.wrappedValue, waiting = busy.contains(v.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack { Text(Locale.current.localizedString(forIdentifier: v.locale) ?? v.locale).font(.headline); Spacer(); Text("\(v.field.count) of \(SearchWords.room)").font(.caption.monospacedDigit()).foregroundColor(v.field.count > SearchWords.room ? Look.bad : Look.sub) }
            Text(v.field.isEmpty ? " " : v.field).hidden().frame(maxWidth: .infinity, alignment: .leading)   // the field is as tall as its words, focused or not
                .overlay(alignment: .topLeading) { TextField("Search words", text: w.field, axis: .vertical).textFieldStyle(.plain) }.padding(8).overlay(RoundedRectangle(cornerRadius: Look.corner, style: .continuous).strokeBorder(Look.line))
            ForEach(v.problems, id: \.self) { p in Label(p, systemImage: "exclamationmark.circle").font(.callout).foregroundColor(Look.wait) }
            HStack(spacing: 8) {
                Button(waiting ? "Thinking" : "Improve") { Task { await improve(w) } }.buttonStyle(QuietButton(height: 28)).disabled(waiting)
                if v.field != saved[v.id] {
                    Button("Undo") { w.wrappedValue.field = saved[v.id] ?? "" }.buttonStyle(QuietButton(height: 28))
                    if editable { Button("Save") { asking = v }.buttonStyle(MainButton(height: 28)).disabled(waiting || v.field.count > SearchWords.room) }
                    else { Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(v.field, forType: .string) }.buttonStyle(QuietButton(height: 28)) }
                }
            }
        }.padding(16).background(Look.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    func load(_ v: StoreVersion) async {
        words = []; note = nil
        guard let apple = board.apple else { note = "Sign in with your Apple account to see the search words."; return }
        do { words = try await apple.words(app, v); saved = Dictionary(uniqueKeysWithValues: words.map { ($0.id, $0.field) }); if words.isEmpty { note = "This version has no languages yet." } }
        catch { if !Task.isCancelled { note = error.localizedDescription } }
    }
    func improve(_ w: Binding<SearchWords>) async {
        let v = w.wrappedValue; busy.insert(v.id); note = nil; defer { busy.remove(v.id) }
        do { let new = try await engine.improve(v); if words.contains(where: { $0.id == v.id }) { w.wrappedValue.field = new } } catch { note = error.localizedDescription }
    }
    func save(_ w: SearchWords) async {
        busy.insert(w.id); defer { busy.remove(w.id) }
        do { try await board.apple?.save(w); saved[w.id] = w.field; note = "Saved." } catch { note = error.localizedDescription }
    }
}
