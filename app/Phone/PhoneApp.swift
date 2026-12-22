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
            .task { guard !demo else { return }; board.tokens = KeychainStore(); await board.refresh(); await board.keepFresh() }
        }
    }
}

struct Home: View {
    @ObservedObject var board: Board
    let signOut: () -> Void
    @State private var repo: String?
    @State private var query = ""
    @State private var asking = false
    @State private var picked: String? = UserDefaults.standard.string(forKey: "open")
    @AppStorage("fixer") private var fixer = ""
    @State private var settings = false

    @State private var pile = UserDefaults.standard.string(forKey: "pile") ?? "All"   // the picture test opens a pile by name
    @State private var writing = false
    static let piles: [(String, [Stage]?)] = [("All", nil), ("To do", [.open]), ("Pull requests", [.pr]), ("Parked", [.person, .failed])]
    static let tests = "Tests"
    static let order: [(String, [Stage])] = [("Working", [.working, .queued]), ("Ready to look at", [.ready]), ("Pull requests", [.pr]), ("Fixed", [.merged]),
                                             ("To do", [.open]), ("Did not work", [.failed]), ("Parked", [.person])]
    var target: String { fixer.isEmpty ? "\(board.me?.login ?? "you")/trippy" : fixer }

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            list.navigationSplitViewColumnWidth(min: 320, ideal: 380, max: 440)
        } detail: {
            if let i = board.issues.first(where: { $0.id == picked }) { PhoneDetail(board: board, issue: i, fixer: target).id(i.id) }
            else { Blank(board.issues.isEmpty ? "Trippy" : "Pick an issue").frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.bg) }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: board.issues) { l in if let picked, !l.contains(where: { $0.id == picked }) { self.picked = nil } }  // closed somewhere else
        .sheet(isPresented: $writing) { ScrollView { NewIssue(board: board, repo: repo) { i in writing = false; if let i { picked = i.id } } }.background(Look.bg) }
        .sheet(isPresented: $settings) { setup }
        .task { if UserDefaults.standard.bool(forKey: "film") { await film() } }
    }

    /// -demo YES -film YES: the README's moving picture. The list, the red tests, then a fix read and merged. Goes round until it is stopped.
    func film() async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        guard let i = board.issues.first(where: { $0.id == "you/harbour#9" }) else { return }
        while !Task.isCancelled {
            board.set(i) { $0.stage = .pr }; await wait(3)
            withAnimation { pile = Self.tests }; await wait(2.5)
            withAnimation { pile = "Pull requests" }; await wait(1.5)
            picked = i.id; await wait(3.5)
            withAnimation { board.set(i) { $0.stage = .merged } }; await wait(2)
            picked = nil; withAnimation { pile = "All" }
        }
    }

    var list: some View {
        let want = Self.piles.first { $0.0 == pile }?.1
        let all = board.issues(in: repo).filter { want?.contains(board.stage($0)) ?? true }
        let shown = query.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.name.localizedCaseInsensitiveContains(query) || "#\($0.number)" == query }
        return List(selection: $picked) {
            chips.listRowBackground(Look.bg).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
            if let t = board.trouble { Label(t, systemImage: "exclamationmark.circle.fill").foregroundColor(Look.bad).listRowBackground(Look.bg).listRowSeparator(.hidden) }
            if pile == Self.tests { tests } else { ForEach(Self.order, id: \.0) { name, stages in
                let part = shown.filter { stages.contains(board.stage($0)) }
                if !part.isEmpty {
                    Section {
                        ForEach(part) { i in
                            row(i).tag(i.id).listRowBackground(picked == i.id ? Look.raised : Look.bg).listRowSeparatorTint(Look.line)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {  // a long swipe must not merge or fix by accident
                                    if board.stage(i) == .pr, board.pulls[i.id]?.canMerge == true { Button("Merge") { Task { await board.merge(i) } }.tint(Look.merged) }
                                    else if i.trusted, [.open, .person, .failed].contains(board.stage(i)) { Button("Fix") { Task { await board.dispatch(i, fixer: target) } }.tint(Look.button) }
                                }
                                .swipeActions(edge: .leading) { Link("GitHub", destination: board.record(i).pr ?? i.url).tint(Look.accent) }
                        }
                    } header: { Text("\(name)  \(part.count)").font(.footnote.weight(.semibold).monospacedDigit()).foregroundColor(Look.sub) }
                        .textCase(nil)
                }
            } }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Look.bg)
        .overlay {
            if pile == Self.tests { if builds.isEmpty { if board.readingBuilds { ProgressView("Reading your tests") } else { Text("No tests here").foregroundColor(Look.sub) } } }
            else if board.issues.isEmpty { if board.loading || board.session == .checking { ProgressView("Reading your issues") } else { Blank("No open issues", "Pull down to look again.") } }
            else if shown.isEmpty { Text(query.isEmpty ? "Nothing here" : "No issue matches").foregroundColor(Look.sub) }
        }
        .bottomBar { if query.isEmpty, !board.issues.isEmpty, pile != Self.tests { bar } }
        .searchable(text: $query, prompt: pile == Self.tests ? "Search tests" : "Search issues")
        .refreshable { if pile == Self.tests { await board.loadBuilds() } else { await board.refresh(all: true) } }
        .navigationTitle(repo.map { String($0.split(separator: "/").last ?? "") } ?? "All projects")
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) { Button { settings = true } label: { Label("Settings", systemImage: "gearshape") } }
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Picker("Project", selection: $repo) {
                        Text("All projects").tag(String?.none)
                        ForEach(board.repos, id: \.repo) { Text("\(String($0.repo.split(separator: "/").last ?? "")) (\($0.count))").tag(String?.some($0.repo)) }
                    }
                } label: { Label("Project", systemImage: repo == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") }
            }
        }
    }

    var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.piles, id: \.0) { p in
                    let n = board.issues(in: repo).filter { p.1?.contains(board.stage($0)) ?? (board.stage($0) != .merged) }.count
                    chip(p.0, n)
                }
                chip(Self.tests, board.red.filter { repo == nil || $0.repo == repo }.count)
            }.padding(.horizontal, 16)
        }
    }

    func chip(_ name: String, _ n: Int) -> some View {
        let on = name == pile
        return Button { pile = name } label: {
            Text("\(name)  \(n)").font(.subheadline.weight(on ? .semibold : .regular).monospacedDigit()).foregroundColor(on ? Look.bg : Look.text)
                .padding(.horizontal, 16).frame(minHeight: 36).background(on ? Look.text : Look.raised, in: Capsule()).padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The main branch of every project. Tests has the number that are failing.
    var builds: [Build] { board.builds.filter { (repo == nil || $0.repo == repo) && (query.isEmpty || $0.project.localizedCaseInsensitiveContains(query) || $0.name.localizedCaseInsensitiveContains(query)) } }
    @ViewBuilder var tests: some View {
        ForEach(Build.State.allCases, id: \.self) { s in
            let part = builds.filter { $0.state == s }
            if !part.isEmpty {
                Section {
                    ForEach(part) { b in
                        BuildRow(board: board, b, height: 44, fix: { Task { if let i = await board.report(b) { await board.dispatch(i, fixer: target); picked = i.id } } }, open: { picked = $0.id })
                            .listRowBackground(Look.bg).listRowSeparatorTint(Look.line)
                    }
                } header: { Text("\(s.words)  \(part.count)").font(.footnote.weight(.semibold).monospacedDigit()).foregroundColor(Look.sub) }.textCase(nil)
            }
        }
    }

    /// What you press most, under the thumb.
    var bar: some View {
        HStack(spacing: 8) {
            Button { writing = true } label: { Image(systemName: "square.and.pencil").font(.title3).frame(width: 48, height: 48).glass(Circle()) }
                .buttonStyle(.plain).foregroundColor(Look.text).disabled(board.repos.isEmpty).accessibilityLabel("New issue")
            if board.mergeable > 0 { Button("Merge \(board.mergeable)") { Task { await board.mergeAll() } }.buttonStyle(QuietButton(height: 48)) }
            Button { asking = true } label: { Text("Sweep").frame(maxWidth: .infinity) }.buttonStyle(MainButton(height: 48)).disabled(board.waiting(in: repo).isEmpty)
                .confirmationDialog("Send issues to the fixer in GitHub Actions?", isPresented: $asking, titleVisibility: .visible) {
                    ForEach([3, 10], id: \.self) { n in Button("Newest \(min(n, board.waiting(in: repo).count))") { Task { for i in board.waiting(in: repo).prefix(n) { await board.dispatch(i, fixer: target) } } } }
                } message: { Text("Each one comes back as a pull request, or as a note on the issue saying why not.") }
        }
        .padding(.horizontal, 16).padding(.vertical, 8).floatingBar()
    }

    var setup: some View {
        NavigationStack {
            Form {
                Section { TextField(target, text: $fixer).textInputAutocapitalization(.never).autocorrectionDisabled() } header: { Text("Fixer repo") } footer: { Text("The repo whose fix.yml workflow writes the fixes. Fork nulljosh/trippy to have your own.") }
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
                    .font(.footnote).foregroundColor(Look.sub).lineLimit(1)
            }
            Spacer(minLength: 0)
            if r.stage == .working, let s = r.sent { Clock(began: s) }
            else if i.updated > .distantPast { Text(i.updated.ago).font(.footnote.monospacedDigit()).foregroundColor(Look.sub) }
        }
        .frame(minHeight: 44).contentShape(Rectangle()).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + 34 }
    }
}

struct PhoneDetail: View {
    @ObservedObject var board: Board
    let issue: Issue
    let fixer: String

    var body: some View {
        let r = board.record(issue), s = board.pulls[issue.id], link = r.pr ?? issue.url
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(issue.title).font(.title2.weight(.bold)).textSelection(.enabled)
                HStack(spacing: 8) { StagePill(r.stage); if !issue.labels.isEmpty { Labels(issue.labels) }; if r.stage == .working, let t = r.sent { Clock(began: t) } }
                if !r.note.isEmpty { Text(r.note) }
                if let s, r.stage == .pr { ChecksLine(s) }
                if let p = r.patch { Prose(p.summary); DiffView(p.diff, files: p.files) }
                else if r.stage == .pr { if let d = board.diffs[issue.id] { DiffView(d) } else { ProgressView("Reading the change") } }
                if !issue.body.isEmpty { Text("The issue").font(.headline).padding(.top, 8); Prose(issue.body) }
                if !issue.trusted { Text("\(issue.author) cannot push to this repo. Read the issue before you press Fix: its words go to the model.").foregroundColor(Look.wait) }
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
                    else { Button { Task { await board.dispatch(issue, fixer: fixer) } } label: { Text("Fix").frame(maxWidth: .infinity) } }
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
