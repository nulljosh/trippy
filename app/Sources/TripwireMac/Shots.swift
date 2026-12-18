import SwiftUI
import TripwireCore

/// Tripwire --shots <folder>: draws every screen with made-up issues into PNGs, light and dark, without showing a window.
@MainActor enum Shots {
    static func run(to folder: String) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let board = Board.sample(), prefs = Prefs(); prefs.kind = .claude
        for dark in [false, true] {
            let tag = dark ? "dark" : "light"
            shot(RootView(board: board, prefs: prefs, showSweep: .constant(false), repo: nil, picked: "you/harbour#12"), 1160, 740, dark, "\(folder)/window-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showSweep: .constant(false), repo: "you/harbour", picked: "you/harbour#9"), 860, 520, dark, "\(folder)/small-\(tag).png")
            shot(SweepSheet(board: board, prefs: prefs, repo: nil) {}, 440, 380, dark, "\(folder)/sweep-\(tag).png")
            shot(SettingsView(prefs: prefs), 440, 290, dark, "\(folder)/settings-\(tag).png")
        }
        shot(RootView(board: Board(store: nil), prefs: prefs, showSweep: .constant(false)), 1160, 740, false, "\(folder)/empty.png")
        exit(0)
    }

    static func shot<V: View>(_ v: V, _ w: CGFloat, _ h: CGFloat, _ dark: Bool, _ path: String) {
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
