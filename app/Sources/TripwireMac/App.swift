import SwiftUI
import TripwireCore

@main struct Main {
    @MainActor static func main() {
        if let i = CommandLine.arguments.firstIndex(of: "--shots") { Shots.run(to: CommandLine.arguments[i + 1]) }
        else if let i = CommandLine.arguments.firstIndex(of: "--seen") { Shots.seen(to: CommandLine.arguments[i + 1]) }
        else if let i = CommandLine.arguments.firstIndex(of: "--film") { Shots.film(to: CommandLine.arguments[i + 1], dark: CommandLine.arguments.last == "dark") } else { TripwireApp.main() }  // --check <folder> tries the menu bar and --idle looks for busy pages, see Check.swift
    }
}

/// Quitting waits a moment, so no helper is left running and Samantha's machine is let go.
final class Quit: NSObject, NSApplicationDelegate {
    @MainActor static var board: Board? = Keeper.shared.board
    @MainActor func applicationWillFinishLaunching(_ note: Notification) {
        if Keeper.idling { Check.hide(); return }
        Appearance.saved().apply()
        // Opened by macOS at login: straight to the menu bar.
        let e = NSAppleEventManager.shared().currentAppleEvent
        let login = e?.eventID == AEEventID(kAEOpenApplication) && e?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        Keeper.shared.startHidden = Keeper.shared.prefs.background && (login || CommandLine.arguments.contains("--hidden"))
        if Keeper.shared.startHidden { NSApp.setActivationPolicy(.accessory) }
    }
    @MainActor func applicationDidFinishLaunching(_ note: Notification) { Keeper.shared.start() }
    /// trippy://progress and the like open that page.
    @MainActor func application(_ app: NSApplication, open urls: [URL]) {
        if let page = urls.lazy.compactMap({ Filter(link: $0) }).first { Keeper.shared.go = page }
    }
    @MainActor func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { !Keeper.shared.prefs.background }
    @MainActor func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard Keeper.shared.prefs.background, !Keeper.shared.windowShown else { return true }
        Keeper.shared.show(); return false
    }
    @MainActor func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard let board = Self.board, board.sweeping != nil || !board.live.isEmpty else { return .terminateNow }
        Self.board = nil
        Task { await board.pause(); app.reply(toApplicationShouldTerminate: true) }
        Task { try? await Task.sleep(nanoseconds: 5_000_000_000); Shell.stopAll(); app.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    func applicationWillTerminate(_ note: Notification) { Shell.stopAll() }
}

struct TripwireApp: App {
    @NSApplicationDelegateAdaptor(Quit.self) private var quit
    @ObservedObject private var keeper = Keeper.shared
    @ObservedObject private var board = Keeper.shared.board
    @ObservedObject private var prefs = Keeper.shared.prefs
    @State private var writing = false
    @AppStorage("sidebar") private var sidebar = true

    var body: some Scene {
        Window("Trippy", id: "main") {
            RootView(board: board, prefs: prefs, showNew: $writing)
                .frame(minWidth: 900, minHeight: 520)
        }
        .defaultSize(width: 1160, height: 740)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(before: .sidebar) {
                Button(sidebar ? "Hide Sidebar" : "Show Sidebar") { withAnimation(.easeOut(duration: 0.2)) { sidebar.toggle() } }.keyboardShortcut("s", modifiers: [.command, .control])
                Divider()
                ForEach(Array(Filter.pages.enumerated()), id: \.offset) { n, f in Button(f.title) { keeper.go = f }.keyboardShortcut(KeyEquivalent(Character("\(n + 1)"))) }
                Divider()
            }
            CommandGroup(after: .appSettings) { Button("Sign Out of GitHub") { board.signOut() }.disabled(board.session != .signedIn) }
            CommandGroup(replacing: .newItem) {
                Button("New Issue...") { writing = true }.keyboardShortcut("n").disabled(board.repos.isEmpty)
                Button("Refresh") { Task { await board.refresh(all: true); await board.loadBuilds(); await board.loadApps() } }.keyboardShortcut("r")
                Button("Start") { keeper.startLoop() }.keyboardShortcut(.return, modifiers: [.command, .shift]).disabled(keeper.on || board.session != .signedIn)
                Button("Stop") { keeper.stopLoop() }.keyboardShortcut(".").disabled(!keeper.on)
                Button("Merge Everything That Passed") { Task { await board.mergeAll() } }.disabled(board.mergeable == 0)
            }
        }
        Settings { SettingsView(prefs: prefs, board: board) }
        MenuBarExtra(isInserted: Binding(get: { prefs.background }, set: { keeper.setBackground($0) })) { MenuPanel(board: board, prefs: prefs) } label: { MenuLabel(board: board) }
            .menuBarExtraStyle(.window)
    }
}

