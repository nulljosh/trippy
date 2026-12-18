import SwiftUI
import TripwireCore

struct RootView: View {
    @ObservedObject var board: Board
    @ObservedObject var prefs: Prefs
    @Binding var showSweep: Bool
    @State var repo: String?
    @State var picked: String?

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(board: board, prefs: prefs, repo: $repo).frame(width: 216)
            Rectangle().fill(Look.line).frame(width: 1)
            IssueList(board: board, repo: repo, picked: $picked, showSweep: $showSweep).frame(width: 380)
            Rectangle().fill(Look.line).frame(width: 1)
            Group {
                if let i = board.issues.first(where: { $0.id == picked }) { Detail(board: board, prefs: prefs, issue: i).id(i.id) }
                else { Empty(board: board) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Look.bg).foregroundColor(Look.text).tint(Look.accent)
        .ignoresSafeArea(edges: .top)
        .sheet(isPresented: $showSweep) { SweepSheet(board: board, prefs: prefs, repo: repo) { showSweep = false } }
        .task(id: "checks") {  // open pull requests change on GitHub while the window just sits there
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 90_000_000_000); await board.checkPulls() }
        }
    }
}

struct Sidebar: View {
    @ObservedObject var board: Board
    @ObservedObject var prefs: Prefs
    @Binding var repo: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 44)  // the window buttons
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    row("All projects", count: board.issues.count, icon: "tray.full", key: nil)
                    Text("Projects").font(.caption.weight(.semibold)).foregroundColor(Look.sub).padding(.horizontal, 10).padding(.top, 16).padding(.bottom, 4)
                    ForEach(board.repos, id: \.repo) { r in
                        row(String(r.repo.split(separator: "/").last ?? ""), count: r.count, icon: nil, key: r.repo)
                    }
                }.padding(.horizontal, 8).padding(.bottom, 8)
            }
            Rectangle().fill(Look.line).frame(height: 1)
            Button { openSettings() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape").foregroundColor(Look.sub)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(prefs.engineLabel).font(.callout.weight(.medium)).lineLimit(1)
                        Text(board.me.map { "Signed in as \($0.login)" } ?? "Not signed in").font(.caption).foregroundColor(Look.sub).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.padding(12).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Settings")
        }.background(Look.surface)
    }

    func row(_ name: String, count: Int, icon: String?, key: String?) -> some View {
        Button { repo = key } label: {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).foregroundColor(Look.accent) }
                Text(name).fontWeight(repo == key ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count)").font(.caption.monospacedDigit()).foregroundColor(Look.sub)
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background(repo == key ? Look.raised : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

func openSettings() {
    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    NSApp.activate(ignoringOtherApps: true)
}

struct IssueList: View {
    @ObservedObject var board: Board
    let repo: String?
    @Binding var picked: String?
    @Binding var showSweep: Bool
    @State private var query = ""

    static let order: [(String, [Stage])] = [("Working", [.working, .queued]), ("Ready to look at", [.ready]), ("Pull requests", [.pr]), ("Fixed", [.merged]),
                                             ("To do", [.open]), ("Did not work", [.failed]), ("Needs you", [.person])]

    var shown: [Issue] {
        let all = board.issues(in: repo)
        return query.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let shown = shown, waiting = board.waiting(in: repo).count
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(repo.map { String($0.split(separator: "/").last ?? "") } ?? "All projects").font(.title2.weight(.bold)).lineLimit(1)
                    Text("\(shown.count) open, \(waiting) to try").font(.callout.monospacedDigit()).foregroundColor(Look.sub)
                }
                Spacer()
                Button { Task { await board.load(); await board.checkPulls() } } label: { Image(systemName: "arrow.clockwise").frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundColor(Look.sub).opacity(board.loading ? 0.3 : 1).disabled(board.loading).help("Refresh").accessibilityLabel("Refresh")
                if board.sweeping != nil { Button("Stop") { board.stop() }.buttonStyle(QuietButton()) }
                else { Button("Sweep") { showSweep = true }.buttonStyle(RedButton()).disabled(waiting == 0).help("Work through every issue here") }
            }.padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 12)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundColor(Look.sub)
                TextField("Search issues", text: $query).textFieldStyle(.plain)
            }.padding(.horizontal, 10).frame(height: 30).background(Look.surface, in: Capsule()).padding(.horizontal, 16).padding(.bottom, 12)

            if let t = board.trouble {
                HStack(alignment: .top) {
                    Text(t).font(.callout).textSelection(.enabled).lineLimit(6).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button { board.trouble = nil } label: { Image(systemName: "xmark").font(.caption.weight(.bold)) }.buttonStyle(.plain).accessibilityLabel("Dismiss")
                }.padding(12).background(Look.removed, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(.horizontal, 16).padding(.bottom, 12)
            }
            if !board.progress.isEmpty {
                HStack(spacing: 8) {
                    if board.sweeping != nil { ProgressView().controlSize(.small) }
                    Text(board.progress).font(.callout.monospacedDigit()).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 16).padding(.bottom, 12)
            }
            Rectangle().fill(Look.line).frame(height: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Self.order, id: \.0) { name, stages in
                        let part = shown.filter { stages.contains(board.stage($0)) }
                        if !part.isEmpty {
                            Text("\(name)  \(part.count)").font(.caption.weight(.semibold).monospacedDigit()).foregroundColor(Look.sub).padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 4)
                            ForEach(part) { i in row(i) }
                        }
                    }
                }.padding(.horizontal, 8).padding(.bottom, 16)
            }
            .overlay { if board.issues.isEmpty && board.loading { ProgressView("Reading your issues") } }
        }
    }

    func row(_ i: Issue) -> some View {
        let r = board.record(i)
        return Button { picked = i.id } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StageMark(r.stage).font(.callout).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(i.title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(sub(i, r)).font(.caption).foregroundColor(Look.sub).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(picked == i.id ? Look.raised : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    func sub(_ i: Issue, _ r: Record) -> String {
        let at = repo == nil ? "\(i.name) #\(i.number)" : "#\(i.number)"
        if r.stage == .working, let l = board.logs[i.id]?.last { return "\(at), \(l)" }
        if r.stage == .pr, let s = board.pulls[i.id] { return "\(at), \(s.words.prefix(1).lowercased() + s.words.dropFirst())" }
        if !i.trusted { return "\(at), from \(i.author), not swept" }
        if i.blocked && r.stage == .open { return "\(at), labelled \(i.labels.joined(separator: ", "))" }
        return r.note.isEmpty ? at : "\(at), \(r.note)"
    }
}

struct Empty: View {
    @ObservedObject var board: Board
    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 88, height: 88)
            Text(board.issues.isEmpty && board.loadedAt != nil ? "No open issues" : "Pick an issue, or press Sweep").font(.title3.weight(.semibold))
            Text("Sweep sorts the issues, fixes the ones code can settle, and opens a pull request for each.").foregroundColor(Look.sub).multilineTextAlignment(.center).frame(maxWidth: 320)
        }
    }
}

