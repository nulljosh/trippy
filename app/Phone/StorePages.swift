import SwiftUI
import TripwireCore

/// Every app on the App Store account, the ones that need something on top. The same piles as on the Mac.
struct PhoneStore: View {
    @ObservedObject var board: Board
    @Binding var picked: String?
    @Binding var signing: Bool
    var body: some View {
        List(selection: $picked) {
            if let t = board.storeTrouble { Label(t, systemImage: "exclamationmark.circle.fill").foregroundColor(Look.bad).listRowBackground(Look.bg).listRowSeparator(.hidden) }
            ForEach(board.shelves, id: \.name) { s in
                Section {
                    ForEach(s.apps) { a in
                        HStack(spacing: 12) {
                            StoreIcon(board: board, app: a, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(board.short(a)).foregroundColor(Look.text).lineLimit(1)
                                Text(a.standing).font(.footnote).foregroundColor(Look.sub).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 48).contentShape(Rectangle()).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
                        .tag(a.id).listRowBackground(picked == a.id ? Look.raised : Look.bg).listRowSeparatorTint(Look.line)
                    }
                } header: { Text("\(s.name)  \(s.apps.count)").font(.footnote.weight(.semibold).monospacedDigit()).foregroundColor(Look.sub) }.textCase(nil)
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Look.bg)
        .overlay {
            if board.apps.isEmpty {
                if board.readingApps { ProgressView("Reading your apps") }
                else if board.apple == nil {
                    VStack(spacing: 16) {
                        Text("See every app and what Apple said about it.").multilineTextAlignment(.center)
                        Button { signing = true } label: { Text("Sign In with Your Apple Account").frame(maxWidth: .infinity) }.buttonStyle(MainButton(height: 48))
                    }.padding(32).frame(maxWidth: 420)
                } else { Text("No apps on this account").foregroundColor(Look.sub) }
            }
        }
        .navigationTitle("App Store").navigationBarTitleDisplayMode(.inline)
        .refreshable { await board.loadApps() }
        .task { await board.loadApps(olderThan: 300) }
    }
}

/// One app: where each version stands, and what Apple wants.
struct PhoneApp: View {
    @ObservedObject var board: Board
    let app: StoreApp
    let open: (Issue) -> Void
    let fix: (Issue) async -> Void
    @State private var all = false
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 12) {
                    StoreIcon(board: board, app: app, size: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name).font(.title2.weight(.bold))
                        Text(board.home(app) ?? app.bundle).font(.footnote).foregroundColor(Look.sub)
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(app.latest) { v in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            StageDot(v.stage)
                            Text("\(v.device) \(v.number)").fontWeight(.medium)
                            Text(v.stage.words).foregroundColor(Look.sub)
                            Spacer(minLength: 0)
                            Text(v.at.ago).font(.footnote.monospacedDigit()).foregroundColor(Look.sub)
                        }.accessibilityElement(children: .combine)
                    }
                }
                if app.stage == .rejected { rejected }
            }.padding(20).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
        }
        .foregroundColor(Look.text).background(Look.bg)
        .navigationTitle(board.short(app)).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Link(destination: app.page) { Label("Open App Store Connect", systemImage: "safari") } } }
    }

    @ViewBuilder var rejected: some View {
        let r = board.rejections[app.id], i = board.issue(for: app)
        VStack(alignment: .leading, spacing: 12) {
            Text("What Apple wants").font(.headline)
            if let r {
                ForEach(r.rules, id: \.self) { Text($0).fontWeight(.medium) }
                let words = r.asks
                Text(all || words.count < 700 ? words : words.prefix(600) + "...").textSelection(.enabled)
                if words.count >= 700 { Button(all ? "Show Less" : "Show All") { all.toggle() }.foregroundColor(Look.accent).frame(minHeight: 44) }
                if r.answered { Text("You answered. The next word is Apple's.").foregroundColor(Look.wait) }
            } else { Text("Apple's message could not be read.").foregroundColor(Look.sub) }
            if let i { Button { open(i) } label: { Text("Open Its Issue").frame(maxWidth: .infinity) }.buttonStyle(QuietButton(height: 48)) }
            else if board.home(app) != nil {
                Button { busy = true; Task { if let i = await board.report(app) { await fix(i); open(i) }; busy = false } } label: { Text("Fix").frame(maxWidth: .infinity) }.buttonStyle(MainButton(height: 48)).disabled(busy)
            } else { Text("Trippy found no project of yours with the bundle id \(app.bundle).").font(.footnote).foregroundColor(Look.sub) }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Look.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
