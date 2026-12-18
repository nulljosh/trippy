import SwiftUI
import TripwireCore

// The iPhone has no git and no Claude Code, so it hands issues to the fixer in GitHub Actions (fix.yml),
// then shows the pull requests that come back and merges them.
@main struct TripwirePhone: App {
    @StateObject private var board: Board
    @State private var signedIn: Bool
    let demo = UserDefaults.standard.bool(forKey: "demo")

    init() {
        let demo = UserDefaults.standard.bool(forKey: "demo")
        _board = StateObject(wrappedValue: demo ? Board.sample() : Board())
        _signedIn = State(initialValue: demo || Token.read() != nil)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if signedIn { Home(board: board) { Token.write(""); signedIn = false } }
                else { SignIn(board: board) { signedIn = true } }
            }
            .tint(Look.accent).foregroundColor(Look.text)
            .task(id: signedIn) {
                guard signedIn, !demo, let t = Token.read() else { return }
                do { if board.github == nil { try await board.signIn(t) }; await board.load(); await board.checkPulls() }
                catch { board.trouble = error.localizedDescription }
            }
        }
    }
}

enum Token {
    static let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "Tripwire", kSecAttrAccount: "github"]
    static func read() -> String? {
        var out: CFTypeRef?
        guard SecItemCopyMatching(q.merging([kSecReturnData: true]) { $1 } as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(decoding: d, as: UTF8.self)
    }
    static func write(_ v: String) {
        SecItemDelete(q as CFDictionary)
        if !v.isEmpty { SecItemAdd(q.merging([kSecValueData: Data(v.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil) }
    }
}

struct SignIn: View {
    @ObservedObject var board: Board
    let done: () -> Void
    @State private var token = ""
    @State private var wrong: String?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Tripwire").font(.largeTitle.weight(.bold)).padding(.top, 64)
                Text("Every open issue on your GitHub account, and a fix for the ones code can settle.").font(.title3).foregroundColor(Look.sub)
                SecureField("GitHub token", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 16).frame(minHeight: 48).background(Look.surface, in: Capsule()).padding(.top, 16)
                Button(busy ? "Signing In" : "Sign In") { Task { await go() } }.buttonStyle(RedButton(height: 48)).disabled(token.isEmpty || busy)
                if let wrong { Text(wrong).foregroundColor(Look.accent) }
                Link("Make a token on GitHub", destination: URL(string: "https://github.com/settings/tokens/new?scopes=repo,workflow&description=Tripwire")!).frame(minHeight: 44)
                Text("The token stays in this iPhone's Keychain and only ever goes to GitHub.").font(.footnote).foregroundColor(Look.sub)
            }.padding(24).frame(maxWidth: 520, alignment: .leading).frame(maxWidth: .infinity)
        }.background(Look.bg)
    }

    func go() async {
        busy = true; defer { busy = false }
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        do { try await board.signIn(t); Token.write(t); wrong = nil; done() } catch { wrong = error.localizedDescription }
    }
}

struct Home: View {
    @ObservedObject var board: Board
    let signOut: () -> Void
    @State private var repo: String?
    @State private var query = ""
    @State private var asking = false
    @State private var path: [Issue] = UserDefaults.standard.bool(forKey: "openFirst") ? [Board.sample().issues[0]] : []
    @AppStorage("fixer") private var fixer = ""
    @State private var settings = false

    static let order: [(String, [Stage])] = [("Working", [.working, .queued]), ("Ready to look at", [.ready]), ("Pull requests", [.pr]), ("Fixed", [.merged]),
                                             ("To do", [.open]), ("Did not work", [.failed]), ("Needs you", [.person])]
    var target: String { fixer.isEmpty ? "\(board.me?.login ?? "you")/tripwire" : fixer }

