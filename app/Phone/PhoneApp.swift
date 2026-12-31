import SwiftUI
import TripwireCore

// The iPhone has no git and no Claude Code, so it hands issues to the fixer in GitHub Actions (fix.yml),
// then shows the pull requests that come back and merges them.
@main struct TripwirePhone: App {
    @StateObject private var board: Board
    let demo = UserDefaults.standard.bool(forKey: "demo")
    @State private var tour: Board?

    init() {
        let b = UserDefaults.standard.bool(forKey: "demo") ? Board.sample() : Board()
        if UserDefaults.standard.bool(forKey: "demoSignIn") { b.session = .out }
        _board = StateObject(wrappedValue: b)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let tour { Home(board: tour) { self.tour = nil } }
                else if board.session == .out { SignInPage(board: board, tour: { tour = .sample() }) } else { Home(board: board) { board.signOut() } }
            }
            .tint(Look.accent)
            .onAppear { Appearance.saved().apply() }
            .task { guard !demo else { return }; board.tokens = KeychainStore(); await board.refresh(); await board.keepFresh() }
        }
    }
}

struct Home: View {
    @ObservedObject var board: Board
    let signOut: () -> Void
    @State private var query = ""
    @State private var app: String? = UserDefaults.standard.string(forKey: "app")
    @State private var signing = false
    @AppStorage("loopAsked") private var running = false   // what this phone asked the Mac last
    @State private var asking = false
    @State private var picked: String? = UserDefaults.standard.string(forKey: "open")
    @AppStorage("fixer") private var fixer = ""
    @AppStorage("onGitHub") private var onGitHub = false
    @State private var settings = false

    @State private var page: String? = UserDefaults.standard.string(forKey: "pile") ?? "Issues"   // the picture test opens a page by name
    var repo: String? { page.flatMap { $0.hasPrefix("repo:") ? String($0.dropFirst(5)) : nil } }
    var pile: String { repo == nil ? page ?? "Issues" : "Issues" }
    @State private var writing = false
    static let pages = [("Issues", "smallcircle.filled.circle"), ("Pull requests", "arrow.triangle.pull"), ("Tests", "checkmark.seal"), ("App Store", "bag"), ("Progress", "chart.xyaxis.line"), ("Money", "dollarsign.circle"), ("Launch", "megaphone")]
    static let tests = "Tests"
    /// The iPhone's tabs: the four pages opened most. More is the sidebar, with the rest.
    static let tabs = [("Issues", "smallcircle.filled.circle"), ("Tests", "checkmark.seal"), ("Progress", "chart.xyaxis.line"), ("Money", "dollarsign.circle")]
    @Environment(\.horizontalSizeClass) private var width
    static let order: [(String, [Stage])] = [("Working", [.working, .queued]), ("Ready to look at", [.ready]), ("Pull requests", [.pr]), ("Fixed", [.merged]),
                                             ("To do", [.open, .failed, .person])]
    var target: String { fixer.isEmpty ? "\(board.me?.login ?? "you")/trippy" : fixer }

