import SwiftUI
import TripwireCore

/// Trippy --shots <folder>: draws every screen with made-up issues into PNGs, light and dark, without showing a window.
@MainActor enum Shots {
    static func run(to folder: String) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let board = Board.sample(), prefs = Prefs(), was = prefs.kind; defer { prefs.kind = was }; prefs.kind = .claude
        for dark in [false, true] {
            let tag = dark ? "dark" : "light"
            shot(RootView(board: board, prefs: prefs, showSweep: .constant(false), showNew: .constant(false), picked: "you/harbour#12"), 1160, 740, dark, "\(folder)/window-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showSweep: .constant(false), showNew: .constant(false), filter: .repo("you/harbour"), picked: "you/harbour#9"), 860, 520, dark, "\(folder)/small-\(tag).png")
            let busy = Board.sample(sweeping: true)
            shot(RootView(board: busy, prefs: prefs, showSweep: .constant(false), showNew: .constant(false), picked: "you/ferry#31"), 1160, 740, dark, "\(folder)/sweeping-\(tag).png")
            shot(RootView(board: busy, prefs: prefs, showSweep: .constant(false), showNew: .constant(false)), 1160, 740, dark, "\(folder)/live-\(tag).png")
            shot(NewIssue(board: board, repo: nil) { _ in }, 480, 420, dark, "\(folder)/new-\(tag).png")
            shot(SweepSheet(board: board, prefs: prefs, repo: nil) {}, 440, nil, dark, "\(folder)/sweep-\(tag).png")
            prefs.kind = .ollama; shot(SettingsView(prefs: prefs, board: board), 480, nil, dark, "\(folder)/settings-\(tag).png"); prefs.kind = .claude
            shot(MenuPanel(board: busy, prefs: prefs).background(Look.bg), 340, nil, dark, "\(folder)/menu-\(tag).png")
            shot(MenuPanel(board: board, prefs: prefs).background(Look.bg), 340, nil, dark, "\(folder)/menu-idle-\(tag).png")
            shot(SettingsView(prefs: prefs, board: board), 480, nil, dark, "\(folder)/settings-claude-\(tag).png")
        }
        for dark in [false, true] {
            let out = Board(store: nil); out.session = .out
            shot(RootView(board: out, prefs: prefs, showSweep: .constant(false), showNew: .constant(false)), 1160, 740, dark, "\(folder)/signin-\(dark ? "dark" : "light").png")
        }
        let code = SignInFlow(); code.code = .sample
        shot(SignInPage(board: Board(store: nil), flow: code), 860, 520, false, "\(folder)/signin-code.png")
        shot(RootView(board: Board(store: nil), prefs: prefs, showSweep: .constant(false), showNew: .constant(false)), 1160, 740, false, "\(folder)/empty.png")
        prefs.kind = was; exit(0)
    }

    static func shot<V: View>(_ v: V, _ w: CGFloat, _ tall: CGFloat?, _ dark: Bool, _ path: String) {
        let h = tall ?? ceil(NSHostingView(rootView: v.frame(width: w)).fittingSize.height)
        let win = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: w, height: h), styleMask: [.borderless], backing: .buffered, defer: false)
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); win.appearance = NSApp.appearance
        let host = NSHostingView(rootView: v.frame(width: w, height: h).environment(\.colorScheme, dark ? .dark : .light))
        host.frame = NSRect(x: 0, y: 0, width: w, height: h)
        win.contentView = host
        for _ in 0..<6 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w * 2), pixelsHigh: Int(h * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: w, height: h)
        NSApp.appearance!.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print(path)
    }
}
