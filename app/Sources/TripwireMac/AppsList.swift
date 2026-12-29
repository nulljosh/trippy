import SwiftUI
import TripwireCore
import TripwireStore

/// Every app on the App Store account, the ones that need something on top.
struct AppsList: View {
    @ObservedObject var board: Board
    @ObservedObject var prefs: Prefs
    @ObservedObject var apple = AppleSession.shared
    @Binding var app: String?
    @Binding var picked: String?
    @State private var signing = false
    @AppStorage("shutPiles") private var closed = Fold.usual

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if app != nil, !board.apps.isEmpty { Button { app = nil; picked = nil } label: { Label("All Apps", systemImage: "square.grid.2x2").foregroundColor(Look.sub).padding(8).contentShape(Rectangle()) }.buttonStyle(.plain) }
                ForEach(board.shelves, id: \.name) { s in
                    let shut = Fold.set(closed).contains(s.name)
                    Fold(name: s.name, count: s.apps.count, shut: shut) { withAnimation(.easeOut(duration: 0.15)) { closed = Fold.flip(s.name, in: closed) } }
                    ForEach(shut ? [] : s.apps) { row($0) }
                }
            }.padding(.horizontal, 8).padding(.bottom, 16)
        }
        .overlay {
            if board.apps.isEmpty {
                if board.readingApps { ProgressView("Reading your apps") }
                else if board.apple == nil || board.storeTrouble != nil {
                    VStack(spacing: 12) {
                        Text("See every app, answer Apple and fix rejections from here.").multilineTextAlignment(.center)
                        if let t = board.storeTrouble { Text(t).font(.callout).foregroundColor(Look.sub).multilineTextAlignment(.center) }
                        Button("Sign In with Your Apple Account") { signing = true }.buttonStyle(MainButton())
                    }.padding(24)
                } else { Text("No apps on this account").foregroundColor(Look.sub) }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            ListHead("App Store", board.owed.isEmpty ? (board.turned.isEmpty ? "Nothing is rejected" : "\(board.turned.count) answered, waiting for Apple") : "\(board.owed.count) rejected") {
                RunButton(board: board, prefs: prefs)
            }
        }
        .background(Look.bg)
        .task { await board.loadApps(olderThan: 300) }
        .sheet(isPresented: $signing, onDismiss: { Task { await board.loadApps() } }) { AppleSignIn { signing = false }.frame(width: 560, height: 700) }
    }

    func row(_ a: StoreApp) -> some View {
        Button { app = a.id; picked = nil } label: {
            HStack(spacing: 12) {
                StoreIcon(board: board, app: a, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(board.short(a)).fontWeight(.medium).lineLimit(1).help(a.name)
                    Text(a.standing + (a.stage == .rejected && board.rejections[a.id]?.answered == true ? ", answered" : "")).font(.callout).foregroundColor(Look.sub).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let i = board.issue(for: a), let l = board.live[i.id] { Clock(began: l.began) }
            }.padding(8).background(app == a.id && picked == nil ? Look.raised : .clear, in: RoundedRectangle(cornerRadius: Look.corner, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    func fix(_ all: [StoreApp], show: Bool) async {
        if let i = await prefs.fix(all, on: board), show { picked = i }
    }
}

extension Prefs {
    /// Files each rejection as an issue and starts on them. During a sweep they join the line.
    func fix(_ all: [StoreApp], on board: Board) async -> String? {
        var ids: [String] = []
        for a in all { if let i = await board.report(a) { ids.append(i.id); if board.stage(i) != .open { board.putBack(i) } } }
        if !ids.isEmpty { board.start(.init(repo: nil, only: Set(ids), width: width, openPRs: openPRs), engine: engine) }
        return ids.first
    }
    /// Files the work of rewriting each app's stale launch words, and starts on them together. False when any could not be filed.
    func rewrite(_ all: [Pitch], on board: Board) async -> Bool {
        var ids: [String] = []
        for p in all { if let i = await board.rewrite(p) { ids.append(i.id) } }
        if !ids.isEmpty { board.start(.init(repo: nil, only: Set(ids), width: width, openPRs: openPRs), engine: engine) }
        return ids.count == all.count
    }
    /// Files the work of giving an app something to buy, and starts on it.
    func sell(_ p: Pitch, on board: Board) async -> Bool {
        guard let i = await board.sell(p) else { return false }
        board.start(.init(repo: nil, only: [i.id], width: width, openPRs: openPRs), engine: engine)
        return true
    }
}

/// Who App Store Connect knows this Mac as.
struct AppleAccount: View {
    @ObservedObject var board: Board
    @ObservedObject var session = AppleSession.shared
    @State private var signing = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("App Store Connect").fontWeight(.medium)
                Text(session.person.map { "Signed in as \($0.email.isEmpty ? $0.name : $0.email)" } ?? (board.apple == nil ? "Sign in on Apple's own page." : "Using the asc tool on this Mac."))
                    .font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if session.person == nil { Button("Sign In") { signing = true }.buttonStyle(QuietButton(height: 28)).fixedSize() }
            else { Button("Sign Out") { session.signOut() }.buttonStyle(QuietButton(height: 28)).fixedSize() }
        }
        .sheet(isPresented: $signing, onDismiss: { Task { await board.loadApps() } }) { AppleSignIn { signing = false }.frame(width: 560, height: 700) }
    }
}
