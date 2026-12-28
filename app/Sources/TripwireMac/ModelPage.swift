import SwiftUI
import TripwireCore

/// Settings, Model: every model down the side, and the one you click on the right. Looking at one does not switch to it.
struct ModelPage: View {
    static let width: CGFloat = 720
    @ObservedObject var prefs: Prefs
    @ObservedObject var board: Board
    @StateObject private var setup = LocalSetup()
    @State var picked: EngineKind?   // nil shows the one in use
    @State private var about: [EngineKind: About] = [:]
    @State private var trouble: [EngineKind: String] = [:]
    @State private var checking = false
    @State private var key = ""
    @State private var other = ""
    @State private var keyed: Set<EngineKind> = []   // which tools have an API key saved

    var kind: EngineKind { picked ?? prefs.kind }

    var body: some View {
        HStack(spacing: 0) {
            side.frame(width: 200)
            Rectangle().fill(Look.line).frame(width: 1)
            ScrollView { page.padding(24).frame(maxWidth: .infinity, alignment: .leading) }.background(Look.bg)
        }
        .frame(width: Self.width, height: 560)
        .onAppear { keyed = Set([.claude, .codex].filter { Keychain.read($0.rawValue) != nil }) }
        .task(id: "\(kind)\(prefs.kind)\(prefs.ollamaModel)\(prefs.ollamaHost)") { try? await Task.sleep(nanoseconds: 400_000_000); if !Task.isCancelled { await check() } }
    }

    // MARK: the list

