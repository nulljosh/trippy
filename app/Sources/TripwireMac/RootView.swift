import SwiftUI
import UserNotifications
import TripwireCore
import TripwireStore

/// What the list shows: everything, one pile across every project, or one project.
enum Filter: Hashable {
    case all, look, pulls, tests, apps, repo(String)
    var repo: String? { if case .repo(let r) = self { return r }; return nil }
    var title: String {
        switch self {
        case .all: "All issues"
        case .look: "To look at"
        case .pulls: "Pull requests"
        case .tests: "Tests"
        case .apps: "App Store"
        case .repo(let r): String(r.split(separator: "/").last ?? "")
        }
    }
    @MainActor func issues(_ b: Board) -> [Issue] {
        switch self {
        case .all: b.issues
        case .look: b.issues.filter { b.stage($0) == .ready }
        case .pulls: b.issues.filter { b.stage($0) == .pr }
        case .tests, .apps: []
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
    @AppStorage("closedPiles") private var closed = "Parked"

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
            Sidebar(board: board, prefs: prefs, filter: $filter).frame(width: 216)
            Rectangle().fill(Look.line).frame(width: 1)
            Group {
                if filter == .tests { TestList(board: board, prefs: prefs, picked: $picked) }
                else if filter == .apps { AppsList(board: board, prefs: prefs, app: $app, picked: $picked) }
                else { IssueList(board: board, prefs: prefs, filter: filter, sections: sections, picked: $picked, query: $query, showSweep: $showSweep) }
            }.frame(minWidth: 352, maxWidth: 380).layoutPriority(1)
            Rectangle().fill(Look.line).frame(width: 1)
            Group {
                if let i = board.issues.first(where: { $0.id == picked }) { Detail(board: board, prefs: prefs, issue: i).id(i.id) }
                else if filter == .apps, let a = board.apps.first(where: { $0.id == app }) ?? board.apps.first(where: { $0.stage == .rejected }) {
                    StorePage(board: board, app: a, engine: prefs.engine, fix: { a in Task { picked = await prefs.fix([a], on: board) } }, open: { picked = $0.id }).id(a.id)
                }
                else if !board.live.isEmpty || board.sweeping != nil { LivePage(board: board, picked: $picked) }
                else { Nothing(board: board) }
            }.frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity).background(Look.bg)
        }
        .foregroundColor(Look.text).tint(Look.accent)
        .ignoresSafeArea(edges: .top)
        .sheet(isPresented: $showSweep) { SweepSheet(board: board, prefs: prefs, repo: filter.repo) { showSweep = false } }
        .sheet(isPresented: $showNew) { NewIssue(board: board, repo: filter.repo) { i in showNew = false; if let i { picked = i.id } }.frame(width: 480) }
        .overlay { if board.session == .out { SignInPage(board: board) } }
        .background(WindowFinder(window: $window))
        .onAppear { listen(); Keeper.shared.openWindow = openWindow }
        .onDisappear { if let keys { NSEvent.removeMonitor(keys) }; keys = nil }
        .onChange(of: board.sweeping) { s in if s != nil { picked = nil } }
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
        let shut = query.isEmpty ? IssueList.set(closed) : []
        let ids = sections.filter { !shut.contains($0.0) }.flatMap(\.1).map(\.id)
        guard !ids.isEmpty else { return }
        guard let at = ids.firstIndex(where: { $0 == picked }) else { picked = by > 0 ? ids.first : ids.last; return }
        picked = ids[min(max(at + by, 0), ids.count - 1)]
    }
}

/// Finds the window this view is in, so keys pressed in Settings are left alone.
struct WindowFinder: NSViewRepresentable {
    @Binding var window: NSWindow?
    func makeNSView(context: Context) -> NSView { let v = NSView(); DispatchQueue.main.async { window = v.window; Keeper.shared.window = v.window; if Keeper.shared.startHidden { Keeper.shared.startHidden = false; v.window?.close() } }; return v }
    func updateNSView(_ v: NSView, context: Context) { if window !== v.window { DispatchQueue.main.async { window = v.window } } }
}