struct Detail: View {
    @ObservedObject var board: Board
    @ObservedObject var prefs: Prefs
    let issue: Issue

    var body: some View {
        let r = board.record(issue)
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Link("\(issue.repo) #\(String(issue.number))", destination: issue.url).font(.callout)
                        Text(issue.title).font(.title2.weight(.bold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 6) {
                            StageMark(r.stage); Text(r.stage.words).fontWeight(.medium)
                            if let s = r.seconds { Text("took \(max(1, Int((s / 60).rounded()))) min").foregroundColor(Look.sub) }
                        }.font(.callout)
                    }
                    if !r.note.isEmpty { Text(r.note).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                    if let s = board.pulls[issue.id], r.stage == .pr {
                        Label(s.words, systemImage: s.checks == .failed || s.mergeable == "CONFLICTING" ? "xmark.circle.fill" : s.checks == .running ? "clock" : "checkmark.circle.fill")
                            .foregroundColor(s.checks == .failed || s.mergeable == "CONFLICTING" ? Look.accent : s.checks == .running ? Look.wait : Look.live)
                    }
                    if let p = r.patch {
                        if !p.summary.isEmpty { Text(p.summary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                        DiffView(p.diff)
                    }
                    if r.stage == .working, let l = board.logs[issue.id] {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(l.enumerated()), id: \.offset) { _, s in Text(s).font(.callout).foregroundColor(Look.sub) }
                        }
                    }
                    if r.patch == nil || r.stage != .ready {
                        if !issue.body.isEmpty { Text("The issue").font(.headline).padding(.top, 8); Text(issue.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                    }
                    if !issue.trusted { Text("\(issue.author) cannot push to this repo, so a sweep skips this issue. Read it before you press Fix: its words go to the model.").font(.callout).foregroundColor(Look.accent) }
                }
                .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
                .padding(24).padding(.top, 12)
            }
            Rectangle().fill(Look.line).frame(height: 1)
            HStack(spacing: 8) { actions(r) }.padding(12)
        }
    }

