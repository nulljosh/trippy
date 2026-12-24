import SwiftUI
import UserNotifications
import TripwireCore
import TripwireStore

/// What the list shows: everything, one pile across every project, or one project.
enum Filter: Hashable {
    case all, pulls, tests, apps, progress, money, repo(String)
    var repo: String? { if case .repo(let r) = self { return r }; return nil }
    var title: String {
        switch self {
        case .all: "Issues"
        case .pulls: "Pull requests"
        case .tests: "Tests"
        case .apps: "App Store"
        case .progress: "Progress"
        case .money: "Money"
        case .repo(let r): String(r.split(separator: "/").last ?? "")
        }
    }
    @MainActor func issues(_ b: Board) -> [Issue] {
        switch self {
        case .all: b.issues
        case .pulls: b.issues.filter { b.stage($0) == .pr }
        case .tests, .apps, .progress, .money: []
        case .repo(let r): b.issues(in: r)
        }
    }
}

struct RootView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var board: Board
    @ObservedObject var prefs: Prefs
    @Binding var showSweep: Bool
    @Binding var showNew: Bool
    @State var filter = Filter.all
    @State var picked: String?
    @State var app: String?   // the one open on the App Store page
    @State private var query = ""
    @State private var keys: Any?
    @State private var window: NSWindow?
    @AppStorage("shutPiles") private var closed = Fold.usual
    @AppStorage("sidebar") private var stored = true
    var side: Bool?   // for pictures
    var shown: Bool { side ?? stored }

    /// The list in the order it is drawn, so the arrow keys move the way the eye does.
    var sections: [(String, [Issue])] {
        let all = filter.issues(board)
        let shown = query.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.name.localizedCaseInsensitiveContains(query) || "#\($0.number)" == query }
        let byStage = Dictionary(grouping: shown) { board.stage($0) }, going = board.going
        return IssueList.order.compactMap { name, stages in
            var part = stages.flatMap { byStage[$0] ?? [] }
            if name == "Working" { part = going.compactMap { id in part.first { $0.id == id } } + part.filter { !going.contains($0.id) } }
            return part.isEmpty ? nil : (name, part)
        }
    }

    var body: some View {
        let sections = sections
        HStack(spacing: 0) {
            if shown { Sidebar(board: board, filter: $filter).frame(width: 208).transition(.move(edge: .leading)) }
            if filter == .money {
                MoneyPage(sample: board.isSample, under: !shown).frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.bg)
            } else if filter == .progress {
                ProgressPage(tallies: board.tallies, left: board.left, under: !shown) { filter = $0.filter }.equatable()
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.bg)
                    .task { while !Task.isCancelled { await board.tally(olderThan: 60); try? await Task.sleep(nanoseconds: 60_000_000_000) } }
            } else { Group {
                if filter == .tests { TestList(board: board, prefs: prefs, picked: $picked) }
                else if filter == .apps { AppsList(board: board, prefs: prefs, app: $app, picked: $picked) }
                else { IssueList(board: board, prefs: prefs, filter: filter, sections: sections, picked: $picked, query: $query, showSweep: $showSweep) }
            }.frame(minWidth: 352, maxWidth: 380).layoutPriority(1).environment(\.underButtons, !shown)
            Rectangle().fill(Look.line).frame(width: 1)
            Group {
                if let i = board.issues.first(where: { $0.id == picked }) { Detail(board: board, prefs: prefs, issue: i).id(i.id) }
                else if filter == .apps, let a = board.apps.first(where: { $0.id == app }) ?? board.apps.first(where: { $0.stage == .rejected }) {
                    StorePage(board: board, app: a, engine: prefs.engine, fix: { a in Task { picked = await prefs.fix([a], on: board) } }, open: { picked = $0.id }).id(a.id)
                }
                else if filter != .pulls, filter != .tests, !board.live.isEmpty || board.sweeping != nil { LivePage(board: board, picked: $picked) }
                else { Nothing(board: board, filter: filter) }
            }.frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity).background(Look.bg) }
        }
        .overlay(alignment: .topLeading) {
            // Beside the window's own buttons, and at the edge of the sidebar when it is out.
            Button { withAnimation(.easeOut(duration: 0.2)) { stored.toggle() } } label: {
                Image(systemName: "sidebar.left").font(.system(size: 14)).foregroundColor(Look.sub).frame(width: 28, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).help(shown ? "Hide the sidebar" : "Show the sidebar").accessibilityLabel(shown ? "Hide the sidebar" : "Show the sidebar").offset(x: shown ? 172 : 76, y: 4)
        }
        .foregroundColor(Look.text).tint(Look.accent)
        .ignoresSafeArea(edges: .top)
        .onReceive(Keeper.shared.$go) { f in if let f { filter = f; Keeper.shared.go = nil } }
        .sheet(isPresented: $showSweep) { SweepSheet(board: board, prefs: prefs, repo: filter.repo) { showSweep = false } }
        .sheet(isPresented: $showNew) { NewIssue(board: board, repo: filter.repo) { i in showNew = false; if let i { picked = i.id } }.frame(width: 480) }
        .overlay { if board.session == .out { SignInPage(board: board) } }
        .background(WindowFinder(window: $window))
        .onAppear { listen(); Keeper.shared.openWindow = openWindow }
        .onDisappear { if let keys { NSEvent.removeMonitor(keys) }; keys = nil }
        .onChange(of: board.sweeping) { s in if s != nil { picked = nil } }
        .onChange(of: filter) { _ in picked = nil }   // the page beside a list never shows something from another one
    }

    /// Up, down, j and k move through the list, unless something is being typed.
    func listen() {
        guard keys == nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard let window, e.window === window, board.session != .out, !(window.firstResponder is NSText), e.window?.attachedSheet == nil,
                  e.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return e }
            switch (e.keyCode, e.charactersIgnoringModifiers) {
            case (125, _), (_, "j"): move(1); return nil
            case (126, _), (_, "k"): move(-1); return nil
            default: return e
            }
        }
    }
    func move(_ by: Int) {
        let shut = query.isEmpty && filter != .pulls ? Fold.set(closed) : []
        let ids = sections.filter { !shut.contains($0.0) }.flatMap(\.1).map(\.id)
        guard !ids.isEmpty else { return }
        guard let at = ids.firstIndex(where: { $0 == picked }) else { picked = by > 0 ? ids.first : ids.last; return }
        picked = ids[min(max(at + by, 0), ids.count - 1)]
    }
}