struct Sidebar: View {
    @ObservedObject var board: Board
    @ObservedObject var prefs: Prefs
    @Binding var filter: Filter

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 44)  // the window buttons
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    row(.all, icon: "smallcircle.filled.circle", Look.live, count: board.issues.filter { board.stage($0) != .merged }.count).keyboardShortcut("1")
                    row(.look, icon: "eye", Look.accent).keyboardShortcut("2")
                    row(.pulls, icon: "arrow.triangle.pull", Look.live).keyboardShortcut("3")
                    row(.tests, icon: "checkmark.seal", board.red.isEmpty ? Look.live : Look.bad, count: board.red.count).keyboardShortcut("4")
                    row(.apps, icon: "bag", board.turned.isEmpty ? Look.live : Look.bad, count: board.turned.count).keyboardShortcut("5")
                    let shares = board.shares, hands = board.hands, repos = board.repos, rest = repos.filter { r in !hands.contains { $0.repo == r.repo } }
                    if !hands.isEmpty {
                        head("Working on now", Look.wait)
                        ForEach(hands, id: \.repo) { h in row(.repo(h.repo), icon: nil, Look.sub, count: repos.first { $0.repo == h.repo }?.count ?? h.work.count, share: shares[h.repo] ?? 0, work: h.work) }
                    }
                    if !rest.isEmpty { head("Projects", Look.sub) }
                    ForEach(rest, id: \.repo) { r in row(.repo(r.repo), icon: nil, Look.sub, count: r.count, share: shares[r.repo] ?? 0) }
                }.padding(.horizontal, 8).padding(.bottom, 8).animation(.easeOut(duration: 0.2), value: board.hands.map(\.repo))
            }
            Rectangle().fill(Look.line).frame(height: 1)
            Button { openSettings() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape").foregroundColor(Look.sub).frame(width: 18)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(prefs.engineLabel).font(.callout.weight(.medium)).lineLimit(1)
                        Text(board.me.map { "Signed in as \($0.login)" } ?? (board.session == .offline ? "Offline" : "Signing in")).font(.caption).foregroundColor(Look.sub).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal, 16).padding(.vertical, 12).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Settings, Trippy \(appVersion)")
        }.background(Glass(.sidebar))
    }

    func head(_ s: String, _ tint: Color) -> some View {
        Text(s).font(.caption.weight(.semibold)).foregroundColor(tint).padding(.horizontal, 8).padding(.top, 16).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
    }

    func row(_ f: Filter, icon: String?, _ tint: Color, count: Int? = nil, share: Double = 0, work: [Live] = []) -> some View {
        let n = count ?? f.issues(board).count
        return Button { filter = f } label: {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).foregroundColor(tint).frame(width: 18) } else if work.isEmpty { Pie(share).frame(width: 18) } else { BusyPie(share, work).frame(width: 18) }
                Text(f.title).fontWeight(filter == f || !work.isEmpty ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 4)
                if !work.isEmpty { Text("\(work.count) of \(max(n, work.count))").font(.caption.weight(.medium).monospacedDigit()).foregroundColor(Look.wait).fixedSize() }
                else if n > 0 { Text("\(n)").font(.caption.monospacedDigit()).foregroundColor(Look.sub) }
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(filter == f ? Look.raised : .clear, in: RoundedRectangle(cornerRadius: Look.corner, style: .continuous))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(icon == nil ? "\(Int((share * 100).rounded()))% has a fix" + (work.isEmpty ? "" : ", \(work.count) being fixed now") : "")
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
                StageMark(r.stage).font(.callout).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(i.title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(sub(i, r)).font(.caption).foregroundColor(Look.sub).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let l = board.live[i.id] { Clock(began: l.began) }
                else if i.updated > .distantPast { Text(i.updated.ago).font(.caption.monospacedDigit()).foregroundColor(Look.sub) }
            }
            .padding(8)
            .background(picked == i.id ? Look.raised : .clear, in: RoundedRectangle(cornerRadius: Look.corner, style: .continuous))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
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

    func sub(_ i: Issue, _ r: Record) -> String {
        let at = repo == nil ? "\(i.name) #\(i.number)" : "#\(i.number)"
        if r.stage == .working, let l = board.logs[i.id]?.last { return "\(at), \(l)" }
        if r.stage == .pr, board.live[i.id] != nil, let l = board.logs[i.id]?.last { return "\(at), \(l)" }
        if r.stage == .pr, r.held != nil { return "\(at), \(r.note)" }
        if r.stage == .pr, let s = board.pulls[i.id] { return "\(at), \(s.words.prefix(1).lowercased() + s.words.dropFirst())" }
        if !i.trusted { return "\(at), from \(i.author), not swept" }
        if i.blocked && r.stage == .open { return "\(at), labelled \(i.labels.joined(separator: ", "))" }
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
    @AppStorage("closedPiles") private var closed = "Parked"
    static func set(_ s: String) -> Set<String> { Set(s.split(separator: "\n").map(String.init)) }
    var repo: String? { filter.repo }

    static let order: [(String, [Stage])] = [("Working", [.working, .queued]), ("Ready to look at", [.ready]), ("Pull requests", [.pr]), ("Fixed", [.merged]),
                                             ("To do", [.open]), ("Did not work", [.failed]), ("Parked", [.person])]

    var body: some View {
        let count = sections.filter { $0.0 != "Fixed" }.map(\.1.count).reduce(0, +), waiting = board.waiting(in: repo).count
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(sections, id: \.0) { name, part in
                            let shut = query.isEmpty && name != "Working" && Self.set(closed).contains(name)
                            Button { if name == "Working" { picked = nil } else { fold(name) } } label: {
                                HStack(spacing: 8) {
                                    Text("\(name)  \(part.count)")
                                    if name == "Working" { Spacer(minLength: 0); Text("Watch").foregroundColor(Look.accent) }
                                    else { Image(systemName: shut ? "chevron.right" : "chevron.down").font(.caption2.weight(.semibold)); Spacer(minLength: 0) }
                                }.font(.caption.weight(.semibold).monospacedDigit()).foregroundColor(Look.sub).padding(.horizontal, 8).padding(.top, 16).padding(.bottom, 4).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(name == "Working" ? "Watch the work" : shut ? "Show these" : "Hide these").accessibilityValue(shut ? "Hidden" : "")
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
                VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(filter.title).font(.title2.weight(.bold)).lineLimit(1)
                    ViewThatFits(in: .horizontal) { Text("\(count) open, \(waiting) to try"); Text("\(count) open") }.font(.callout.monospacedDigit()).foregroundColor(Look.sub).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Group {
                Button { Task { await board.refresh(all: true) } } label: { Image(systemName: "arrow.clockwise").frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundColor(Look.sub).opacity(board.loading ? 0.3 : 1).disabled(board.loading).help("Refresh").accessibilityLabel("Refresh")
                if board.mergeable > 0 { Button("Merge \(board.mergeable)") { Task { await board.mergeAll() } }.buttonStyle(QuietButton()).help("Merge every pull request whose checks passed") }
                if board.sweeping != nil { Button("Stop") { board.stop() }.buttonStyle(QuietButton()) }
                else { Button("Sweep") { showSweep = true }.buttonStyle(MainButton()).disabled(waiting == 0).help("Work through every issue here") }
                }.fixedSize()   // the buttons keep their size, the words beside them give way
            }.padding(.horizontal, 16).padding(.top, 24).padding(.bottom, 12)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(Look.sub)
                TextField("Search issues", text: $query).textFieldStyle(.plain).focused($searching)
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundColor(Look.sub).accessibilityLabel("Clear") }
            }.padding(.horizontal, 8).frame(height: 32).overlay(RoundedRectangle(cornerRadius: Look.corner, style: .continuous).stroke(searching ? Look.accent : Look.line))
            .background(Button("") { searching = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true))
            .padding(.horizontal, 16).padding(.bottom, 12)

            if let t = board.trouble {
                HStack(alignment: .top) {
                    Text(t).font(.callout).textSelection(.enabled).lineLimit(6).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button { board.trouble = nil } label: { Image(systemName: "xmark").font(.caption.weight(.bold)) }.buttonStyle(.plain).accessibilityLabel("Dismiss")
                }.padding(12).background(Look.removed, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(.horizontal, 16).padding(.bottom, 12)
            }
            if !board.progress.isEmpty {
                Button { if board.sweeping != nil { picked = nil } } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(board.progress).font(.callout.monospacedDigit()).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            if board.sweeping != nil { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundColor(Look.sub) }
                        }
                        if board.sweeping != nil { SweepBar(board: board) }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(board.sweeping != nil ? "Watch the work" : "").padding(.horizontal, 16).padding(.bottom, 12)
            }
            Rectangle().fill(Look.line).frame(height: 1)
                }.background(.bar)
            }
            .background(Look.bg.opacity(0.7)).background(Glass(.sidebar))
    }

    func fold(_ name: String) {
        var s = Self.set(closed); if s.remove(name) == nil { s.insert(name) }
        withAnimation(.easeOut(duration: 0.15)) { closed = s.sorted().joined(separator: "\n") }
    }
}

