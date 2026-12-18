import SwiftUI
import TripwireCore

@main struct Main {
    @MainActor static func main() {
        if let i = CommandLine.arguments.firstIndex(of: "--shots") { Shots.run(to: CommandLine.arguments[i + 1]) } else { TripwireApp.main() }
    }
}

struct TripwireApp: App {
    @StateObject private var board = Board()
    @StateObject private var prefs = Prefs()
    @State private var sweeping = false
    @State private var writing = false

    var body: some Scene {
        Window("Tripwire", id: "main") {
            RootView(board: board, prefs: prefs, showSweep: $sweeping, showNew: $writing)
                .frame(minWidth: 860, minHeight: 520)
                .task { board.tokens = KeychainStore(); board.cli = { await Board.ghToken() }; await board.refresh() }
        }
        .defaultSize(width: 1160, height: 740)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appSettings) { Button("Sign Out of GitHub") { board.signOut() }.disabled(board.session != .signedIn) }
            CommandGroup(replacing: .newItem) {
                Button("New Issue...") { writing = true }.keyboardShortcut("n").disabled(board.repos.isEmpty)
                Button("Refresh") { Task { await board.refresh() } }.keyboardShortcut("r")
                Button("Sweep...") { sweeping = true }.keyboardShortcut(.return, modifiers: [.command, .shift]).disabled(board.sweeping != nil)
                Button("Stop Sweep") { board.stop() }.keyboardShortcut(".").disabled(board.sweeping == nil)
            }
        }
        Settings { SettingsView(prefs: prefs) }
    }
}

@MainActor final class Prefs: ObservableObject {
    @AppStorage("engine") var kind: EngineKind = .ollama
    @AppStorage("claudeModel") var claudeModel = "sonnet"
    @AppStorage("codexModel") var codexModel = "default"
    @AppStorage("ollamaModel") var ollamaModel = LocalModel.samantha[0].id
    @AppStorage("ollamaHost") var ollamaHost = Ollama.home
    @AppStorage("context") var context = 16384
    @AppStorage("notify") var notify = false
    @AppStorage("width") var width = 1
    @AppStorage("openPRs") var openPRs = false   // the free model is small, so look before it posts
    var engine: Engine {
        switch kind {
        case .claude: Engine(kind: .claude, model: claudeModel, key: Keychain.read("claude"))
        case .codex: Engine(kind: .codex, model: codexModel.isEmpty ? "default" : codexModel, key: Keychain.read("codex"))
        case .ollama: Engine(kind: .ollama, model: ollamaModel, host: ollamaHost, context: context)
        }
    }
    var engineLabel: String { Engine(kind: kind, model: kind == .claude ? claudeModel : kind == .codex ? codexModel : ollamaModel).label }
}

/// API keys for Claude and Codex, beside the GitHub sign-in.
enum Keychain {
    static func read(_ n: String) -> String? { KeychainStore(n).read() }
    static func write(_ n: String, _ v: String) { KeychainStore(n).write(v) }
}