/// Finds the window this view is in, so keys pressed in Settings are left alone.
struct WindowFinder: NSViewRepresentable {
    @Binding var window: NSWindow?
    func makeNSView(context: Context) -> NSView { let v = NSView(); DispatchQueue.main.async { window = v.window; Keeper.shared.window = v.window; Self.calm(v.window); if Keeper.shared.startHidden { Keeper.shared.startHidden = false; v.window?.close() } }; return v }
    /// macOS puts the cursor in the first field it finds. Nobody asked to search yet.
    static func calm(_ w: NSWindow?) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { w?.makeFirstResponder(nil) } }
    func updateNSView(_ v: NSView, context: Context) { if window !== v.window { DispatchQueue.main.async { window = v.window } } }
}

private struct UnderButtons: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { /// The list reaches the window's own buttons, because the sidebar is hidden.
    var underButtons: Bool { get { self[UnderButtons.self] } set { self[UnderButtons.self] = newValue } } }

/// Where you are. Icons are grey: a colour here means something is wrong or being worked on.
struct Sidebar: View {
    @ObservedObject var board: Board
    @Binding var filter: Filter
    @AppStorage("everyProject") private var every = false
    static let few = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 44)  // the window buttons
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    row(.all, icon: "smallcircle.filled.circle", count: board.issues.filter { board.stage($0) != .merged }.count)
                    row(.pulls, icon: "arrow.triangle.pull")
                    row(.tests, icon: "checkmark.seal", count: board.projects.filter { $0.pile == .failing }.count, wrong: true)
                    row(.apps, icon: "bag", count: board.turned.count, wrong: true)
                    row(.progress, icon: "chart.xyaxis.line")
                    row(.money, icon: "dollarsign.circle")
                    let shares = board.shares, hands = board.hands, repos = board.repos, rest = repos.filter { r in !hands.contains { $0.repo == r.repo } }
                    if !hands.isEmpty {
                        head("Working on now")
                        ForEach(hands, id: \.repo) { h in row(.repo(h.repo), count: repos.first { $0.repo == h.repo }?.count ?? h.work.count, share: shares[h.repo] ?? 0, work: h.work) }
                    }
                    if !rest.isEmpty { head("Projects") }
                    // The ones with the most to do, then the rest when asked. The one you are in is always there.
                    let shown = every || rest.count <= Self.few + 2 ? rest : rest.enumerated().filter { $0.offset < Self.few || filter == .repo($0.element.repo) }.map(\.element)
                    ForEach(shown, id: \.repo) { r in row(.repo(r.repo), count: r.count, share: shares[r.repo] ?? 0) }
                    if rest.count > Self.few + 2 {
                        Button { withAnimation(.easeOut(duration: 0.15)) { every.toggle() } } label: {
                            Text(every ? "Show fewer" : "Show all \(rest.count)").font(.callout).foregroundColor(Look.sub).padding(.leading, 34).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 8).padding(.bottom, 8).animation(.easeOut(duration: 0.2), value: board.hands.map(\.repo))
            }
            Button { openSettings() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape").frame(width: 18)
                    Text(board.session == .offline ? "Offline" : "Settings")
                    Spacer(minLength: 0)
                }.foregroundColor(Look.sub).padding(.horizontal, 16).frame(height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).help(board.me.map { "Signed in as \($0.login)" } ?? "Settings")
        }.coolGlass()
    }

    func head(_ s: String) -> some View {
        Text(s).font(.caption.weight(.semibold)).foregroundColor(Look.sub).padding(.horizontal, 8).padding(.top, 16).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
    }

    func row(_ f: Filter, icon: String? = nil, count: Int? = nil, wrong: Bool = false, share: Double = 0, work: [Live] = []) -> some View {
        let n = count ?? f.issues(board).count
        return Button { filter = f } label: {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).foregroundColor(Look.sub).frame(width: 18) } else if work.isEmpty { Pie(share).frame(width: 18) } else { BusyPie(share, work).frame(width: 18) }
                Text(f.title).fontWeight(filter == f ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 4)
                if n > 0 { Text("\(n)").font(.caption.weight(wrong ? .semibold : .regular).monospacedDigit()).foregroundColor(wrong ? Look.bad : Look.sub) }
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(filter == f ? Look.raised : .clear, in: RoundedRectangle(cornerRadius: Look.corner, style: .continuous))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(icon == nil ? "\(Int((share * 100).rounded()))% has a fix" + (work.isEmpty ? "" : ", \(work.count) being fixed now") : "")
    }
}

/// The top of every list: what it is, one line about it, and at most one button.
struct ListHead<B: View, More: View>: View {
    let title: String, line: String, button: B, more: More
    @Environment(\.underButtons) private var under
    init(_ title: String, _ line: String, @ViewBuilder button: () -> B, @ViewBuilder more: () -> More = { EmptyView() }) { self.title = title; self.line = line; self.button = button(); self.more = more() }
    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title2.weight(.bold)).lineLimit(1)
                    Text(line).font(.callout.monospacedDigit()).foregroundColor(Look.sub).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                button.fixedSize()   // the button keeps its size, the words beside it give way
            }
            more
        }.padding(.horizontal, 16).padding(.top, under ? 44 : 24).padding(.bottom, 12).background(Look.bg)
    }
}

