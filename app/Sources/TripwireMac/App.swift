import SwiftUI
import TripwireCore

@main struct Main {
    @MainActor static func main() {
        if let i = CommandLine.arguments.firstIndex(of: "--shots") { Shots.run(to: CommandLine.arguments[i + 1]) } else { TripwireApp.main() }
    }
}

/// Quitting waits a moment, so no helper is left running and Samantha's machine is let go.
final class Quit: NSObject, NSApplicationDelegate {
    @MainActor static var board: Board?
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
    @StateObject private var board = Board()
    @StateObject private var prefs = Prefs()
    @State private var sweeping = false
    @State private var writing = false

    var body: some Scene {
        Window("Trippy", id: "main") {
            RootView(board: board, prefs: prefs, showSweep: $sweeping, showNew: $writing)
                .frame(minWidth: 860, minHeight: 520)
                .task { Quit.board = board; board.engineNow = { prefs.engine }; board.tokens = KeychainStore(); board.cli = { await Board.ghToken() }; await board.refresh(); sweepIfAsked()
                    await board.keepFresh()
                }
        }
        .defaultSize(width: 1160, height: 740)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appSettings) { Button("Sign Out of GitHub") { board.signOut() }.disabled(board.session != .signedIn) }
            CommandGroup(replacing: .newItem) {
                Button("New Issue...") { writing = true }.keyboardShortcut("n").disabled(board.repos.isEmpty)
                Button("Refresh") { Task { await board.refresh(all: true) } }.keyboardShortcut("r")
                Button("Sweep...") { sweeping = true }.keyboardShortcut(.return, modifiers: [.command, .shift]).disabled(board.sweeping != nil)
                Button("Stop Sweep") { board.stop() }.keyboardShortcut(".").disabled(board.sweeping == nil)
            }
        }
        Settings { SettingsView(prefs: prefs) }
    }

    /// `open -a Trippy --args --sweep owner/repo 5` starts on that repo, with the engine picked in Settings. `--sweep all` takes every
    /// project until nothing is left to try. Without it, a sweep that was cut off by quitting carries on.
    @MainActor func sweepIfAsked() {
        guard board.session == .signedIn, board.sweeping == nil else { return }
        let a = CommandLine.arguments
        var want = Board.leftOver()
        if let n = a.firstIndex(of: "--sweep"), a.count > n + 1 {
            let all = a[n + 1] == "all"
            want = (all ? nil : a[n + 1], a.count > n + 2 ? Int(a[n + 2]) ?? 1 : all ? .max : 1)
        }
        guard let want else { return }
        board.start(.init(repo: want.repo, limit: want.limit, width: prefs.width, openPRs: prefs.openPRs), engine: prefs.engine)
    }
}

@MainActor final class Prefs: ObservableObject {
    @AppStorage("engine") var kind: EngineKind = .ollama
    @AppStorage("claudeModel") var claudeModel = "sonnet"
    @AppStorage("codexModel") var codexModel = "default"
    @AppStorage("ollamaModel") var ollamaModel = LocalModel.samantha[0].id
    @AppStorage("ollamaHost") var ollamaHost = Ollama.home
    @AppStorage("context") var context = 16384
    @AppStorage("proof") var proof = ""          // the Claude model that reads a local fix, or nobody
    @AppStorage("notify") var notify = false
    @AppStorage("width") var width = 1
    @AppStorage("openPRs") var openPRs = false   // the free model is small, so look before it posts
    @AppStorage("autoMerge") var autoMerge = false
    enum After: Int { case hold, send, merge }
    var after: After {   // what happens to a fix that is ready
        get { !openPRs ? .hold : autoMerge ? .merge : .send }
        set { openPRs = newValue != .hold; autoMerge = newValue == .merge }
    }
    var engine: Engine {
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