/// The tests on every project's main branch, the red ones on top.
struct TestList: View {
    @ObservedObject var board: Board
    @ObservedObject var prefs: Prefs
    @Binding var picked: String?

    var body: some View {
        let fixable = board.red.filter { b in board.issue(for: b).map { [.open, .person, .failed].contains(board.stage($0)) } ?? true }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(Build.State.allCases, id: \.self) { s in
                    let part = board.builds.filter { $0.state == s }
                    if !part.isEmpty {
                        Text("\(s.words)  \(part.count)").font(.caption.weight(.semibold).monospacedDigit()).foregroundColor(Look.sub).padding(.horizontal, 8).padding(.top, 16).padding(.bottom, 4)
                        ForEach(part) { b in BuildRow(board: board, b, fix: { Task { await fix([b], show: true) } }, open: { picked = $0.id }).padding(8) }
                    }
                }
            }.padding(.horizontal, 8).padding(.bottom, 16)
        }
        .overlay {
            if board.builds.isEmpty { if board.readingBuilds { ProgressView("Reading your tests") } else { Text("No project runs tests on GitHub yet").foregroundColor(Look.sub) } }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tests").font(.title2.weight(.bold))
                        Text(board.red.isEmpty ? "Nothing is failing" : "\(board.red.count) failing, \(board.builds.filter { $0.state == .passed }.count) passing").font(.callout.monospacedDigit()).foregroundColor(Look.sub).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Group {
                        Button { Task { await board.loadBuilds() } } label: { Image(systemName: "arrow.clockwise").frame(width: 28, height: 28).contentShape(Rectangle()) }
                            .buttonStyle(.plain).foregroundColor(Look.sub).opacity(board.readingBuilds ? 0.3 : 1).disabled(board.readingBuilds).help("Refresh").accessibilityLabel("Refresh")
                        if !fixable.isEmpty { Button("Fix \(fixable.count)") { Task { await fix(fixable, show: false) } }.buttonStyle(MainButton()).help("Fix everything that is failing") }
                    }.fixedSize()
                }.padding(.horizontal, 16).padding(.top, 24).padding(.bottom, 12)
                if let t = board.trouble { Text(t).font(.callout).textSelection(.enabled).lineLimit(6).frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Look.removed, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(.horizontal, 16).padding(.bottom, 12) }
                Rectangle().fill(Look.line).frame(height: 1)
            }.background(.bar)
        }
        .background(Look.bg.opacity(0.7)).background(Glass(.sidebar))
        .task { await board.loadBuilds(olderThan: 120) }
    }

    /// During a sweep they join the line, so no more fixes run at once than Settings allows.
    func fix(_ all: [Build], show: Bool) async {
        var ids: Set<String> = []
        for b in all { if let i = await board.report(b) { ids.insert(i.id); if board.stage(i) != .open { board.putBack(i) }; if show { picked = i.id } } }
        if !ids.isEmpty { board.start(.init(repo: nil, only: ids, width: prefs.width, openPRs: prefs.openPRs), engine: prefs.engine) }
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
                VStack(alignment: .leading, spacing: 8) {
                    Text(board.sweeping == nil ? "Working" : "Sweeping").font(.title2.weight(.bold))
                    if board.sweeping != nil { Text(board.progress).foregroundColor(Look.sub).monospacedDigit(); if board.total > 0 { SweepBar(board: board) } }
                }
                ForEach(going, id: \.key) { id, l in
                    if let i = board.issues.first(where: { $0.id == id }) { card(i, l) }
                }
                let over = board.done.compactMap { id in board.issues.first { $0.id == id } }
                if !over.isEmpty {
                    Text("Finished  \(over.count)").font(.headline.monospacedDigit()).padding(.top, 8)
                    VStack(alignment: .leading, spacing: 2) { ForEach(over) { finished($0) } }
                }
            }
            .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            .padding(24).padding(.top, 12)
        }
    }

    func card(_ i: Issue, _ l: Live) -> some View {
        Button { picked = i.id } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(i.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                        Text("\(i.name) #\(String(i.number))").font(.callout).foregroundColor(Look.sub)
                    }
                    Spacer(minLength: 8)
                    Clock(began: l.began)
                }
                StepBar(l)
                Text(board.logs[i.id]?.last ?? "Starting").font(.callout).lineLimit(2).multilineTextAlignment(.leading)
                if !l.diff.isEmpty { DiffView(l.diff, last: 14).allowsHitTesting(false) }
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
                    Text(i.title).lineLimit(1)
                    Text(r.note.isEmpty ? r.stage.words : r.note).font(.caption).foregroundColor(Look.sub).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }.padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct Nothing: View {
    @ObservedObject var board: Board
    var body: some View {
        if !board.issues.isEmpty { Blank("Pick an issue, or press Sweep", "Sweep sorts the issues, fixes the ones code can settle, and opens a pull request for each.") }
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
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Link("\(issue.repo) #\(String(issue.number))", destination: issue.url).font(.callout).foregroundColor(Look.accent)
                        Text(issue.title).font(.title2.weight(.bold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            StagePill(r.stage)
                            if let l = board.live[issue.id] { Clock(began: l.began) }
                            else if let s = r.seconds { Text("took \(max(1, Int((s / 60).rounded()))) min").foregroundColor(Look.sub) }
                        }.font(.callout)
                        if !issue.labels.isEmpty { Labels(issue.labels) }
                    }
                    if !r.note.isEmpty { Text(r.note).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                    if let s = board.pulls[issue.id], r.stage == .pr {
                        ChecksLine(s)
                        if prefs.autoMerge, s.tested, r.held == nil { Text("It is read once more, then merges by itself.").foregroundColor(Look.sub) }
                    }
                    if let p = r.patch {
                        if !p.summary.isEmpty { Prose(p.summary) }
                        DiffView(p.diff, files: p.files)
                    } else if r.stage == .pr, let d = board.diffs[issue.id] { DiffView(d) }
                    if r.stage == .person, let t = r.again { Text("Tried again \(t.formatted(.dateTime.month(.wide).day())), or when the issue changes.").foregroundColor(Look.sub) }
                    if let l = board.live[issue.id] { StepBar(l).padding(.vertical, 4) }
                    if r.stage == .working, let l = board.logs[issue.id], !l.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(l.enumerated()), id: \.offset) { n, s in
                                let now = n == l.count - 1
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: now ? "circle.dotted" : "checkmark").font(.caption.weight(.semibold)).foregroundColor(now ? Look.wait : Look.live).frame(width: 14)
                                    Text(s).foregroundColor(now ? Look.text : Look.sub).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                }.font(.callout).accessibilityElement(children: .combine).accessibilityLabel(now ? "Now: \(s)" : "Done: \(s)")
                            }
                        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Look.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if r.stage == .working, let d = board.live[issue.id]?.diff, !d.isEmpty { Text("The change so far").font(.headline).padding(.top, 8); DiffView(d) }
                    if r.patch == nil || r.stage != .ready {
                        if !issue.body.isEmpty { Text("The issue").font(.headline).padding(.top, 8); Prose(issue.body) }
                    }
                    if !issue.trusted { Text("\(issue.author) cannot push to this repo, so a sweep skips this issue. Read it before you press Fix: its words go to the model.").font(.callout).foregroundColor(Look.wait) }
                }
                .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
                .padding(24).padding(.top, 12)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
              VStack(spacing: 0) {
            if r.stage == .ready, !board.busy.contains(issue.id) {
                HStack(spacing: 8) {
                    TextField("Say what to change and it tries again", text: $note).textFieldStyle(.plain).onSubmit(tryAgain)
                    if !note.isEmpty { Button("Try Again", action: tryAgain).buttonStyle(QuietButton(height: 28)) }
                }.padding(.horizontal, 12).frame(height: 40).overlay(RoundedRectangle(cornerRadius: Look.corner, style: .continuous).strokeBorder(Look.line)).padding(.horizontal, 24).padding(.top, 12)
            }
            ViewThatFits(in: .horizontal) {   // in a small window the GitHub button gives way first, its link is at the top of the page too
                HStack(spacing: 8) { github(r); actions(r) }
                HStack(spacing: 8) { actions(r) }
            }.padding(.horizontal, 24).padding(.vertical, 12)
              }.floatingBar()
            }
        }
        .task(id: r.stage) { if r.stage == .pr { await board.readDiff(issue) } }
    }

    func tryAgain() { guard !note.isEmpty else { return }; board.again(issue, note: note, engine: prefs.engine); note = "" }

    func github(_ r: Record) -> some View { Button("Open on GitHub") { NSWorkspace.shared.open(r.pr ?? issue.url) }.buttonStyle(QuietButton()).lineLimit(1) }
    @ViewBuilder func actions(_ r: Record) -> some View {
        Spacer(minLength: 0)
        switch r.stage {
        case .ready:
            Button("Throw Away") { board.discard(issue) }.buttonStyle(QuietButton()).disabled(board.busy.contains(issue.id))
            Button(board.busy.contains(issue.id) ? "Opening" : "Open Pull Request") { Task { await board.openPR(issue, engine: prefs.engine) } }.buttonStyle(MainButton()).disabled(board.busy.contains(issue.id))
        case .pr:
            Button("Merge") { Task { await board.merge(issue) } }.buttonStyle(MainButton()).disabled(board.pulls[issue.id]?.canMerge != true)
                .help("Squash and merge, which closes the issue")
        case .working, .queued: Button("Stop") { board.stop() }.buttonStyle(QuietButton())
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
                Text("\(n) open \(n == 1 ? "issue" : "issues"). Trippy starts with the easy ones and makes the small decisions itself. What it cannot do from the code is parked with the reason, and tried again later.").foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 12) {
                Line("Stop after") { Picker("", selection: $limit) { Text("5 fixes").tag(5); Text("10 fixes").tag(10); Text("25 fixes").tag(25); Text("All of them").tag(Int.max) }.labelsHidden() }
                Line("At once") { Picker("", selection: $prefs.width) { Text("1").tag(1); Text("2").tag(2); Text("3").tag(3) }.pickerStyle(.segmented).labelsHidden() }
                Line("When a fix is ready") { Picker("", selection: $prefs.after) { Text("Show me first").tag(Prefs.After.hold); Text("Open the pull request").tag(Prefs.After.send); Text("Merge when tests pass").tag(Prefs.After.merge) }.labelsHidden() }
                if repo == nil { Line("Also red tests and rejections") { Toggle("", isOn: $prefs.gather).labelsHidden().toggleStyle(.switch).controlSize(.small) } }
                Line("Tell me when done") { Toggle("", isOn: $prefs.notify).labelsHidden().toggleStyle(.switch).controlSize(.small).onChange(of: prefs.notify) { on in if on { Notes.ask() } } }
                Line("Written by") { Text(prefs.engineLabel).fontWeight(.medium) }
            }
            Text((prefs.kind == .ollama ? "Samantha runs on \(prefs.ollamaHost == Ollama.github ? "a free GitHub machine" : "your own machine"), so this costs nothing. Small models miss things." : "Each fix uses your own \(prefs.kind.name) plan.")
                 + (prefs.after == .merge ? " A fix merges only when every test passes and \(prefs.reviewer) has read it. Anything doubtful waits for you." : " Nothing is merged until you press Merge.")).font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("", selection: $prefs.kind) { Text("Claude Code").tag(EngineKind.claude); Text("Samantha (free)").tag(EngineKind.ollama); Text("Codex").tag(EngineKind.codex) }.pickerStyle(.segmented).labelsHidden()
            switch prefs.kind {
            case .ollama: local
            case .claude: cloud("claude", $claudeKey) { Picker("", selection: $prefs.claudeModel) { ForEach(EngineKind.claude.models, id: \.self) { Text(EngineKind.title($0)).tag($0) } }.labelsHidden() }
            case .codex: cloud("codex", $codexKey) { TextField("default", text: $prefs.codexModel) }
            }
            if let state, setup.busy == nil {
                Label(state.isEmpty ? "Ready" : state, systemImage: state.isEmpty ? "checkmark.circle.fill" : "info.circle.fill")
                    .foregroundColor(state.isEmpty ? Look.live : Look.wait).fixedSize(horizontal: false, vertical: true)
            }
            if prefs.engine.usesPlan { limits }
            Rectangle().fill(Look.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 12) {
                Line("Dock badge") { Picker("", selection: $prefs.badge) { Text("Open pull requests").tag("pulls"); Text("Open issues").tag("issues") }.labelsHidden() }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Your rules").fontWeight(.medium)
                Text("For every project. Trippy follows them when it writes, and holds a fix that breaks one.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
                TextField("White pages, never beige. No new logos.", text: $prefs.rules, axis: .vertical).lineLimit(2...6).textFieldStyle(.roundedBorder).padding(.top, 4)
            }
            AppleAccount(board: board)
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep running in the background").fontWeight(.medium)
                    Text("Trippy opens at login, sits in the menu bar and takes up new issues by itself. Close the window and it carries on.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Toggle("Keep running in the background", isOn: Binding(get: { prefs.background }, set: { keeper.setBackground($0) })).labelsHidden().toggleStyle(.switch)
            }
            if let n = keeper.loginNote { Text(n).font(.callout).foregroundColor(Look.wait).fixedSize(horizontal: false, vertical: true) }
            Text("Trippy \(appVersion)").font(.caption).foregroundColor(Look.sub).textSelection(.enabled)
        }
        .textFieldStyle(.roundedBorder)
        .padding(24).frame(width: 480).background(Glass(.sidebar)).foregroundColor(Look.text).tint(Look.accent)
        .onAppear { keyed = Set(["claude", "codex"].filter { Keychain.read($0) != nil }) }
        .task(id: "\(prefs.kind)\(prefs.ollamaModel)\(prefs.ollamaHost)") { try? await Task.sleep(nanoseconds: 400_000_000); if !Task.isCancelled { await check() } }
    }

    // MARK: limits

    @ViewBuilder var limits: some View {
        Rectangle().fill(Look.line).frame(height: 1)
        VStack(alignment: .leading, spacing: 2) {
            Text("Plan limits").fontWeight(.medium)
            Text("Near a limit Trippy does one fix at a time. At the limit it rests, and carries on when it resets.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
        }
        if let u = board.usage { LimitBars(usage: u, prefs: prefs) }
        VStack(alignment: .leading, spacing: 12) {
            Line("Stop at, 5-hour") { stops($prefs.stopFive, Board.stops.five) }
            Line("Stop at, weekly") { stops($prefs.stopWeek, Board.stops.week) }
        }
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
            Text("Uses the \(prefs.kind.name) sign-in already on this Mac. Add a key only if you would rather pay by use.").foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 12) {
                Line("Model") { model() }
                if name == "claude", prefs.claudeModel == EngineKind.auto { Line("") { Text("Sonnet reads each issue and sends it to Haiku, Sonnet or Opus 5.6. If a smaller one gets stuck, Opus takes over.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true) } }
                Line("API key") { HStack {
                    if keyed.contains(name) { Text("Saved in your Keychain"); Spacer(); Button("Remove") { Keychain.write(name, ""); keyed.remove(name) }.buttonStyle(QuietButton(height: 28)) }
                    else { SecureField("Optional", text: key); Button("Save") { Keychain.write(name, key.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)); key.wrappedValue = ""; keyed.insert(name) }.buttonStyle(QuietButton(height: 28)).disabled(key.wrappedValue.isEmpty) }
                } }
            }
        }
    }

    func check() async {
        state = await prefs.engine.missing() ?? ""   // this may start Ollama, so the list is read after it
        if prefs.kind == .ollama { await setup.look(prefs.ollamaHost) }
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

/// The blur behind sidebars, sheets and settings. macOS makes it solid by itself when Reduce Transparency is on.
struct Glass: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    init(_ m: NSVisualEffectView.Material) { material = m }
    func makeNSView(context: Context) -> NSVisualEffectView { let v = NSVisualEffectView(); v.material = material; v.blendingMode = .behindWindow; v.state = .followsWindowActiveState; return v }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}