/// The name over a group of rows, which folds it away.
struct Fold: View {
    let name: String, count: Int, shut: Bool, go: () -> Void
    /// What starts folded: whatever needs nothing from you.
    static let usual = "Fixed\nLive\nOff sale\nParked\nPassing\nNo tests\nPull requests"
    static func set(_ s: String) -> Set<String> { Set(s.split(separator: "\n").map(String.init)) }
    static func flip(_ name: String, in s: String) -> String { var all = set(s); if all.remove(name) == nil { all.insert(name) }; return all.sorted().joined(separator: "\n") }
    var body: some View {
        Button(action: go) {
            HStack(spacing: 8) {
                Text("\(name)  \(count)")
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).rotationEffect(.degrees(shut ? 0 : 90))
                Spacer(minLength: 0)
            }.font(.caption.weight(.semibold).monospacedDigit()).foregroundColor(Look.sub).padding(.horizontal, 8).padding(.top, 16).padding(.bottom, 4).contentShape(Rectangle())
        }.buttonStyle(.plain).help(shut ? "Show these" : "Hide these").accessibilityValue(shut ? "Hidden" : "")
    }
}

let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

func openSettings() {
    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    NSApp.activate(ignoringOtherApps: true)
}

/// One issue in the list. It watches the board itself: a lazy list keeps the old picture of a row that moves to another section.
struct IssueRow: View {
    @ObservedObject var board: Board
    @ObservedObject var prefs: Prefs
    let i: Issue, repo: String?   // repo: the one project on show, so its name is not repeated
    @Binding var picked: String?

    var body: some View {
        let r = board.record(i)
        return Button { picked = i.id } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(i.shown).lineLimit(1)
                    Text(sub(i, r)).font(.caption).foregroundColor(wrong(i, r) ? Look.bad : Look.sub).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let l = board.live[i.id] { Clock(began: l.began) }
            }
            .padding(8)
            .background(picked == i.id ? Look.raised : .clear, in: RoundedRectangle(cornerRadius: Look.corner, style: .continuous))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(i.title)
        .contextMenu {
            if [.open, .person, .failed].contains(r.stage) {
                // A stranger's words go to the model, so that one is only ever fixed from the page that shows them.
                if i.trusted { Button("Fix") { picked = i.id; board.fixOne(i, engine: prefs.engine, openPR: prefs.openPRs) } } else { Button("Read Before Fixing") { picked = i.id } }
            }
            if r.stage == .pr, board.pulls[i.id]?.canMerge == true { Button("Merge") { Task { await board.merge(i) } } }
            if [.person, .failed].contains(r.stage) { Button("Put Back in To Do") { board.putBack(i) } }
            Divider()
            Button("Open on GitHub") { NSWorkspace.shared.open(r.pr ?? i.url) }
            Button("Copy Link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString((r.pr ?? i.url).absoluteString, forType: .string) }
        }
    }

    /// The group says what stage a row is at, so only bad news gets a colour.
    func wrong(_ i: Issue, _ r: Record) -> Bool { r.stage == .failed || (r.stage == .pr && (board.pulls[i.id].map { $0.checks == .failed || $0.mergeable == "CONFLICTING" } ?? false)) }

    func sub(_ i: Issue, _ r: Record) -> String {
        let at = repo == nil ? "\(i.name) #\(i.number)" : "#\(i.number)"
        if r.stage == .working { return at }   // what it is doing is on the page beside it
        if r.stage == .pr, board.live[i.id] != nil, let l = board.logs[i.id]?.last { return "\(at), \(l)" }
        if r.stage == .ready, r.unsent == true { return "\(at), not sent yet" }   // git's own words are on its page
        if r.stage == .pr, r.held != nil || r.undo != nil { return "\(at), \(r.note)" }
        if r.stage == .pr, let s = board.pulls[i.id] { return "\(at), \(s.words.prefix(1).lowercased() + s.words.dropFirst())" }
        if !i.trusted { return "\(at), from \(i.author), not swept" }
        if i.blocked && r.stage == .open { return "\(at), waits for you" }
        return r.note.isEmpty ? at : "\(at), \(r.note)"
    }
}

struct IssueList: View {
    @ObservedObject var board: Board
    @ObservedObject var prefs: Prefs
    let filter: Filter
    let sections: [(String, [Issue])]
    @Binding var picked: String?
    @Binding var query: String
    @Binding var showSweep: Bool
    @FocusState private var searching: Bool
    @AppStorage("shutPiles") private var closed = Fold.usual
    var repo: String? { filter.repo }

    static let order: [(String, [Stage])] = [("Working", [.working, .queued]), ("Ready to look at", [.ready]), ("To do", [.open]), ("Pull requests", [.pr]), ("Parked", [.failed, .person]), ("Fixed", [.merged])]

