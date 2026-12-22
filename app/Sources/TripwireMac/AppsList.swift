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
        let fixable = board.turned.filter { a in board.home(a) != nil && board.rejections[a.id]?.answered != true && !board.waitsForBuild(a) && (board.issue(for: a).map { [.open, .person, .failed].contains(board.stage($0)) } ?? true) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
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
            ListHead("App Store", board.turned.isEmpty ? "Nothing is rejected" : "\(board.turned.count) rejected") {
                if fixable.count > 1 { Button("Fix \(fixable.count)") { Task { await fix(fixable, show: false) } }.buttonStyle(MainButton()).help("Turn every rejection into an issue and fix it") }
            }
        }
        .background(Look.bg)
        .task { await board.loadApps(olderThan: 300) }
        .sheet(isPresented: $signing, onDismiss: { Task { await board.loadApps() } }) { AppleSignIn { signing = false }.frame(width: 560, height: 700) }
    }

    func row(_ a: StoreApp) -> some View {
        Button { app = a.id; picked = nil } label: {
            HStack(spacing: 8) {
                StoreIcon(board: board, app: a, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(board.short(a)).lineLimit(1).help(a.name)
                    Text(a.standing).font(.caption).foregroundColor(Look.sub).lineLimit(1)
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
