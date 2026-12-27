import SwiftUI
import TripwireCore
import TripwireStore

/// Trippy --shots <folder>: draws every screen with made-up issues into PNGs, light and dark, without showing a window.
@MainActor enum Shots {
    static func run(to folder: String) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        if CommandLine.arguments.contains("--mine") { mine(to: folder) }
        let board = Board.sample(), prefs = Prefs(), was = prefs.kind; defer { prefs.kind = was }; prefs.kind = .claude
        for dark in [false, true] {
            let tag = dark ? "dark" : "light"
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), picked: "you/harbour#12"), 1160, 740, dark, "\(folder)/window-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), filter: .repo("you/harbour"), picked: "you/harbour#9"), 900, 520, dark, "\(folder)/small-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), picked: "you/harbour#12"), 900, 520, dark, "\(folder)/smallest-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), picked: "you/harbour#3"), 1160, 740, dark, "\(folder)/question-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), filter: .tests), 1160, 740, dark, "\(folder)/tests-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), picked: "you/harbour#12", side: false), 1160, 740, dark, "\(folder)/noside-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), filter: .apps), 1160, 740, dark, "\(folder)/apps-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), filter: .progress), 1160, 665, dark, "\(folder)/progress-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), filter: .money), 1160, 860, dark, "\(folder)/money-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), filter: .money), 900, 640, dark, "\(folder)/money-small-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), filter: .launch), 1160, 900, dark, "\(folder)/launch-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), filter: .launch, opened: "1"), 1160, 1240, dark, "\(folder)/launch-words-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), filter: .launch), 900, 640, dark, "\(folder)/launch-small-\(tag).png")
            shot(LaunchPage(board: board).background(Look.bg), 440, 900, dark, "\(folder)/launch-phone-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), filter: .progress), 900, 520, dark, "\(folder)/progress-small-\(tag).png")
            shot(ProgressPage(tallies: board.tallies, left: board.left, span: .week).background(Look.bg), 560, 860, dark, "\(folder)/progress-week-\(tag).png")
            // For the site on a phone.
            shot(MoneyPage(sample: true).background(Look.bg), 440, 760, dark, "\(folder)/money-phone-\(tag).png")
            shot(ProgressPage(tallies: board.tallies, left: board.left).background(Look.bg), 440, 760, dark, "\(folder)/progress-phone-\(tag).png")
            shot(RootView(board: board, prefs: prefs, showNew: .constant(false), filter: .apps, app: board.apps.first { $0.stage == .draft }?.id ?? board.apps[0].id), 1160, 900, dark, "\(folder)/listing-\(tag).png")
            StorePage.opensOnWords = true; shot(RootView(board: board, prefs: prefs, showNew: .constant(false), filter: .apps, app: board.apps[0].id), 1160, 740, dark, "\(folder)/words-\(tag).png"); StorePage.opensOnWords = false
            let busy = Board.sample(sweeping: true)
            shot(RootView(board: busy, prefs: prefs, showNew: .constant(false), picked: "you/ferry#31"), 1160, 740, dark, "\(folder)/sweeping-\(tag).png")
            shot(RootView(board: busy, prefs: prefs, showNew: .constant(false)), 1160, 740, dark, "\(folder)/live-\(tag).png")
            shot(RootView(board: busy, prefs: prefs, showNew: .constant(false), filter: .tests), 1160, 740, dark, "\(folder)/testing-\(tag).png")
            shot(NewIssue(board: board, repo: nil) { _ in }, 480, 420, dark, "\(folder)/new-\(tag).png")
            shot(ModelPage(prefs: prefs, board: board, picked: .codex).coolGlass(), ModelPage.width, nil, dark, "\(folder)/settings-codex-\(tag).png")
            prefs.kind = .ollama; shot(SettingsView(prefs: prefs, board: board, only: .model), ModelPage.width, nil, dark, "\(folder)/settings-samantha-\(tag).png"); prefs.kind = .claude
            shot(MenuPanel(board: busy, prefs: prefs).background(Look.bg), 320, nil, dark, "\(folder)/menu-\(tag).png")
            shot(MenuPanel(board: board, prefs: prefs).background(Look.bg), 320, nil, dark, "\(folder)/menu-idle-\(tag).png")
            for p in SettingsView.Page.allCases { shot(SettingsView(prefs: prefs, board: board, only: p), p == .model ? ModelPage.width : 480, nil, dark, "\(folder)/settings-\(p.rawValue.lowercased())-\(tag).png") }
            let full = Board.crowd()
            shot(RootView(board: full, prefs: prefs, showNew: .constant(false)), 1160, 740, dark, "\(folder)/full-\(tag).png")
            shot(RootView(board: full, prefs: prefs, showNew: .constant(false), filter: .pulls), 1160, 740, dark, "\(folder)/pulls-\(tag).png")
        }
        for dark in [false, true] {
            let out = Board(store: nil); out.session = .out
            shot(RootView(board: out, prefs: prefs, showNew: .constant(false)), 1160, 740, dark, "\(folder)/signin-\(dark ? "dark" : "light").png")
        }
        let code = SignInFlow(); code.code = .sample
        shot(SignInPage(board: Board(store: nil), flow: code), 860, 520, false, "\(folder)/signin-code.png")
        shot(RootView(board: Board(store: nil), prefs: prefs, showNew: .constant(false)), 1160, 740, false, "\(folder)/empty.png")
        prefs.kind = was; exit(0)
    }

    /// Trippy --shots <folder> --mine: the pages with the real account in them. It reads GitHub, and keeps to a copy of the app's files in
    /// <folder>/data, so the app that is running is left alone.
    static func mine(to folder: String) {
        let board = Board(store: URL(fileURLWithPath: folder + "/data/state.json")), prefs = Prefs()
        var ready = false
        Task { @MainActor in
            if let t = await Board.ghToken() { board.github = GitHub(token: t); await board.loadBuilds(); await board.tally() }
            await board.loadApps(); await LaunchBook.shared.load(board)   // reads Money too
            board.session = .signedIn; ready = true
        }
        while !ready { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        print(board.outlook.0, "|", board.outlook.1); for l in board.left { print(l.count, l.pile, l.note) }
        for dark in [false, true] {
            for (f, name) in [(Filter.progress, "progress"), (.tests, "tests"), (.apps, "apps"), (.money, "money"), (.launch, "launch")] {
                shot(RootView(board: board, prefs: prefs, showNew: .constant(false), filter: f), 1440, 1520, dark, "\(folder)/mine-\(name)-\(dark ? "dark" : "light").png")
            }
        }
        shot(ProgressPage(tallies: board.tallies, left: board.left, span: .week).background(Look.bg), 800, 1000, true, "\(folder)/mine-week.png")
        // One app's store page, with time to read it from Apple.
        for a in board.apps.filter({ a in ["Plain", "Talli"].contains { a.name.hasPrefix($0) } }) { shot(RootView(board: board, prefs: prefs, showNew: .constant(false), filter: .apps, app: a.id), 1440, 1520, false, "\(folder)/mine-app-\(board.short(a)).png", wait: 25) }
        exit(0)
    }

    /// Trippy --seen <folder>: the same screens in real windows on the screen, photographed the way a person sees them. Glass is only
    /// drawn there: into a bitmap, macOS 26 leaves its buttons out and blanks the page behind a tinted one. Made for GitHub's Macs.
    static func seen(to folder: String) {
        setvbuf(stdout, nil, _IOLBF, 0); NSApplication.shared.setActivationPolicy(.regular)
        let board = Board.sample(), prefs = Prefs(), was = prefs.kind; prefs.kind = .claude
        let out = Board(store: nil); out.session = .out
        func look<V: View>(_ v: V, _ w: CGFloat, _ tall: CGFloat?, _ dark: Bool, _ name: String) {
            print("drawing \(name)")
            guard let win = stage(v, w, tall, dark).window else { return }
            win.setFrameOrigin(NSPoint(x: 40, y: 40)); win.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(win.windowNumber)", "\(folder)/seen-\(name)-\(dark ? "dark" : "light").png"]
            try? p.run(); p.waitUntilExit(); win.orderOut(nil)
        }
        for dark in [false, true] {
            look(RootView(board: board, prefs: prefs, showNew: .constant(false), picked: "you/harbour#12"), 1000, 680, dark, "window")
            look(MenuPanel(board: board, prefs: prefs).background(Look.bg), 320, nil, dark, "menu")
        }
        for dark in [false, true] { look(SignInPage(board: out), 860, 520, dark, "signin-alone") }
        for dark in [false, true] { look(RootView(board: out, prefs: prefs, showNew: .constant(false)), 1000, 680, dark, "signin") }
        prefs.kind = was; exit(0)
    }

    static func shot<V: View>(_ v: V, _ w: CGFloat, _ tall: CGFloat?, _ dark: Bool, _ path: String, wait: Double = 0) {
        let host = stage(v, w, tall, dark), until = Date().addingTimeInterval(wait)
        while Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        for _ in 0..<6 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
        host.window?.makeFirstResponder(nil)   // a field being typed in is left out of a bitmap
        snap(host, path); print(path)
    }

    /// A window nobody sees, with the view in it.
    static func stage<V: View>(_ v: V, _ w: CGFloat, _ tall: CGFloat?, _ dark: Bool) -> NSView {
        let h = tall ?? ceil(NSHostingView(rootView: v.frame(width: w)).fittingSize.height)
        let win = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: w, height: h), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false; kept.append(win)
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); win.appearance = NSApp.appearance
        let host = NSHostingView(rootView: v.frame(width: w, height: h).environment(\.colorScheme, dark ? .dark : .light))
        host.frame = NSRect(x: 0, y: 0, width: w, height: h)
        win.contentView = host
        return host
    }
    static var kept: [NSWindow] = []

    static func snap(_ host: NSView, _ path: String) {
        let w = host.bounds.width, h = host.bounds.height
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w * 2), pixelsHigh: Int(h * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: w, height: h)
        NSApp.appearance!.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    // MARK: the film

    /// Trippy --film <folder> <dark or light>: one made-up issue from picked up to merged, a picture for every eighth of a second.
    /// app/film.sh turns them into the README's GIFs.
    static func film(to folder: String, dark: Bool) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let b = Board.sample(sweeping: true), prefs = Prefs(), was = prefs.kind; prefs.kind = .claude
        let id = "you/ferry#31", i = b.issues.first { $0.id == id }!, diff = b.live[id]!.diff.components(separatedBy: "\n")
        let others = b.live.filter { $0.key != id }.mapValues { Date().timeIntervalSince($0.began) }
        let speed = 22.0, start = b.done   // seconds on the clock for each second of film
        func scene(_ t: Double) {
            for (o, ago) in others { b.live[o]?.began = Date().addingTimeInterval(-(ago + t * speed)); b.live[o]?.stepBegan = Date().addingTimeInterval(-(40 + t * speed)) }
            guard t < 8.6 else {
                if b.live[id] != nil {
                    b.live[id] = nil; b.done = [id] + start
                    var p = b.record(b.issues[0]).patch!; p.files = ["Sources/Search.swift"]; p.diff = diff.joined(separator: "\n")
                    p.summary = "Searching for Jose did not find José, because accents counted as different letters. Names are now compared without accents or capitals. To check, search for jose."
                    b.set(i) { $0.patch = p }
                    b.progress = "3 fixed, 1 parked, 3 in progress, 5 waiting"
                }
                b.pulls[id] = b.pulls["you/harbour#9"]; b.pulls[id]?.checks = t < 10.2 ? .running : .passed
                b.set(i) { $0.stage = t < 11.2 ? .pr : .merged; $0.pr = URL(string: "https://github.com/you/ferry/pull/32") }
                return
            }
            let lines: [(Double, String)] = [(0, "Getting the code"), (1.2, "Claude Code (Sonnet) is on it"), (1.8, "Read Sources/Search.swift"), (2.4, "Read Tests/SearchTests.swift"), (3, "Edited Sources/Search.swift"), (7.4, "Opening the pull request")]
            b.logs[id] = lines.filter { $0.0 <= t }.map(\.1)
            var l = Live(began: Date().addingTimeInterval(-t * speed), steps: [.code, .write, .send])
            let from = t < 1.2 ? 0 : t < 7.4 ? 1.2 : 7.4
            l.step = from == 0 ? .code : from < 7 ? .write : .send; l.stepBegan = Date().addingTimeInterval(-(t - from) * speed)
            l.diff = t < 3 ? "" : diff.prefix(4 + Int((t - 3) / 0.45)).joined(separator: "\n")
            b.live[id] = l
        }
        scene(0)
        let window = stage(RootView(board: b, prefs: prefs, showNew: .constant(false), picked: id), 1160, 740, dark)
        // The panel gets shorter when an issue is done, so it sits on a page of its first height.
        let tall = ceil(NSHostingView(rootView: MenuPanel(board: b, prefs: prefs).frame(width: 320)).fittingSize.height)
        let menu = stage(VStack(spacing: 0) { MenuPanel(board: b, prefs: prefs); Spacer(minLength: 0) }.frame(width: 320, height: tall).background(Look.bg), 320, tall, dark)
        for _ in 0..<6 { window.layoutSubtreeIfNeeded(); menu.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
        for f in 0..<104 {
            scene(Double(f) / 8)
            RunLoop.main.run(until: Date().addingTimeInterval(0.06)); window.layoutSubtreeIfNeeded(); menu.layoutSubtreeIfNeeded()
            let n = String(format: "%03d", f); snap(window, "\(folder)/window-\(n).png"); snap(menu, "\(folder)/menu-\(n).png")
        }
        tour(to: folder, dark: dark, prefs)
        prefs.kind = was; exit(0)
    }

    /// The rest of the film: pull requests, red tests, an app Apple turned down, its fix, its search words, and the menu bar.
    static func tour(to folder: String, dark: Bool, _ prefs: Prefs) {
        let b = Board.sample(), app = b.apps[0], t0 = Board.title(app, app.latest[0])
        var from = 0
        func film(_ v: some View, _ frames: Int, _ step: (Double) -> Void) {
            let host = stage(v, 1160, 740, dark); step(0)
            for _ in 0..<8 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
            host.window?.makeFirstResponder(nil)
            for f in 0..<frames {
                step(Double(f) / 8); RunLoop.main.run(until: Date().addingTimeInterval(0.06)); host.layoutSubtreeIfNeeded()
                snap(host, "\(folder)/tour-\(String(format: "%03d", from + f)).png")
            }
            host.window?.contentView = nil; from += frames
        }
        func root(_ f: Filter, _ picked: String? = nil) -> RootView { RootView(board: b, prefs: prefs, showNew: .constant(false), filter: f, picked: picked, app: StorePage.opensOnWords ? b.apps[0].id : nil) }
        film(root(.pulls, "you/harbour#9"), 20) { _ in }
        film(root(.tests), 20) { _ in }
        film(root(.progress), 24) { _ in }
        film(root(.money), 24) { _ in }
        film(root(.launch), 24) { _ in }
        film(root(.apps), 24) { _ in }
        let i = Issue(repo: "you/harbour", number: 41, title: t0, body: b.rejections["1"]!.said, author: "you", updated: Date())
        b.issues.insert(i, at: 0)
        let diff = """
        diff --git a/Harbour/Info.plist b/Harbour/Info.plist
        @@ -22,6 +22,6 @@
             <key>NSLocationWhenInUseUsageDescription</key>
        -    <string>Harbour needs your location.</string>
        +    <string>Harbour uses your location to show the tide at the nearest
        +    station. For example, on a beach it opens on that beach's times.</string>
             <key>UILaunchScreen</key>
        """.components(separatedBy: "\n")
        let lines: [(Double, String)] = [(0, "Getting the code"), (0.6, "Claude Code (Sonnet) is on it"), (1, "Read Harbour/Info.plist"), (1.6, "Edited Harbour/Info.plist")]
        film(root(.apps, i.id), 36) { t in
            b.set(i) { $0.stage = .working }; b.logs[i.id] = lines.filter { $0.0 <= t }.map(\.1)
            var l = Live(began: Date().addingTimeInterval(-t * 22), steps: [.code, .write, .send]); l.step = t < 0.6 ? .code : .write; l.stepBegan = l.began
            l.diff = t < 1.6 ? "" : diff.prefix(4 + Int((t - 1.6) / 0.3)).joined(separator: "\n"); b.live[i.id] = l
        }
        b.live[i.id] = nil; b.set(i) { $0.stage = .pr }
        StorePage.opensOnWords = true
        film(root(.apps), 34) { t in if t >= 1.6 { b.sampleWords = "sailing,boat,tides,marine,moon,surf,fishing,beach,coast,weather,wind,swell,anchor,knots,nautical" } }
        // Last, the menu bar panel, over the window it belongs to.
        let busy = Board.sample(sweeping: true)
        film(ZStack(alignment: .topTrailing) {
            RootView(board: busy, prefs: prefs, showNew: .constant(false)).overlay(Color.black.opacity(dark ? 0.45 : 0.18))
            MenuPanel(board: busy, prefs: prefs).frame(width: 320).background(Look.bg).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).shadow(color: .black.opacity(0.35), radius: 24, y: 8).padding(20)
        }, 26) { _ in }
    }
}