    var body: some View {
        let count = sections.filter { $0.0 != "Fixed" }.map(\.1.count).reduce(0, +), waiting = board.waiting(in: repo).count
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(sections, id: \.0) { name, part in
                        let shut = query.isEmpty && filter != .pulls && Fold.set(closed).contains(name)
                        if filter != .pulls { Fold(name: name, count: part.count, shut: shut) { withAnimation(.easeOut(duration: 0.15)) { closed = Fold.flip(name, in: closed) } } }
                        ForEach(shut ? [] : part) { i in IssueRow(board: board, prefs: prefs, i: i, repo: repo, picked: $picked).id(i.id) }
                    }
                }.padding(.horizontal, 8).padding(.bottom, 16)
            }
            .onChange(of: picked) { p in if let p { withAnimation(.easeOut(duration: 0.15)) { scroll.scrollTo(p) } } }
        }
        .overlay {
            if board.issues.isEmpty && (board.loading || board.session == .checking) { ProgressView("Reading your issues") }
            else if sections.isEmpty && !board.loading { Text(query.isEmpty ? "Nothing here" : "No issue matches").foregroundColor(Look.sub) }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            ListHead(filter.title, line(count, waiting)) {
                if filter == .pulls { if board.mergeable > 0 { Button("Merge \(board.mergeable)") { Task { await board.mergeAll() } }.buttonStyle(MainButton()).help("Merge every pull request of Trippy's whose tests passed. " + (board.leftOutWords ?? "None is left out")) } }
                else if board.sweeping != nil { Button("Stop") { board.stop() }.buttonStyle(QuietButton()) }
                else {
                    let sweep = Button("Sweep") { showSweep = true }.disabled(waiting == 0).help("Work through every issue here")
                    if picked == nil { sweep.buttonStyle(MainButton()) } else { sweep.buttonStyle(QuietButton()) }   // an open issue has the main button
                }
            } more: {
                if board.sweeping != nil, filter != .pulls {
                    Button { picked = nil } label: { SweepBar(board: board).padding(.vertical, 4).contentShape(Rectangle()) }.buttonStyle(.plain).help("Watch the work")
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundColor(Look.sub)
                    TextField("Search", text: $query).textFieldStyle(.plain).focused($searching)
                    if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundColor(Look.sub).accessibilityLabel("Clear") }
                }.padding(.horizontal, 8).frame(height: 28).background(Look.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Look.corner, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Look.corner, style: .continuous).stroke(searching ? Look.accent : .clear))
                .background(Button("") { searching = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true))
                if let t = board.trouble { Trouble(t) { board.trouble = nil } }
            }
        }
        .background(Look.bg)
    }

    func line(_ count: Int, _ waiting: Int) -> String {
        if let t = board.resting { return t }
        let going = board.live.keys.filter { id in repo.map { id.hasPrefix($0 + "#") } ?? true }.count
        return "\(count) open" + (filter == .pulls ? (board.mergeable > 0 && board.leftOut > 0 ? ", \(board.leftOut) left out of Merge" : "") : going > 0 ? ", \(going) being fixed" : waiting > 0 ? ", \(waiting) to try" : "")
    }
}

/// Something went wrong, in words, until it is dismissed.
struct Trouble: View {
    let text: String, close: () -> Void
    init(_ t: String, close: @escaping () -> Void) { text = t; self.close = close }
    var body: some View {
        HStack(alignment: .top) {
            Text(text).font(.callout).textSelection(.enabled).lineLimit(6).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(action: close) { Image(systemName: "xmark").font(.caption.weight(.bold)) }.buttonStyle(.plain).accessibilityLabel("Dismiss")
        }.padding(12).background(Look.removed, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Every project on the account and how its tests stand, the failing ones on top.
struct TestList: View {
    @ObservedObject var board: Board
    @ObservedObject var prefs: Prefs
    @Binding var picked: String?
    @AppStorage("shutPiles") private var closed = Fold.usual

    var body: some View {
        let all = board.projects, bad = all.filter { $0.pile == .failing }.count
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(Project.Pile.allCases, id: \.self) { s in
                    let part = all.filter { $0.pile == s }, shut = Fold.set(closed).contains(s.rawValue)
                    if !part.isEmpty {
                        Fold(name: s.rawValue, count: part.count, shut: shut) { withAnimation(.easeOut(duration: 0.15)) { closed = Fold.flip(s.rawValue, in: closed) } }
                        ForEach(shut ? [] : part) { p in ProjectRow(board: board, p: p, fix: { board.fixTests(in: p.repo, width: prefs.width, openPRs: prefs.openPRs) }) { picked = $0.id }.padding(8) }
                    }
                }
            }.padding(.horizontal, 8).padding(.bottom, 16)
        }
        .overlay {
            if all.isEmpty { if board.readingBuilds { ProgressView("Reading your tests") } else { Text("No projects on GitHub yet").foregroundColor(Look.sub) } }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            ListHead("Tests", bad == 0 ? "Nothing is failing" : "\(bad) of \(all.count) projects failing") {
                if board.greening { Button("Stop") { board.stopGreen() }.buttonStyle(QuietButton()).help("Stop fixing tests") }
                else if bad > 0 { Button("Fix all tests") { board.startGreen(width: prefs.width, openPRs: prefs.openPRs) }.buttonStyle(MainButton()).help("Fix every failing test, and go on until nothing is failing") }
            } more: {
                if !board.greenNote.isEmpty, board.greening || bad > 0 { Text(board.greenNote).font(.callout).foregroundColor(Look.sub).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true) }
                if let t = board.trouble { Trouble(t) { board.trouble = nil } }
            }
        }
        .background(Look.bg)
        .task { await board.loadBuilds(olderThan: 120) }
    }
}

/// One project. The heading over it says how it stands; the row says what is failing and what is being done about it.
struct ProjectRow: View {
    @ObservedObject var board: Board
    let p: Project, fix: () -> Void, open: (Issue) -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        let i = p.red.lazy.compactMap { board.issue(for: $0) }.first, busy = board.fixing(p)
        let page = p.red.first?.url ?? p.pulls.first?.url ?? p.builds.first?.url ?? URL(string: "https://github.com/\(p.repo)")!
        HStack(spacing: 8) {
            Button { if let i { open(i) } else { openURL(page) } } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).lineLimit(1)
                    Text(p.what).font(.caption).foregroundColor(Look.sub).lineLimit(1).truncationMode(.middle)
                    if p.pile == .failing, let s = board.standing(p) { Text(s).font(.caption).foregroundColor(Look.sub).lineLimit(2).multilineTextAlignment(.leading) }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(i == nil ? "Open on GitHub" : "Open its issue")
            if busy { ProgressView().controlSize(.small).accessibilityLabel("Being fixed") }
            else if board.canFix(p) { Button("Fix", action: fix).buttonStyle(QuietButton(height: 28)).fixedSize().accessibilityLabel("Fix \(p.name)") }
        }.foregroundColor(Look.text)
        .contextMenu {
            ForEach(p.builds) { b in Button("Open \(b.name)") { openURL(b.url) } }
            ForEach(p.pulls) { r in Button("Open Pull Request #\(String(r.number))") { openURL(r.url) } }
            let again = p.builds.filter { ($0.state == .failed && !$0.again) || $0.state == .stopped }
            if !again.isEmpty { Divider(); Button("Run Again") { Task { for b in again { await board.runAgain(b) } } } }
        }
    }
}