    /// The Mac has your Claude or Codex sign-in. GitHub Actions works with the Mac off, with the fixer repo's own keys.
    func fix(_ i: Issue) async { if onGitHub { await board.dispatch(i, fixer: target) } else { await board.askMac(i) } }

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            sidebar.navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 280)
        } content: {
            Group {
                if page == "Progress" {
                    ProgressPage(tallies: board.tallies, left: board.left) { page = $0 == .issues ? "Issues" : $0 == .pulls ? "Pull requests" : $0 == .tests ? "Tests" : "App Store" }
                        .background(Look.bg).navigationTitle("Progress").navigationBarTitleDisplayMode(.inline)
                        .task { await board.tally(olderThan: 60) }
                } else if page == "App Store" { PhoneStore(board: board, picked: $app, signing: $signing).bottomBar { if !board.apps.isEmpty { bar } } }
                else if page == "Money" { MoneyPage(sample: board.isSample, board: board).background(Look.bg).navigationTitle("Money").navigationBarTitleDisplayMode(.inline) }
                else if page == "Launch" { LaunchPage(board: board).background(Look.bg).navigationTitle("Launch").navigationBarTitleDisplayMode(.inline) }
                else if page == nil { sidebar }   // More: the sidebar, with the pages that are not tabs
                else { list }
            }
            // On this column, not the whole split view: a page's own buttons then sit above the tabs, and an open issue has none over its Merge.
            .safeAreaInset(edge: .bottom, spacing: 0) { if width == .compact, query.isEmpty { tabBar } }
            .navigationSplitViewColumnWidth(min: 320, ideal: 380, max: 440)
        } detail: {
            if page == "App Store", picked == nil, let a = board.apps.first(where: { $0.id == app }) { PhoneApp(board: board, app: a, open: { picked = $0.id }) { await fix($0) }.id(a.id) }
            else if let i = board.issues.first(where: { $0.id == picked }) { PhoneDetail(board: board, issue: i) { await fix(i) }.id(i.id) }
            else { Blank(board.issues.isEmpty ? "Trippy" : "Pick an issue").frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.bg) }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: board.issues) { l in if let picked, !l.contains(where: { $0.id == picked }) { self.picked = nil }; tellWatch(l) }  // closed somewhere else
        .onAppear { tellWatch(board.issues) }
        .sheet(isPresented: $writing) { ScrollView { NewIssue(board: board, repo: repo) { i in writing = false; if let i { picked = i.id } } }.background(Look.bg) }
        .sheet(isPresented: $settings) { setup }
        .sheet(isPresented: $signing, onDismiss: { Task { await board.loadApps() } }) { AppleSignIn { signing = false } }
        .onChange(of: page) { _ in picked = nil; app = nil }
        .onChange(of: app) { _ in picked = nil }
        .task { if UserDefaults.standard.bool(forKey: "film") { await film() } }
    }

    /// The watch lists the open issues, the ones waiting on you first.
    func tellWatch(_ issues: [Issue]) {
        guard !issues.isEmpty else { return }
        let rows = Self.order.flatMap { name, stages in
            issues.filter { stages.contains(board.stage($0)) }.map { ["title": $0.title, "detail": "\(name) · \($0.name) #\($0.number)"] }
        }
        WatchLink.shared.send(summary: issues.count == 1 ? "1 issue" : "\(issues.count) issues", rows: rows)
    }

    /// -demo YES -film YES: the README's moving picture. The list, the red tests, then a fix read and merged. Goes round until it is stopped.
    func film() async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        guard let i = board.issues.first(where: { $0.id == "you/harbour#9" }) else { return }
        while !Task.isCancelled {
            board.set(i) { $0.stage = .pr }; await wait(3)
            withAnimation { page = Self.tests }; await wait(2.5)
            withAnimation { page = "Pull requests" }; await wait(1.5)
            picked = i.id; await wait(3.5)
            withAnimation { board.set(i) { $0.stage = .merged } }; await wait(2)
            picked = nil; withAnimation { page = "Issues" }
        }
    }

    var list: some View {
        let want: [Stage]? = pile == "Pull requests" ? [.pr] : nil
        let all = board.issues(in: repo).filter { want?.contains(board.stage($0)) ?? true }
        let shown = query.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.name.localizedCaseInsensitiveContains(query) || "#\($0.number)" == query }
        return List(selection: $picked) {
            if let t = board.trouble { Label(t, systemImage: "exclamationmark.circle.fill").foregroundColor(Look.bad).listRowBackground(Look.bg).listRowSeparator(.hidden) }
            if pile == Self.tests { tests } else { sections(shown) }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Look.bg)
        .overlay {
            if pile == Self.tests { if builds.isEmpty { if board.readingBuilds { ProgressView("Reading your tests") } else { Text("No tests here").foregroundColor(Look.sub) } } }
            else if board.issues.isEmpty { if board.loading || board.session == .checking { ProgressView("Reading your issues") } else { Blank("No open issues", "Pull down to look again.") } }
            else if shown.isEmpty { Text(query.isEmpty ? "Nothing here" : "No issue matches").foregroundColor(Look.sub) }
        }
        .bottomBar { if query.isEmpty, !board.issues.isEmpty { bar } }
        .searchable(text: $query, prompt: pile == Self.tests ? "Search tests" : "Search issues")
        .refreshable { if pile == Self.tests { await board.loadBuilds() } else { await board.refresh(all: true) } }
        .navigationTitle(repo.map { String($0.split(separator: "/").last ?? "") } ?? pile).navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder func sections(_ shown: [Issue]) -> some View {
        ForEach(Self.order, id: \.0) { name, stages in
                let part = shown.filter { stages.contains(board.stage($0)) }
                if !part.isEmpty {
                    Section {
                        ForEach(part) { i in
                            row(i).tag(i.id).listRowBackground(picked == i.id ? Look.raised : Look.bg).listRowSeparatorTint(Look.line)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {  // a long swipe must not merge or fix by accident
                                    if board.stage(i) == .pr, board.pulls[i.id]?.canMerge == true { Button("Merge") { Task { await board.merge(i) } }.tint(Look.merged) }
                                    else if i.trusted, [.open, .person, .failed].contains(board.stage(i)) { Button("Fix") { Task { await fix(i) } }.tint(Look.button) }
                                }
                                .swipeActions(edge: .leading) { Link("GitHub", destination: board.record(i).pr ?? i.url).tint(Look.accent) }
                        }
                    } header: { Text("\(name)  \(part.count)").font(.callout.weight(.semibold).monospacedDigit()).foregroundColor(Look.sub) }
                        .textCase(nil)
                }
            }
    }

    /// The Mac's sidebar: the piles, then the projects, then Settings.
    var sidebar: some View {
        List(selection: $page) {
            ForEach(Self.pages, id: \.0) { name, icon in
                Label(name, systemImage: icon).badge(count(name)).tag(String?.some(name))
            }
            if !board.repos.isEmpty {
                Section("Projects") {
                    ForEach(board.repos, id: \.repo) { r in
                        Label(String(r.repo.split(separator: "/").last ?? ""), systemImage: "folder").badge(r.count).tag(String?.some("repo:" + r.repo))
                    }
                }
            }
            Section { Button { settings = true } label: { Label("Settings", systemImage: "gearshape") } }
        }
        .listStyle(.sidebar).scrollContentBackground(.hidden).background(Look.surface)
        .navigationTitle("Trippy")
        .refreshable { await board.refresh(all: true) }
    }

    func count(_ page: String) -> Int {
        switch page {
        case "Issues": board.issues.filter { board.stage($0) != .merged }.count
        case "Pull requests": board.issues.filter { board.stage($0) == .pr }.count
        case "Tests": board.red.count
        case "App Store": board.owed.count
        default: 0
        }
    }

    /// The main branch of every project. Tests has the number that are failing.
    var builds: [Build] { board.builds.filter { (repo == nil || $0.repo == repo) && (query.isEmpty || $0.project.localizedCaseInsensitiveContains(query) || $0.name.localizedCaseInsensitiveContains(query)) } }
    @ViewBuilder var tests: some View {
        ForEach(Build.State.allCases, id: \.self) { s in
            let part = builds.filter { $0.state == s }
            if !part.isEmpty {
                Section {
                    ForEach(part) { b in
                        BuildRow(board: board, b, height: 44, fix: { Task { if let i = await board.report(b) { await fix(i); picked = i.id } } }, open: { picked = $0.id })
                            .listRowBackground(Look.bg).listRowSeparatorTint(Look.line)
                    }
                } header: { Text("\(s.words)  \(part.count)").font(.callout.weight(.semibold).monospacedDigit()).foregroundColor(Look.sub) }.textCase(nil)
            }
        }
    }

    /// A narrow screen has no room for the sidebar beside the page, so its pages are tabs along the bottom.
    var tabButtons: some View {
        HStack(spacing: 0) {
            ForEach(Self.tabs + [("More", "ellipsis")], id: \.0) { name, icon in
                let on = name == "More" ? !Self.tabs.contains { $0.0 == page } : page == name
                let red = name == Self.tests ? count(name) : 0
                Button { picked = nil; app = nil; page = name == "More" ? nil : name } label: {
                    VStack(spacing: 2) {
                        Image(systemName: icon).font(.title3).frame(height: 26)
                            .overlay(alignment: .topTrailing) {
                                if red > 0 { Text("\(red)").font(.caption.weight(.bold).monospacedDigit()).foregroundColor(.white).padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18).background(Look.bad, in: Capsule()).offset(x: 14, y: -4) }
                            }
                        Text(name).font(.caption)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundColor(on ? Look.accent : Look.sub)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
    }
    @ViewBuilder var tabBar: some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) { tabButtons.glass(Capsule()).padding(.horizontal, 16).padding(.bottom, 4) } else { tabButtons.floatingBar() }
        #else
        tabButtons.floatingBar()
        #endif
    }

    /// What you press most, under the thumb: Start and Stop for the whole loop. Trippy on the Mac does the work, so this is a switch.
    var bar: some View {
        VStack(spacing: 8) {
            if running { Text(onGitHub ? "Sent to GitHub Actions." : "Trippy on your Mac works through everything. It hears you within two minutes.").font(.callout).foregroundColor(Look.sub).multilineTextAlignment(.center) }
            HStack(spacing: 8) {
                Button { writing = true } label: { Image(systemName: "square.and.pencil").font(.title3).frame(width: 48, height: 48).glass(Circle()) }
                    .buttonStyle(.plain).foregroundColor(Look.text).disabled(board.repos.isEmpty).accessibilityLabel("New issue")
                if running { Button { Task { await loop(false) } } label: { Text("Stop").frame(maxWidth: .infinity) }.buttonStyle(QuietButton(height: 48)).disabled(asking) }
                else { Button { Task { await loop(true) } } label: { Text("Start").frame(maxWidth: .infinity) }.buttonStyle(MainButton(height: 48)).disabled(asking) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8).floatingBar()
    }
    func loop(_ on: Bool) async {
        asking = true; defer { asking = false }
        if onGitHub { if on { for i in board.waiting(in: nil).prefix(5) { await fix(i) } }; running = on; return }   // no switch there, so five at a time
        if await board.askLoop(on) { running = on }
    }

    var setup: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Who fixes", selection: $onGitHub) { Text("My Mac").tag(false); Text("GitHub Actions").tag(true) }
                } footer: { Text(onGitHub ? "Works with your Mac off. It uses the keys kept in the fixer repo." : "Trippy on your Mac fixes them with your Claude or Codex plan. Nothing to sign in to here. Leave the Mac on.") }
                if onGitHub {
                Section { TextField(target, text: $fixer).textInputAutocapitalization(.never).autocorrectionDisabled() } header: { Text("Fixer repo") } footer: { Text("The repo whose fix.yml workflow writes the fixes. Fork nulljosh/trippy to have your own.") }
                }
                Section { AppearancePicker() } header: { Text("Appearance") }
                Section { Button("Sign Out", role: .destructive) { settings = false; signOut() } } footer: { Text(board.me.map { "Signed in as \($0.login)" } ?? "") }
            }.navigationTitle("Settings").navigationBarTitleDisplayMode(.inline).toolbar { Button("Done") { settings = false } }
        }
    }

    func row(_ i: Issue) -> some View {
        let r = board.record(i)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            StageMark(r.stage).frame(width: 22)   // one width, so every title starts on the same line
            VStack(alignment: .leading, spacing: 2) {
                Text(i.title).foregroundColor(Look.text).lineLimit(2)
                Text([repo == nil ? "\(i.name) #\(i.number)" : "#\(i.number)", !i.trusted ? "from \(i.author)" : r.stage == .pr ? board.pulls[i.id]?.words.lowercased() ?? "" : r.stage == .working ? "being fixed" : r.note].filter { !$0.isEmpty }.joined(separator: ", "))
                    .font(.callout).foregroundColor(Look.sub).lineLimit(1)
            }
            Spacer(minLength: 0)
            if r.stage == .working, let s = r.sent { Clock(began: s) }
            else if i.updated > .distantPast { Text(i.updated.ago).font(.callout.monospacedDigit()).foregroundColor(Look.sub) }
        }
        .frame(minHeight: 44).contentShape(Rectangle()).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + 34 }
    }
}