    var side: some View {
        VStack(alignment: .leading, spacing: 2) {
            head("Your plans"); row(.claude); row(.codex)
            head("Free"); row(.ollama)
            Spacer(minLength: 0)
        }.padding(.horizontal, 8).padding(.top, 8)
    }
    func head(_ s: String) -> some View {
        Text(s).font(.callout.weight(.semibold)).foregroundColor(Look.sub).padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
    }
    func row(_ k: EngineKind) -> some View {
        Button { picked = k; key = "" } label: {
            HStack(spacing: 8) {
                Image(systemName: k.icon).foregroundColor(Look.sub).frame(width: 18)
                Text(k.title).fontWeight(kind == k ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 4)
                if prefs.kind == k { Circle().fill(Look.live).frame(width: 8, height: 8) }
            }
            .padding(.horizontal, 8).frame(height: 32)
            .background(kind == k ? Look.raised : .clear, in: RoundedRectangle(cornerRadius: Look.corner, style: .continuous))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(prefs.kind == k ? "\(k.title), in use" : k.title).accessibilityAddTraits(kind == k ? .isSelected : [])
    }

    // MARK: the page

    var page: some View {
        VStack(alignment: .leading, spacing: 24) {
            Card {
                HStack(spacing: 12) {
                    Image(systemName: kind.icon).font(.title2).foregroundColor(Look.sub).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.title).font(.title3.weight(.semibold))
                        Text(kind.line).font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button { Task { await check() } } label: { Image(systemName: "arrow.clockwise").frame(width: 28, height: 28).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundColor(Look.sub).disabled(checking).help("Check again").accessibilityLabel("Check again")
                    if prefs.kind == kind { Label("In use", systemImage: "checkmark").font(.body.weight(.medium)).foregroundColor(Look.live) }
                    else { Button("Use") { prefs.kind = kind }.buttonStyle(MainButton(height: 28)).help("Fix with \(kind.title) from now on") }
                }.padding(12)
                ForEach(facts, id: \.0) { f in Rule(); Fact(f.0, f.1) }
            }
            if let t = trouble[kind], setup.busy == nil { Label(t, systemImage: "info.circle.fill").foregroundColor(Look.wait).fixedSize(horizontal: false, vertical: true) }
            if kind == .ollama { free } else { paid }
            if prefs.engine(kind).usesPlan, let u = board.usage {
                part(kind == .claude ? "Plan usage" : "Plan usage, for proofreading") { LimitBars(usage: u, prefs: prefs).padding(12) }
            }
        }
    }

    func part<V: View>(_ title: String, @ViewBuilder _ inside: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader); Card(inside) }
    }

    /// Only what the tool itself said. A line it did not answer is left out.
    var facts: [(String, String)] {
        if kind == .ollama {
            let away = prefs.ollamaHost == Ollama.github
            return [("Status", away ? "Starts on GitHub when there is work" : setup.running ? "Running" : "Not running"),
                    ("Downloaded", away ? nil : setup.running ? "\(setup.models.count) \(setup.models.count == 1 ? "model" : "models")" : nil),
                    ("Memory in this Mac", away ? nil : "\(LocalModel.macMemory) GB")].compactMap { f in f.1.map { (f.0, $0) } }
        }
        guard let a = about[kind] else { return [("Status", "Checking...")] }
        let own = keyed.contains(kind)
        return [("Status", a.version == nil ? "Not installed" : own ? "Ready" : a.signedIn == false ? "Not signed in" : a.signedIn == true ? "Signed in" : "Installed"),
                ("Version", a.version), ("Account", own ? "Your API key" : a.account), ("Plan", own ? "Paid by use" : a.plan), ("Checked", a.at.clock)].compactMap { f in f.1.map { (f.0, $0) } }
    }

    // MARK: Claude and Codex

    @ViewBuilder var paid: some View {
        part("Options") {
            Pick("Model", note: kind == .claude && prefs.claudeModel == EngineKind.auto ? "Picks Haiku, Sonnet or Opus for each issue." : nil) {
                if kind == .claude { Picker("Model", selection: $prefs.claudeModel) { ForEach(EngineKind.claude.models, id: \.self) { Text(EngineKind.title($0)).tag($0) } }.labelsHidden().fixedSize() }
                else { TextField("default", text: $prefs.codexModel).frame(width: 200) }
            }
            Rule()
            Pick("API key", note: "Only to pay by use, in place of the sign-in on this Mac.") {
                if keyed.contains(kind) { Text("In your Keychain").foregroundColor(Look.sub); Button("Remove") { Keychain.write(kind.rawValue, ""); keyed.remove(kind) }.buttonStyle(QuietButton(height: 28)) }
                else {
                    SecureField("Paste a key", text: $key).frame(width: 160)
                    Button("Save") { Keychain.write(kind.rawValue, key.trimmingCharacters(in: .whitespacesAndNewlines)); key = ""; keyed.insert(kind) }.buttonStyle(QuietButton(height: 28)).disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    // MARK: Samantha

    @ViewBuilder var free: some View {
        let mine = Ollama(host: prefs.ollamaHost, model: "").onThisMac, full = mine ? LocalModel.noRoom() : nil
        let away = prefs.ollamaHost == Ollama.github
        part("Models") {
            ForEach(LocalModel.samantha) { m in
                model(m.id, m.title, "\(m.detail) \(m.size).", blocked: full != nil || (mine && LocalModel.macMemory < m.memory)); Rule()
            }
            ForEach(setup.models.filter { id in !LocalModel.samantha.contains { $0.id == id } }, id: \.self) { id in model(id, id, "Already on that machine.", blocked: false); Rule() }
            HStack(spacing: 8) {
                TextField("Any other model, like llama3.2 or hf.co/you/model", text: $other)
                Button("Get") { get(other.trimmingCharacters(in: .whitespaces)); other = "" }.buttonStyle(QuietButton(height: 28)).disabled(other.isEmpty || setup.busy != nil || full != nil)
            }.padding(12)
        }
        if let b = setup.busy {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text(b == "ollama" ? "Installing Ollama" : "Downloading \(LocalModel.named(b)?.title ?? b)"); Spacer(); Text("\(Int(setup.share * 100))%").monospacedDigit(); Button("Stop") { setup.stop() }.buttonStyle(.link) }
                ProgressView(value: min(max(setup.share, 0), 1)).tint(Look.button)
            }
        }
        if let t = setup.trouble { Text(t).foregroundColor(Look.bad).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
        part("Options") {
            Pick("Runs on", note: away ? "A few minutes a fix. Public repos only." : nil) { Picker("Runs on", selection: Binding(get: { away }, set: { prefs.ollamaHost = $0 ? Ollama.github : Ollama.home })) { Text("My machine").tag(false); Text("GitHub").tag(true) }.labelsHidden().fixedSize() }
            if !away { Rule(); Pick("Ollama address") { TextField("", text: $prefs.ollamaHost).frame(width: 200).onSubmit { if prefs.ollamaHost.isEmpty { prefs.ollamaHost = Ollama.home }; Task { await check() } } } }
            Rule()
            Pick("Proofread by") { Picker("Proofread by", selection: $prefs.proof) { Text("Nobody").tag(""); ForEach(EngineKind.claude.models.filter { $0 != EngineKind.auto }, id: \.self) { Text("Claude \(EngineKind.title($0))").tag($0) } }.labelsHidden().fixedSize() }
            Rule()
            Pick("Reads at once") { Picker("Reads at once", selection: $prefs.context) { Text("About 6 files").tag(8192); Text("About 10 files").tag(16384); Text("The most, needs 32 GB").tag(32768) }.labelsHidden().fixedSize() }
        }
    }

    func model(_ id: String, _ title: String, _ detail: String, blocked: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: prefs.ollamaModel == id ? "largecircle.fill.circle" : "circle").foregroundColor(prefs.ollamaModel == id ? Look.accent : Look.sub)
            VStack(alignment: .leading, spacing: 4) { Text(title).fontWeight(.medium).lineLimit(1); Text(detail).font(.callout).foregroundColor(Look.sub).lineLimit(1) }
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

    /// Looking at Samantha must not start Ollama, so `missing`, which may, is only asked about the one in use.
    func check() async {
        let k = kind
        if board.isSample { about[k] = .sample; return }
        checking = true; defer { checking = false }
        trouble[k] = k == .ollama && prefs.kind != k ? nil : await prefs.engine(k).missing()
        if k == .ollama { await setup.look(prefs.ollamaHost) } else { about[k] = await About.read(k) }
    }
}

private extension EngineKind {
    var title: String { self == .ollama ? "Samantha" : name }
    var icon: String { switch self { case .claude: "sparkle"; case .codex: "chevron.left.forwardslash.chevron.right"; case .ollama: "desktopcomputer" } }
    var line: String { self == .ollama ? "Free and private, through Ollama. No account." : "Uses the \(name) sign-in on this Mac." }
}

/// Rows in one rounded box, with a `Rule` between them.
private struct Card<V: View>: View {
    let inside: V
    init(@ViewBuilder _ inside: () -> V) { self.inside = inside() }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { inside }.frame(maxWidth: .infinity, alignment: .leading)
            .background(Look.surface).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Look.line))
    }
}
private struct Rule: View { var body: some View { Rectangle().fill(Look.line).frame(height: 1).padding(.leading, 12) } }
private struct Fact: View {
    let name: String, value: String
    init(_ n: String, _ v: String) { name = n; value = v }
    var body: some View {
        HStack(spacing: 16) { Text(name); Spacer(minLength: 0); Text(value).foregroundColor(Look.sub).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
            .padding(.horizontal, 12).frame(minHeight: 36).accessibilityElement(children: .combine)
    }
}
/// A name on the left and its control on the right.
private struct Pick<V: View>: View {
    let name: String, note: String?, control: V
    init(_ n: String, note: String? = nil, @ViewBuilder _ c: () -> V) { name = n; self.note = note; control = c() }
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                if let note { Text(note).font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) { control }.fixedSize()
        }.padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 44)
    }
}