/// Notifications, asked for only when someone turns them on.
enum Notes {
    static func ask() { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
    static func say(_ title: String, _ text: String) {
        guard UserDefaults.standard.bool(forKey: "notify"), !NSApp.isActive, Bundle.main.bundleIdentifier != nil else { return }
        let c = UNMutableNotificationContent(); c.title = title; c.body = text
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}

/// The whole sweep as one bar. It moves with the steps of the issues in hand, not only when one is finished.
struct SweepBar: View {
    @ObservedObject var board: Board
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            FillBar(board.share(t.date), Look.live)
        }.accessibilityElement(children: .ignore).accessibilityLabel("\(board.done.count) of \(board.total) done")
    }
}

/// Everything in hand at once: the steps, the clock and the code as it is written. Shown when no issue is picked.
struct LivePage: View {
    @ObservedObject var board: Board
    @Binding var picked: String?
    var body: some View {
        let going = board.going.compactMap { id in board.live[id].map { (key: id, value: $0) } }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Working on now").font(.title2.weight(.bold))
                    if board.sweeping != nil { Text(board.progress).font(.callout).foregroundColor(Look.sub).monospacedDigit() }
                }
                ForEach(going, id: \.key) { id, l in
                    if let i = board.issues.first(where: { $0.id == id }) { card(i, l) }
                }
                let over = board.done.compactMap { id in board.issues.first { $0.id == id } }
                if !over.isEmpty {
                    Text("Finished").font(.headline).padding(.top, 8)
                    VStack(alignment: .leading, spacing: 2) { ForEach(over.prefix(12)) { finished($0) } }
                }
            }
            .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
    }

    func card(_ i: Issue, _ l: Live) -> some View {
        Button { picked = i.id } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(i.shown).font(.headline).lineLimit(1)
                        Text("\(i.name) #\(String(i.number)), \(board.logs[i.id]?.last ?? "starting")").font(.callout).foregroundColor(Look.sub).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Clock(began: l.began)
                }
                StepBar(l, names: false)
                if !l.diff.isEmpty { DiffView(l.diff, last: 8).allowsHitTesting(false) }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Look.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Open this issue")
    }

    func finished(_ i: Issue) -> some View {
        let r = board.record(i)
        return Button { picked = i.id } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                StageMark(r.stage).font(.callout).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(i.shown).lineLimit(1)
                    Text(r.note.isEmpty ? r.stage.words : r.note).font(.caption).foregroundColor(Look.sub).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }.padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct Nothing: View {
    @ObservedObject var board: Board
    var filter = Filter.all
    var body: some View {
        if filter == .tests, !board.projects.isEmpty { !board.projects.contains { $0.pile == .failing } ? Blank("Nothing is failing") : board.greening ? Blank("Fixing your tests", "Trippy goes on until nothing is failing.") : Blank("Press Fix all tests", "Trippy finds out why each one fails, fixes it, and goes on until nothing is failing.") }
        else if filter == .pulls { Blank("Pick a pull request") }
        else if !board.issues.isEmpty { Blank("Pick an issue, or press Sweep", board.progress) }
        else if board.loadedAt != nil { Blank("No open issues", "Press Command N to write one.") }
        else { Blank("Trippy", board.session == .offline ? "You are offline. Your issues show up when you are back." : "") }
    }
}

struct Detail: View {
    @ObservedObject var board: Board
    @ObservedObject var prefs: Prefs
    let issue: Issue
    @State private var note = ""