@MainActor final class Prefs: ObservableObject {
    @AppStorage("engine") var kind: EngineKind = .claude
    @AppStorage("claudeModel") var claudeModel = EngineKind.auto
    @AppStorage("codexModel") var codexModel = "default"
    @AppStorage("ollamaModel") var ollamaModel = LocalModel.samantha[0].id
    @AppStorage("ollamaHost") var ollamaHost = Ollama.home
    @AppStorage("context") var context = 16384
    @AppStorage("proof") var proof = ""          // the Claude model that reads a local fix, or nobody
    @AppStorage("notify") var notify = false
    @AppStorage("badge") var badge = "pulls"          // what the number on the Dock icon counts: pulls or issues
    @AppStorage("stopFive") var stopFive = 0          // percent of the limit; 0 lets Trippy decide
    @AppStorage("stopWeek") var stopWeek = 0
    @AppStorage("background") var background = false   // set through Keeper, which also looks after the login item
    @AppStorage("width") var width = 1
    @AppStorage("macShare") var share = "automatic"   // how much of this Mac, see Load.Share
    @AppStorage("houseRules") var rules = ""
    @AppStorage("gatherOff") private var gatherOff = false   // a sweep of every project also takes red tests and App Store rejections
    var gather: Bool { get { !gatherOff } set { gatherOff = !newValue } }
    @AppStorage("openPRs") var openPRs = false   // the free model is small, so look before it posts
    @AppStorage("autoMerge") var autoMerge = false
    @AppStorage("loop") var loop = false   // Start was pressed, and Stop was not
    init() {
        // Trippy used to start on the free model. Whoever has used it that way stays there rather than starting to spend a plan.
        let d = UserDefaults.standard
        if d.object(forKey: "engine") == nil, FileManager.default.fileExists(atPath: Board.defaultStore.path) { d.set(EngineKind.ollama.rawValue, forKey: "engine") }
        if d.string(forKey: "claudeModel") == "opus" { d.set(EngineKind.opus, forKey: "claudeModel") }
        if d.string(forKey: "proof") == "opus" { d.set(EngineKind.opus, forKey: "proof") }
    }
    enum After: Int { case hold, send, merge }
    var after: After {   // what happens to a fix that is ready
        get { !openPRs ? .hold : autoMerge ? .merge : .send }
        set { openPRs = newValue != .hold; autoMerge = newValue == .merge }
    }
    var engine: Engine { engine(kind) }
    func engine(_ kind: EngineKind) -> Engine {
        switch kind {
        case .claude: Engine(kind: .claude, model: claudeModel, key: Keychain.read("claude"))
        case .codex: Engine(kind: .codex, model: codexModel.isEmpty ? "default" : codexModel, key: Keychain.read("codex"))
        case .ollama: Engine(kind: .ollama, model: ollamaModel, host: ollamaHost, context: context, proof: proof.isEmpty ? nil : .init(model: proof, key: Keychain.read("claude")))
        }
    }
    /// Who reads a fix before it merges by itself.
    var reviewer: String { (engine.proof?.engine ?? engine).label }
    var engineLabel: String { Engine(kind: kind, model: kind == .claude ? claudeModel : kind == .codex ? codexModel : ollamaModel).label }
}

/// API keys for Claude and Codex, beside the GitHub sign-in.
enum Keychain {
    static func read(_ n: String) -> String? { KeychainStore(n).read() }
    static func write(_ n: String, _ v: String) { KeychainStore(n).write(v) }
}
