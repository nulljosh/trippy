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

    var body: some Scene {
        Window("Tripwire", id: "main") {
            RootView(board: board, prefs: prefs, showSweep: $sweeping)
                .frame(minWidth: 860, minHeight: 520)
                .task { await connect() }
        }
        .defaultSize(width: 1160, height: 740)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Refresh") { Task { await board.load(); await board.checkPulls() } }.keyboardShortcut("r")
                Button("Sweep...") { sweeping = true }.keyboardShortcut(.return, modifiers: [.command, .shift]).disabled(board.sweeping != nil)
                Button("Stop Sweep") { board.stop() }.keyboardShortcut(".").disabled(board.sweeping == nil)
            }
        }
        Settings { SettingsView(prefs: prefs) }
    }

    func connect() async {
        guard board.github == nil else { return }
        guard let t = await Board.ghToken() else { board.trouble = "Sign in to GitHub first: run gh auth login in Terminal, then refresh."; return }
        do { try await board.signIn(t); await board.load(); await board.checkPulls() } catch { board.trouble = error.localizedDescription }
    }
}

@MainActor final class Prefs: ObservableObject {
    @AppStorage("engine") var kind: EngineKind = .claude
    @AppStorage("claudeModel") var claudeModel = "sonnet"
    @AppStorage("codexModel") var codexModel = "default"
    @AppStorage("ollamaModel") var ollamaModel = ""
    @AppStorage("ollamaHost") var ollamaHost = "http://localhost:11434"
    @AppStorage("width") var width = 1
    @AppStorage("openPRs") var openPRs = true
    var engine: Engine {
        switch kind {
        case .claude: Engine(kind: .claude, model: claudeModel, key: Keychain.read("claude"))
        case .codex: Engine(kind: .codex, model: codexModel.isEmpty ? "default" : codexModel, key: Keychain.read("codex"))
        case .ollama: Engine(kind: .ollama, model: ollamaModel, host: ollamaHost)
        }
    }
    var engineLabel: String { Engine(kind: kind, model: kind == .claude ? claudeModel : kind == .codex ? codexModel : ollamaModel.isEmpty ? "no model" : ollamaModel).label }
}

enum Keychain {
    static func q(_ n: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "Tripwire", kSecAttrAccount: n] }
    static func read(_ n: String) -> String? {
        var out: CFTypeRef?
        guard SecItemCopyMatching(q(n).merging([kSecReturnData: true]) { $1 } as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(decoding: d, as: UTF8.self)
    }
    static func write(_ n: String, _ v: String) {
        SecItemDelete(q(n) as CFDictionary)
        if !v.isEmpty { SecItemAdd(q(n).merging([kSecValueData: Data(v.utf8)]) { $1 } as CFDictionary, nil) }
    }
}