    var body: some View {
        let r = board.record(issue)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(issue.shown).font(.title2.weight(.bold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        if let s = board.pulls[issue.id], r.stage == .pr { ChecksLine(s) } else { StageMark(r.stage).accessibilityHidden(true); Text(r.stage.words) }
                        if let l = board.live[issue.id] { Clock(began: l.began) }
                    }.font(.callout).foregroundColor(Look.sub)
                }
                if !r.note.isEmpty { Text(r.note).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                if let t = r.took { Text(t).font(.callout).foregroundColor(Look.sub) }
                if let s = board.pulls[issue.id], r.stage == .pr, prefs.autoMerge, s.tested, r.held == nil { Text("It is read once more and tested once more, then merges by itself.").foregroundColor(Look.sub) }
                if let l = board.live[issue.id] {
                    StepBar(l)
                    if let log = board.logs[issue.id], let now = log.last { DisclosureGroup(now) { steps(log.dropLast()) }.font(.callout) }
                }
                if let p = r.patch {
                    if !p.summary.isEmpty { Prose(p.summary) }
                    DiffView(p.diff, files: p.files)
                } else if r.stage == .pr, let d = board.diffs[issue.id] { DiffView(d) }
                else if r.stage == .working, let d = board.live[issue.id]?.diff, !d.isEmpty { DiffView(d) }
                if r.stage == .person, let t = r.again { Text("Tried again \(t.formatted(.dateTime.month(.wide).day())), or when the issue changes.").foregroundColor(Look.sub) }
                if r.patch == nil || r.stage != .ready, !issue.body.isEmpty { Prose(issue.body) }
                if !issue.trusted { Text("\(issue.author) cannot push to this repo, so a sweep skips this issue. Read it before you press Fix: its words go to the model.").font(.callout).foregroundColor(Look.wait) }
            }
            .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 24)
        }
        .safeAreaInset(edge: .top, spacing: 0) {   // what you can do about it, level with the button over the list
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { links(r); Spacer(minLength: 0); actions(r) }
                HStack(spacing: 8) { Spacer(minLength: 0); actions(r) }
            }.frame(minHeight: 32).padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 12).background(Look.bg)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if r.stage == .ready, !board.busy.contains(issue.id) {
                HStack(spacing: 8) {
                    TextField("Say what to change and it tries again", text: $note).textFieldStyle(.plain).onSubmit(tryAgain)
                    if !note.isEmpty { Button("Try Again", action: tryAgain).buttonStyle(QuietButton(height: 28)) }
                }.padding(.horizontal, 12).frame(height: 40).background(Look.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Look.corner, style: .continuous)).padding(.horizontal, 24).padding(.vertical, 12).background(Look.bg)
            }
        }
        .task(id: r.stage) { if r.stage == .pr { await board.readDiff(issue) } }
    }

    func links(_ r: Record) -> some View {
        HStack(spacing: 16) {
            Link("\(issue.name) #\(String(issue.number))", destination: issue.url)
            if let pr = r.pr { Link("Pull request", destination: pr) }
        }.font(.callout).foregroundColor(Look.accent).lineLimit(1).fixedSize()
    }

    func steps(_ log: [String].SubSequence) -> some View {
        VStack(alignment: .leading, spacing: 8) { ForEach(Array(log.enumerated()), id: \.offset) { _, s in Text(s).foregroundColor(Look.sub).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) } }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
    }

    func tryAgain() { guard !note.isEmpty else { return }; board.again(issue, note: note, engine: prefs.engine); note = "" }

    @ViewBuilder func actions(_ r: Record) -> some View { HStack(spacing: 8) { buttons(r) }.fixedSize() }
    @ViewBuilder func buttons(_ r: Record) -> some View {
        switch r.stage {
        case .ready:
            Button("Throw Away") { board.discard(issue) }.buttonStyle(QuietButton()).disabled(board.busy.contains(issue.id))
            Button(board.busy.contains(issue.id) ? "Opening" : "Open Pull Request") { Task { await board.openPR(issue, engine: prefs.engine) } }.buttonStyle(MainButton()).disabled(board.busy.contains(issue.id))
        case .pr:
            Button("Merge") { Task { await board.merge(issue) } }.buttonStyle(MainButton()).disabled(board.pulls[issue.id]?.canMerge != true)
                .help("Squash and merge, which closes the issue")
        case .working, .queued: if board.sweeping == nil { Button("Stop") { board.stop() }.buttonStyle(QuietButton()) }
        case .merged: EmptyView()
        case .open, .person, .failed:
            if let why = r.done, r.stage == .person { Button("Close Issue") { Task { await board.finish(issue, why) } }.buttonStyle(QuietButton()) }
            Button(r.stage == .open ? "Fix" : "Try It Anyway") { board.fixOne(issue, engine: prefs.engine, openPR: prefs.openPRs) }.buttonStyle(MainButton())
        }
    }
}

struct SweepSheet: View {
    @ObservedObject var board: Board
    @ObservedObject var prefs: Prefs
    let repo: String?
    let close: () -> Void
    @State private var limit = 10

    var body: some View {
        let n = board.waiting(in: repo).count, where_ = repo.map { String($0.split(separator: "/").last ?? "") } ?? "every project"
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Sweep \(where_)").font(.title2.weight(.bold))
                Text("\(n) open \(n == 1 ? "issue" : "issues"), the easy ones first.").foregroundColor(Look.sub)
            }
            VStack(alignment: .leading, spacing: 12) {
                Line("When it is fixed") { Picker("", selection: $prefs.after) { Text("Show me first").tag(Prefs.After.hold); Text("Open the pull request").tag(Prefs.After.send); Text("Merge when tests pass").tag(Prefs.After.merge) }.labelsHidden() }
                Line("Stop after") { Picker("", selection: $limit) { Text("5 fixes").tag(5); Text("10 fixes").tag(10); Text("25 fixes").tag(25); Text("All of them").tag(Int.max) }.labelsHidden() }
                DisclosureGroup("More") {
                    VStack(alignment: .leading, spacing: 12) {
                        Line("At once") { Picker("", selection: $prefs.width) { Text("1").tag(1); Text("2").tag(2); Text("3").tag(3) }.pickerStyle(.segmented).labelsHidden() }
                        if repo == nil { Line("Tests and Apple too") { Toggle("", isOn: $prefs.gather).labelsHidden().toggleStyle(.switch).controlSize(.small) } }
                        Line("Tell me when done") { Toggle("", isOn: $prefs.notify).labelsHidden().toggleStyle(.switch).controlSize(.small).onChange(of: prefs.notify) { on in if on { Notes.ask() } } }
                    }.padding(.top, 12)
                }
            }
            Text(prefs.after == .merge ? "A fix merges only when every test passes and \(prefs.reviewer) has read it. Anything doubtful waits for you." : "Nothing is merged until you press Merge.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: close).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button("Start") { board.start(.init(repo: repo, limit: limit, width: prefs.width, openPRs: prefs.openPRs), engine: prefs.engine); close() }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 440).background(Glass(.sheet)).foregroundColor(Look.text).tint(Look.accent)
    }
}