    var body: some View {
        let all = board.issues(in: repo)
        let shown = query.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.name.localizedCaseInsensitiveContains(query) }
        NavigationStack(path: $path) {
            List {
                if let t = board.trouble { Text(t).foregroundColor(Look.accent).listRowBackground(Look.surface) }
                ForEach(Self.order, id: \.0) { name, stages in
                    let part = shown.filter { stages.contains(board.stage($0)) }
                    if !part.isEmpty {
                        Section("\(name)  \(part.count)") {
                            ForEach(part) { i in NavigationLink(value: i) { row(i) }.listRowBackground(Look.surface) }
                        }.textCase(nil)
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Look.bg)
            .overlay { if board.issues.isEmpty { if board.loading { ProgressView("Reading your issues") } else { Text("No open issues").foregroundColor(Look.sub) } } }
            .searchable(text: $query, prompt: "Search issues")
            .refreshable { await board.load(); await board.checkPulls() }
            .navigationTitle(repo.map { String($0.split(separator: "/").last ?? "") } ?? "All projects")
            .navigationDestination(for: Issue.self) { PhoneDetail(board: board, issue: $0, fixer: target) }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { settings = true } label: { Label("Settings", systemImage: "gearshape") }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Menu {
                        Picker("Project", selection: $repo) {
                            Text("All projects").tag(String?.none)
                            ForEach(board.repos, id: \.repo) { Text("\(String($0.repo.split(separator: "/").last ?? "")) (\($0.count))").tag(String?.some($0.repo)) }
                        }
                    } label: { Label("Project", systemImage: "line.3.horizontal.decrease.circle") }
                    Button("Sweep") { asking = true }.disabled(board.waiting(in: repo).isEmpty)
                }
            }
            .confirmationDialog("Send issues to the fixer in GitHub Actions?", isPresented: $asking, titleVisibility: .visible) {
                ForEach([3, 10], id: \.self) { n in Button("Newest \(min(n, board.waiting(in: repo).count))") { Task { for i in board.waiting(in: repo).prefix(n) { await board.dispatch(i, fixer: target) } } } }
            } message: { Text("Each one comes back as a pull request, or as a note on the issue saying why not.") }
            .sheet(isPresented: $settings) {
                NavigationStack {
                    Form {
                        Section { TextField(target, text: $fixer).textInputAutocapitalization(.never).autocorrectionDisabled() } header: { Text("Fixer repo") } footer: { Text("The repo whose fix.yml workflow writes the fixes. Fork nulljosh/tripwire to have your own.") }
                        Section { Button("Sign Out", role: .destructive) { settings = false; signOut() } } footer: { Text(board.me.map { "Signed in as \($0.login)" } ?? "") }
                    }.navigationTitle("Settings").navigationBarTitleDisplayMode(.inline).toolbar { Button("Done") { settings = false } }
                }
            }
        }
    }

    func row(_ i: Issue) -> some View {
        let r = board.record(i)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            StageMark(r.stage)
            VStack(alignment: .leading, spacing: 2) {
                Text(i.title).lineLimit(3)
                Text([repo == nil ? "\(i.name) #\(i.number)" : "#\(i.number)", r.stage == .pr ? board.pulls[i.id]?.words.lowercased() ?? "" : r.note].filter { !$0.isEmpty }.joined(separator: ", "))
                    .font(.footnote).foregroundColor(Look.sub).lineLimit(1)
            }
        }.frame(minHeight: 44)
    }
}

struct PhoneDetail: View {
    @ObservedObject var board: Board
    let issue: Issue
    let fixer: String

    var body: some View {
        let r = board.record(issue), s = board.pulls[issue.id]
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(issue.title).font(.title2.weight(.bold)).textSelection(.enabled)
                HStack(spacing: 6) { StageMark(r.stage); Text(r.stage.words).fontWeight(.medium) }
                if !r.note.isEmpty { Text(r.note) }
                if let s, r.stage == .pr { Text(s.words).foregroundColor(s.canMerge ? Look.live : Look.wait) }
                if let p = r.patch { Text(p.summary); DiffView(p.diff) }
                if !issue.body.isEmpty { Text("The issue").font(.headline).padding(.top, 8); Text(issue.body).textSelection(.enabled) }
                if !issue.trusted { Text("\(issue.author) cannot push to this repo. Read the issue before you press Fix: its words go to the model.").foregroundColor(Look.accent) }
                Link("Open on GitHub", destination: r.pr ?? issue.url).frame(minHeight: 44)
            }.padding(20).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(Look.bg)
        .navigationTitle("\(issue.name) #\(String(issue.number))").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Group {
                if r.stage == .pr { Button("Merge") { Task { await board.merge(issue) } }.disabled(s?.canMerge != true) }
                else if ![.working, .merged, .ready].contains(r.stage) { Button("Fix") { Task { await board.dispatch(issue, fixer: fixer) } } }
            }.buttonStyle(RedButton(height: 48)).padding(12).frame(maxWidth: .infinity).background(.regularMaterial)
        }
        .task { await board.checkPulls(in: issue.repo) }
    }
}