    @ViewBuilder func actions(_ r: Record) -> some View {
        Button("Open on GitHub") { NSWorkspace.shared.open(r.pr ?? issue.url) }.buttonStyle(QuietButton())
        Spacer()
        switch r.stage {
        case .ready:
            Button("Throw Away") { board.discard(issue) }.buttonStyle(QuietButton())
            Button("Open Pull Request") { Task { await board.openPR(issue, engine: prefs.engine) } }.buttonStyle(RedButton())
        case .pr:
            Button("Merge") { Task { await board.merge(issue) } }.buttonStyle(RedButton()).disabled(board.pulls[issue.id]?.canMerge != true)
                .help("Squash and merge, which closes the issue")
        case .working, .queued: Button("Stop") { board.stop() }.buttonStyle(QuietButton())
        case .merged: EmptyView()
        case .open, .person, .failed:
            Button(r.stage == .open ? "Fix" : "Try It Anyway") { board.fixOne(issue, engine: prefs.engine, openPR: prefs.openPRs) }.buttonStyle(RedButton())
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
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Sweep \(where_)").font(.title2.weight(.bold))
                Text("\(n) open \(n == 1 ? "issue" : "issues"). Tripwire sorts them first, so only the ones code can settle cost a run. The rest are listed under Needs you, with the reason.").foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow { Text("Stop after"); Picker("", selection: $limit) { Text("5 fixes").tag(5); Text("10 fixes").tag(10); Text("25 fixes").tag(25); Text("All of them").tag(Int.max) }.labelsHidden().frame(width: 200) }
                GridRow { Text("At once"); Picker("", selection: $prefs.width) { Text("1").tag(1); Text("2").tag(2); Text("3").tag(3) }.pickerStyle(.segmented).labelsHidden().frame(width: 200) }
                GridRow { Text("When a fix is ready"); Picker("", selection: $prefs.openPRs) { Text("Open the pull request").tag(true); Text("Show me first").tag(false) }.labelsHidden().frame(width: 200) }
                GridRow { Text("Written by"); Text(prefs.engineLabel).fontWeight(.medium) }
            }
            Text("Each run uses your own Claude or Codex plan, or your own machine with Ollama. Nothing is merged until you press Merge.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: close).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button("Start") { board.start(.init(repo: repo, limit: limit, width: prefs.width, openPRs: prefs.openPRs), engine: prefs.engine); close() }.buttonStyle(RedButton()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 440).background(Look.bg).foregroundColor(Look.text).tint(Look.accent)
    }
}

struct SettingsView: View {
    @ObservedObject var prefs: Prefs
    @State private var claudeKey = ""
    @State private var codexKey = ""
    @State private var models: [String] = []
    @State private var state = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Picker("", selection: $prefs.kind) { ForEach(EngineKind.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                switch prefs.kind {
                case .claude:
                    GridRow { Text("Model"); Picker("", selection: $prefs.claudeModel) { ForEach(EngineKind.claude.models, id: \.self) { Text($0.capitalized).tag($0) } }.labelsHidden() }
                    GridRow { Text("API key"); SecureField("Optional", text: $claudeKey).onSubmit { Keychain.write("claude", claudeKey) } }
                case .codex:
                    GridRow { Text("Model"); TextField("default", text: $prefs.codexModel) }
                    GridRow { Text("API key"); SecureField("Optional", text: $codexKey).onSubmit { Keychain.write("codex", codexKey) } }
                case .ollama:
                    GridRow { Text("Address"); TextField("", text: $prefs.ollamaHost).onSubmit { Task { await check() } } }
                    GridRow { Text("Model"); Picker("", selection: $prefs.ollamaModel) { if prefs.ollamaModel.isEmpty { Text("Pick one").tag("") }; ForEach(models, id: \.self) { Text($0).tag($0) } }.labelsHidden() }
                }
            }.textFieldStyle(.roundedBorder)
            Text(prefs.kind == .ollama ? "Free and private, and slower. Small models get small issues right and big ones wrong, so use Show me first. The address can be another machine."
                 : "Without a key Tripwire uses the \(prefs.kind.name) sign-in already on this Mac. Press Return to save a key; it is kept in your Keychain.")
                .font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
            Label(state.isEmpty ? "Ready" : state, systemImage: state.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundColor(state.isEmpty ? Look.live : Look.accent)
        }
        .padding(24).frame(width: 440).background(Look.bg).foregroundColor(Look.text).tint(Look.accent)
        .task(id: prefs.kind) { await check() }
        .onChange(of: prefs.ollamaModel) { _ in Task { await check() } }
    }

    func check() async {
        if prefs.kind == .ollama { models = await Ollama(host: prefs.ollamaHost, model: "").models() ?? [] }
        state = await prefs.engine.missing() ?? ""
    }
}