struct SettingsView: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject var board: Board
    @StateObject var setup = LocalSetup()
    @ObservedObject var keeper = Keeper.shared
    @State private var claudeKey = ""
    @State private var codexKey = ""
    @State private var other = ""
    @State private var state: String?
    @State private var keyed: Set<String> = []   // which tools have an API key saved

    /// Three short pages instead of one long one.
    enum Page: String, CaseIterable, Identifiable {
        case general = "General", model = "Model", limits = "Limits"
        var id: String { rawValue }
        var icon: String { switch self { case .general: "gearshape"; case .model: "cpu"; case .limits: "gauge.medium" } }
    }
    var only: Page?   // for the pictures
    @AppStorage("settingsPage") private var page = Page.general

    var body: some View {
        Group {
            if let only { sheet(only) }
            else { TabView(selection: $page) { ForEach(Page.allCases) { p in sheet(p).tabItem { Label(p.rawValue, systemImage: p.icon) }.tag(p) } } }
        }
        .onAppear { keyed = Set(["claude", "codex"].filter { Keychain.read($0) != nil }) }
        .task(id: "\(prefs.kind)\(prefs.ollamaModel)\(prefs.ollamaHost)") { try? await Task.sleep(nanoseconds: 400_000_000); if !Task.isCancelled { await check() } }
    }

    func sheet(_ p: Page) -> some View {
        VStack(alignment: .leading, spacing: 20) { switch p { case .general: general; case .model: who; case .limits: limits } }
            .textFieldStyle(.roundedBorder)
            .padding(24).frame(width: 480, alignment: .leading).coolGlass().foregroundColor(Look.text).tint(Look.accent)
    }

    // MARK: general

    @ViewBuilder var general: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Keep running in the background").fontWeight(.medium)
                Text("Opens at login, sits in the menu bar and takes up new issues by itself.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Toggle("Keep running in the background", isOn: Binding(get: { prefs.background }, set: { keeper.setBackground($0) })).labelsHidden().toggleStyle(.switch)
        }
        if let n = keeper.loginNote { Text(n).font(.callout).foregroundColor(Look.wait).fixedSize(horizontal: false, vertical: true) }
        AppleAccount(board: board)
        VStack(alignment: .leading, spacing: 2) {
            Text("Your rules").fontWeight(.medium)
            Text("Every fix follows them.").font(.callout).foregroundColor(Look.sub)
            TextField("White pages, never beige. No new logos.", text: $prefs.rules, axis: .vertical).lineLimit(2...6).padding(.top, 4)
        }
        Line("Appearance") { AppearancePicker().labelsHidden() }
        Line("Dock badge") { Picker("", selection: $prefs.badge) { Text("Open pull requests").tag("pulls"); Text("Open issues").tag("issues") }.labelsHidden() }
        Text("Trippy \(appVersion)").font(.caption).foregroundColor(Look.sub).textSelection(.enabled)
    }

    // MARK: model

    @ViewBuilder var who: some View {
        Picker("", selection: $prefs.kind) { Text("Claude Code").tag(EngineKind.claude); Text("Samantha (free)").tag(EngineKind.ollama); Text("Codex").tag(EngineKind.codex) }.pickerStyle(.segmented).labelsHidden()
        switch prefs.kind {
        case .ollama: local
        case .claude: cloud("claude", $claudeKey) { Picker("", selection: $prefs.claudeModel) { ForEach(EngineKind.claude.models, id: \.self) { Text(EngineKind.title($0)).tag($0) } }.labelsHidden() }
        case .codex: cloud("codex", $codexKey) { TextField("default", text: $prefs.codexModel) }
        }
        if let state, !state.isEmpty, setup.busy == nil { Label(state, systemImage: "info.circle.fill").foregroundColor(Look.wait).fixedSize(horizontal: false, vertical: true) }
    }

    // MARK: limits

    @ViewBuilder var limits: some View {
        if prefs.engine.usesPlan {
            Text("Trippy slows down near a limit, rests at it, and carries on when it resets.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
            if let u = board.usage { LimitBars(usage: u, prefs: prefs, why: true) }
            VStack(alignment: .leading, spacing: 12) {
                Line("Stop at, 5-hour") { stops($prefs.stopFive, Board.stops.five) }
                Line("Stop at, weekly") { stops($prefs.stopWeek, Board.stops.week) }
            }
        } else { Text("\(prefs.engineLabel) has no plan to run out of.").foregroundColor(Look.sub) }
        MacLimit(prefs: prefs, mac: board.mac)
    }
    func stops(_ v: Binding<Int>, _ usual: Int) -> some View {
        Picker("", selection: v) { Text("Automatic (\(usual)%)").tag(0); ForEach([50, 60, 70, 80, 90, 95], id: \.self) { Text("\($0)%").tag($0) }; Text("Use all of it").tag(100) }.labelsHidden()
    }

    // MARK: free

    @ViewBuilder var local: some View {
        let mine = Ollama(host: prefs.ollamaHost, model: "").onThisMac, full = mine ? LocalModel.noRoom() : nil
        let away = prefs.ollamaHost == Ollama.github
        Text(away ? "Runs on a free GitHub machine, a few minutes a fix. Public repos only." : "Runs on your own machine through Ollama. Free, private, and no account.").foregroundColor(Look.sub)
        VStack(spacing: 0) {
            ForEach(LocalModel.samantha) { m in
                model(m.id, m.title, "\(m.detail) \(m.size).", blocked: full != nil || (mine && LocalModel.macMemory < m.memory))
                Rectangle().fill(Look.line).frame(height: 1)
            }
            ForEach(setup.models.filter { id in !LocalModel.samantha.contains { $0.id == id } }, id: \.self) { id in
                model(id, id, "Already on that machine.", blocked: false)
                Rectangle().fill(Look.line).frame(height: 1)
            }
            HStack(spacing: 8) {
                TextField("Any other model, like llama3.2 or hf.co/you/model", text: $other)
                Button("Get") { get(other.trimmingCharacters(in: .whitespaces)); other = "" }.buttonStyle(QuietButton(height: 28)).disabled(other.isEmpty || setup.busy != nil || full != nil)
            }.padding(12)
        }
        .background(Look.surface).clipShape(RoundedRectangle(cornerRadius: Look.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Look.corner, style: .continuous).stroke(Look.line))
        if let b = setup.busy {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text(b == "ollama" ? "Installing Ollama" : "Downloading \(LocalModel.named(b)?.title ?? b)"); Spacer(); Text("\(Int(setup.share * 100))%").monospacedDigit(); Button("Stop") { setup.stop() }.buttonStyle(.link) }
                ProgressView(value: min(max(setup.share, 0), 1)).tint(Look.button)
            }
        }
        if let t = setup.trouble { Text(t).foregroundColor(Look.bad).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
        VStack(alignment: .leading, spacing: 12) {
            Line("Runs on") { Picker("", selection: Binding(get: { away }, set: { prefs.ollamaHost = $0 ? Ollama.github : Ollama.home })) { Text("My machine").tag(false); Text("GitHub").tag(true) }.labelsHidden() }
            Line("Proofread by") { Picker("", selection: $prefs.proof) { Text("Nobody").tag(""); ForEach(EngineKind.claude.models.filter { $0 != EngineKind.auto }, id: \.self) { Text("Claude \(EngineKind.title($0))").tag($0) } }.labelsHidden() }
            if !away { Line("Ollama address") { TextField("", text: $prefs.ollamaHost).onSubmit { if prefs.ollamaHost.isEmpty { prefs.ollamaHost = Ollama.home }; Task { await check() } } } }
            Line("Reads at once") { Picker("", selection: $prefs.context) { Text("About 6 files").tag(8192); Text("About 10 files").tag(16384); Text("The most, needs 32 GB").tag(32768) }.labelsHidden() }
        }
    }

    func model(_ id: String, _ title: String, _ detail: String, blocked: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: prefs.ollamaModel == id ? "largecircle.fill.circle" : "circle").foregroundColor(prefs.ollamaModel == id ? Look.accent : Look.sub)
            VStack(alignment: .leading, spacing: 4) { Text(title).fontWeight(.medium).lineLimit(1); Text(detail).font(.caption).foregroundColor(Look.sub).lineLimit(1) }
            Spacer(minLength: 0)
            if prefs.ollamaHost == Ollama.github { EmptyView() }
            else if setup.has(id) {
                Menu { Button("Remove \(title)", role: .destructive) { Task { await setup.remove(id); await check() } } } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24)
            } else {
                Button(setup.running ? "Get" : "Install") { get(id) }.buttonStyle(QuietButton(height: 28)).disabled(blocked || setup.busy != nil)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8).contentShape(Rectangle())
        .onTapGesture { prefs.ollamaModel = id }
        .accessibilityElement(children: .combine).accessibilityAddTraits(prefs.ollamaModel == id ? [.isSelected, .isButton] : .isButton)
    }

    func get(_ id: String) { setup.get(id, host: prefs.ollamaHost) { prefs.ollamaModel = id; Task { await check() } } }

    // MARK: paid

    func cloud<M: View>(_ name: String, _ key: Binding<String>, @ViewBuilder model: () -> M) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Uses the \(prefs.kind.name) sign-in on this Mac.").foregroundColor(Look.sub)
            VStack(alignment: .leading, spacing: 12) {
                Line("Model") { model() }
                if name == "claude", prefs.claudeModel == EngineKind.auto { Line("") { Text("Picks Haiku, Sonnet or Opus for each issue.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true) } }
                Line("API key") { HStack {
                    if keyed.contains(name) { Text("Saved in your Keychain"); Spacer(); Button("Remove") { Keychain.write(name, ""); keyed.remove(name) }.buttonStyle(QuietButton(height: 28)) }
                    else { SecureField("Only to pay by use", text: key); Button("Save") { Keychain.write(name, key.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)); key.wrappedValue = ""; keyed.insert(name) }.buttonStyle(QuietButton(height: 28)).disabled(key.wrappedValue.isEmpty) }
                } }
            }
        }
    }

    func check() async {
        state = await prefs.engine.missing() ?? ""   // this may start Ollama, so the list is read after it
        if prefs.kind == .ollama { await setup.look(prefs.ollamaHost) }
    }
}