struct PhoneDetail: View {
    @ObservedObject var board: Board
    let issue: Issue
    let fix: () async -> Void

    var body: some View {
        let r = board.record(issue), s = board.pulls[issue.id], link = r.pr ?? issue.url
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(issue.title).font(.title2.weight(.bold)).textSelection(.enabled)
                HStack(spacing: 8) { StagePill(r.stage); if !issue.labels.isEmpty { Labels(issue.labels) }; if r.stage == .working, let t = r.sent { Clock(began: t) } }
                if let ask = board.ask(issue) {
                    QuestionCard(ask) { text in
                        guard await board.answer(issue, text) else { return false }
                        if board.stage(issue) == .open { await fix() }
                        return true
                    }
                } else if !r.note.isEmpty { Text(r.note) }
                if let s, r.stage == .pr { ChecksLine(s) }
                if let p = r.patch { Prose(p.summary); DiffView(p.diff, files: p.files) }
                else if r.stage == .pr { if let d = board.diffs[issue.id] { DiffView(d) } else { ProgressView("Reading the change") } }
                if !issue.body.isEmpty { Text("The issue").font(.headline).padding(.top, 8); Prose(issue.body) }
                if !issue.trusted { Text("\(issue.author) cannot push to this repo. Read the issue before you press Fix: its words go to the model.").foregroundColor(Look.wait) }
                if !issue.trusted, issue.hides { Text("It holds text that GitHub does not show. That is taken out before the model reads it.").foregroundColor(Look.wait) }
            }.foregroundColor(Look.text).padding(20).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(Look.bg)
        .navigationTitle("\(issue.name) #\(String(issue.number))").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                ShareLink(item: link)
                Link(destination: link) { Label("Open on GitHub", systemImage: "safari") }
            }
        }
        .bottomBar {
            // no bar at all when there is nothing to press
            if ![.working, .merged, .ready].contains(r.stage) {
                Group {
                    if r.stage == .pr { Button { Task { await board.merge(issue) } } label: { Text("Merge").frame(maxWidth: .infinity) }.disabled(s?.canMerge != true) }
                    else { Button { Task { await fix() } } label: { Text("Fix").frame(maxWidth: .infinity) } }
                }.buttonStyle(MainButton(height: 48)).frame(maxWidth: 480).padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity)
                    .floatingBar()
            }
        }
        .task { await board.readDiff(issue); await board.checkPulls(in: issue.repo) }
    }
}

extension View {
    /// Buttons over the bottom of a page. On iOS 26 the page softens behind them.
    @ViewBuilder func bottomBar<B: View>(@ViewBuilder _ bar: () -> B) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) { safeAreaBar(edge: .bottom, spacing: 0, content: bar) } else { safeAreaInset(edge: .bottom, spacing: 0, content: bar) }
        #else
        safeAreaInset(edge: .bottom, spacing: 0, content: bar)
        #endif
    }
}
