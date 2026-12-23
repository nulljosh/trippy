import Combine
import SwiftUI
import TripwireCore

/// Trippy --check <folder>: the real app with made-up issues. It turns background mode on, clicks its own menu bar item, closes and
/// reopens the window, and prints PASS or FAIL for each. Run it from a copy with its own bundle id, so it never touches real settings.
@MainActor enum Check {
    static var bad = 0
    static func say(_ ok: Bool, _ what: String) { print(ok ? "PASS" : "FAIL", what); if !ok { bad += 1 } }
    static func wait(_ s: Double = 0.8) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    static func named(_ s: String) -> [NSWindow] { NSApp.windows.filter { String(describing: type(of: $0)).contains(s) } }
    /// In the menu bar for real: macOS keeps the item's window around after it is taken out.
    static var inBar: Bool { named("NSStatusBarWindow").contains { w in w.responds(to: NSSelectorFromString("statusItem")) && (w.value(forKey: "statusItem") as? NSStatusItem)?.isVisible == true } }
    static var item: NSStatusBarButton? { named("NSStatusBarWindow").compactMap { find($0.contentView) }.first }
    static func find(_ v: NSView?) -> NSStatusBarButton? { v as? NSStatusBarButton ?? v?.subviews.lazy.compactMap { find($0) }.first }
    static var panel: NSWindow? { named("MenuBarExtraWindow").first { $0.isVisible } }

    static func picture(_ v: NSView?, _ name: String) {
        guard let v, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments.last! + "/\(name).png"))
    }

    static func run() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        let k = Keeper.shared; k.prefs.background = false; k.prefs.kind = .claude
        // Nobody wants a test on their screen.
        let veil = NotificationCenter.default.publisher(for: NSWindow.didUpdateNotification).sink { n in
            if let w = n.object as? NSWindow, Keeper.isMain(w) || String(describing: type(of: w)).contains("MenuBarExtraWindow") { w.alphaValue = 0 }
        }
        defer { veil.cancel() }
        NSApp.windows.filter(Keeper.isMain).forEach { $0.alphaValue = 0 }; await wait(1.5)
        guard Bundle.main.bundleIdentifier != "com.nulljosh.tripwire" else { print("FAIL run this from a copy with another bundle id"); exit(1) }
        say(k.windowShown, "the window opens"); say(NSApp.activationPolicy() == .regular, "it is in the Dock")
        say(!inBar, "nothing in the menu bar until it is turned on")
        k.badge(); say(NSApp.dockTile.badgeLabel == "\(k.board.openPulls)", "the Dock badge counts pull requests")
        k.prefs.badge = "issues"; await wait(); say(NSApp.dockTile.badgeLabel == "\(k.board.openIssues)", "and open issues when asked"); k.prefs.badge = "pulls"
        k.setBackground(true); await wait(1.5)
        say(inBar && item != nil, "the menu bar item appears"); say((item?.frame.width ?? 0) > 30, "with its ring and count"); picture(item, "item")
        NSApp.windows.first { Keeper.isMain($0) }?.close(); await wait()
        say(!k.windowShown, "the window closes"); say(NSApp.activationPolicy() == .accessory, "and leaves the Dock"); say(k.board.sweeping != nil, "the sweep goes on")
        item?.performClick(nil); await wait()
        say(panel != nil, "a click opens the panel"); picture(panel?.contentView, "panel")
        item?.performClick(nil); await wait(); say(panel == nil, "another click closes it")
        let took = NSApp.delegate?.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: false); await wait(1.2)
        print("     reopen answered", took as Any, "shown", k.windowShown, "policy", NSApp.activationPolicy().rawValue, "can open", k.openWindow != nil)
        say(k.windowShown && NSApp.activationPolicy() == .regular, "opening the app again brings the window back")
        k.board.stop(); say(k.board.paused, "Pause holds it"); say(!k.board.shouldCarryOn(), "and it does not start again by itself")
        k.board.carryOn(); say(!k.board.paused, "Carry On lets it go")
        k.setBackground(false); await wait(); say(!inBar, "turning it off takes the item away"); say(NSApp.activationPolicy() == .regular, "and it is back in the Dock")
        print(bad == 0 ? "ALL PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
    // MARK: nothing going on

    static let folder: String? = CommandLine.arguments.firstIndex(of: "--idle").flatMap { CommandLine.arguments.count > $0 + 1 ? CommandLine.arguments[$0 + 1] : nil }
    static var hidden: AnyCancellable?
    /// Before there is a window: no Dock icon and nothing to see.
    static func hide() {
        NSApp.setActivationPolicy(.prohibited)
        hidden = NotificationCenter.default.publisher(for: NSWindow.didUpdateNotification).sink { n in (n.object as? NSWindow)?.alphaValue = 0 }
    }
    static func cost(_ s: Double) async -> Double { let a = Meter.spent(), t = Date(); await wait(s); return (Meter.spent() - a) / Date().timeIntervalSince(t) }

    /// Trippy --idle [folder]: every page in the app's own window, which nobody sees, left alone. A page that keeps the processor busy with
    /// nothing going on draws itself over and over. With a folder, a copy of the real state.json, issues.json and apps.json is shown.
    static func idle() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard Bundle.main.bundleIdentifier != "com.nulljosh.tripwire" else { print("FAIL run this from a copy with another bundle id"); exit(1) }
        let k = Keeper.shared; await wait(3)
        guard let win = NSApp.windows.first(where: Keeper.isMain) else { print("FAIL no window"); exit(1) }
        func look(_ name: String, _ most: Double = 0.03) async {
            await wait(2)
            // What goes on around a page that is open for hours: news from GitHub, and the Mac turning dark.
            for n in 0..<6 {
                k.board.loading = n % 2 == 0; k.board.progress = "\(n)"; NSApp.appearance = NSAppearance(named: n % 4 < 2 ? .darkAqua : .aqua)
                win.setFrame(win.frame.insetBy(dx: n % 2 == 0 ? 20 : -20, dy: 0), display: true); await wait(0.15)
            }
            await wait(1.5); let used = await cost(2)
            say(used <= most, "\(name), \(Int(win.frame.width)) by \(Int(win.frame.height)), uses \(String(format: "%.1f", used * 100))% of a processor")
        }
        for (f, name) in [(Filter.apps, "App Store"), (.all, "Issues"), (.pulls, "Pull requests"), (.tests, "Tests")] {
            k.go = f
            for (w, h) in f == .apps ? [(1225.0, 1290.0), (900, 520), (1000, 740), (1160, 740), (1300, 900), (1500, 900)] : [(1160, 740)] {
                win.setFrame(NSRect(x: 0, y: 0, width: w, height: h), display: true); await look(name)
            }
        }
        k.go = .all; k.board.sweeping = "every repo"; k.board.total = 12
        for i in k.board.issues.prefix(3) { k.board.live[i.id] = Live() }
        await look("A sweep", 0.1)
        print(bad == 0 ? "ALL PASS" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
}