/// How much of the Mac Trippy may use, and what it uses. By itself, so only this line is drawn again when the number changes.
struct MacLimit: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject var mac: MacWatch
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Line("Use of this Mac") { Picker("", selection: $prefs.share) { Text("Automatic (up to half)").tag("automatic"); Text("As little as it can").tag("little"); Text("All it needs").tag("all") }.labelsHidden().onChange(of: prefs.share) { mac.pick($0) } }
            if let w = mac.words { Line("") { Text(w).font(.callout.monospacedDigit()).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true) } }
        }
    }
}

/// A setting: its name in one column, its control filling the other, so every control in a window starts at the same edge.
struct Line<V: View>: View {
    let name: String, control: V
    init(_ name: String, @ViewBuilder _ control: () -> V) { self.name = name; self.control = control() }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(name).frame(width: 128, alignment: .leading).accessibilityHidden(name.isEmpty)
            control.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension View {
    /// Glass alone takes the desktop's colour, which is brown on some, so it gets the app's own cool grey over it.
    func coolGlass() -> some View { background(Look.surface.opacity(0.7)).background(Glass(.sidebar)) }
}

/// The blur behind sidebars, sheets and settings. macOS makes it solid by itself when Reduce Transparency is on.
struct Glass: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    init(_ m: NSVisualEffectView.Material) { material = m }
    func makeNSView(context: Context) -> NSVisualEffectView { let v = NSVisualEffectView(); v.material = material; v.blendingMode = .behindWindow; v.state = .followsWindowActiveState; return v }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

extension Tally.Pile {
    var filter: Filter { switch self { case .issues: .all; case .pulls: .pulls; case .tests: .tests; case .apps: .apps } }
}
