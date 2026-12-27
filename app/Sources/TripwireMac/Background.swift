import Combine
import ServiceManagement
import SwiftUI
import TripwireCore

/// Everything that goes on whether or not the window is open: signing in, reading the list, watching pull requests, and, when it is turned
/// on in Settings, taking up new issues from the menu bar.
@MainActor final class Keeper: ObservableObject {
    static let shared = Keeper()
    static let idling = CommandLine.arguments.contains("--idle"), checking = CommandLine.arguments.contains("--check") || idling
    let board = Keeper.idling ? Check.folder.map { Board(store: URL(fileURLWithPath: $0 + "/state.json")) } ?? .sample() : Keeper.checking ? Board.sample(sweeping: true) : Board(), prefs = Prefs()
    /// Handed over by the menu bar item, which is the only view there is when the window is closed.
    var openWindow: OpenWindowAction?
    var window: NSWindow?
    var startHidden = false
    @Published var go: Filter?   // a page picked in the menu
    @Published var loginNote: String?   // why it will not open at login
    private var awake: NSObjectProtocol?
    private var hearing: Set<AnyCancellable> = []
    private var owed = true   // the sweep this launch asked for, or one cut off by quitting, has not had its turn yet

    func start() {
        if Self.checking { listen(); if Self.idling { board.session = .signedIn }; Task { if Self.idling { await Check.idle() } else { await Check.run() } }; return }
        board.mac.localModel = { [prefs] in prefs.engine.kind == .ollama && !prefs.engine.onGitHub }
        board.mac.start(prefs.share)
        MoneyBook.shared.show()   // the Money page has its last numbers before anyone opens it
        Task { await MoneyBook.shared.load(sample: false) }
        board.tokens = KeychainStore(); board.cli = { await Board.ghToken() }; board.engineNow = { [prefs] in prefs.engine }
        Task { await board.refresh(); await takeAsked(); await board.keepFresh { [weak self] in Task { await self?.takeAsked() } } }
        Task {   // open pull requests change on GitHub while the app just sits there
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 90_000_000_000); await board.checkPulls() }
        }
        // Turned on somewhere other than the switch, or the login item was never made. Taking it out of System Settings later sticks.
        if prefs.background, !UserDefaults.standard.bool(forKey: "loginAsked") { addToLogin() }
        listen()
        // `open -a Trippy --args --connect` starts the sign-ins that are missing, one after the other. The browser still asks before anything is allowed.
        if CommandLine.arguments.contains("--connect") {
            Task {
                await board.refresh()
                await LaunchBook.shared.connect(board); await MoneyBook.shared.connect()
            }
        }
        Task { while !Task.isCancelled { await Update.shared.look(olderThan: 6 * 3600); try? await Task.sleep(nanoseconds: 3_600_000_000_000) } }
    }

    private func listen() {
        board.objectWillChange.debounce(for: .milliseconds(500), scheduler: RunLoop.main).sink { [weak self] _ in self?.badge() }.store(in: &hearing)
        prefs.objectWillChange.debounce(for: .milliseconds(100), scheduler: RunLoop.main).sink { [weak self] _ in self?.badge() }.store(in: &hearing)
        board.$sweeping.removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] in self?.changed($0) }.store(in: &hearing)
        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification).sink { [weak self] n in
            guard let self, Self.isMain(n.object as? NSWindow), self.prefs.background else { return }
            NSApp.setActivationPolicy(.accessory)
        }.store(in: &hearing)
        NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification).sink { n in
            if Self.isMain(n.object as? NSWindow), NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        }.store(in: &hearing)
    }

    /// Start and Stop: one switch for everything. While it is on, Trippy goes round and round: issues, failing tests, what Apple turned
    /// down, and merging when Settings allows it. It stays on after a restart.
    var on: Bool { on(board) }
    /// The pictures have a board of their own, which only knows whether it is working.
    func on(_ b: Board) -> Bool { b.sweeping != nil || b.greening || (b === board && !b.paused && (prefs.loop || prefs.background)) }
    func startLoop() {
        guard board.session == .signedIn else { return }
        prefs.loop = true; board.carryOn()
        if prefs.gather, board.projects.contains(where: { $0.pile == .failing }) { board.startGreen(width: prefs.width, openPRs: prefs.openPRs) }
        carryOn()
        Task { await board.refresh(); carryOn() }
    }
    func stopLoop() { prefs.loop = false; owed = false; board.stopGreen(); board.stop() }

    /// What this launch still owes goes first, then what the iPhone asked for, then whatever else is waiting.
    func takeAsked() async {
        sweepIfAsked()
        if let want = await board.takeSwitch() { if want { startLoop() } else { stopLoop() } }
        await board.takeAsked(width: prefs.width, openPRs: prefs.openPRs, engine: prefs.engine)
        carryOn()
    }

    /// Whatever is waiting gets taken up, as long as Trippy is on.
    func carryOn() {
        board.resumeGreen(width: prefs.width, openPRs: prefs.openPRs)
        guard prefs.background || prefs.loop, board.shouldCarryOn() else { return }
        board.start(.init(repo: nil, width: prefs.width, openPRs: prefs.openPRs), engine: prefs.engine)
    }

    /// `open -a Trippy --args --sweep owner/repo 5` starts on that repo, with the engine picked in Settings. `--sweep all` takes every
    /// project until nothing is left to try. Without it, a sweep that was cut off by quitting carries on. Either one starts once,
    /// at the first look that finds someone signed in and the list read, which can be minutes after opening. Stop calls it off.
    func sweepIfAsked() {
        guard owed, board.session == .signedIn, board.loadedAt != nil else { return }
        owed = false
        guard board.sweeping == nil else { return }
        let a = CommandLine.arguments
        var want = Board.leftOver()
        if let n = a.firstIndex(of: "--sweep"), a.count > n + 1 {
            let all = a[n + 1] == "all"
            want = (all ? nil : a[n + 1], a.count > n + 2 ? Int(a[n + 2]) ?? 1 : all ? .max : 1)
        }
        guard let want else { return }
        board.start(.init(repo: want.repo, limit: want.limit, width: prefs.width, openPRs: prefs.openPRs), engine: prefs.engine)
    }

    private func changed(_ sweeping: String?) {
        if sweeping != nil {
            // Without this macOS slows down an app that has no window.
            if awake == nil { awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Fixing issues") }
        } else {
            if let awake { ProcessInfo.processInfo.endActivity(awake) }; awake = nil
            if !prefs.background, !prefs.loop { NSApp.requestUserAttention(.informationalRequest) }
            Notes.say(on ? "Finished a round" : "Trippy stopped", board.trouble ?? board.progress)
        }
    }

    /// Turned on or off in Settings, or off by dragging the item out of the menu bar.
    func setBackground(_ on: Bool) {
        guard on != prefs.background else { return }
        prefs.background = on; loginNote = nil
        if on { addToLogin() } else { if !Self.checking { try? SMAppService.mainApp.unregister() }; UserDefaults.standard.removeObject(forKey: "loginAsked") }
        if on { board.carryOn(); carryOn() } else { NSApp.setActivationPolicy(.regular) }
    }

    func addToLogin() {
        if Self.checking { return }
        do { try SMAppService.mainApp.register(); UserDefaults.standard.set(true, forKey: "loginAsked"); NSLog("login item added, status %ld", SMAppService.mainApp.status.rawValue) }
        catch { loginNote = "It keeps running, but it could not add itself to your login items. Add it in System Settings, General, Login Items."; NSLog("login item failed: %@", "\(error)") }
    }

    /// The number on the Dock icon.
    func badge() {
        let n = prefs.badge == "issues" ? board.openIssues : board.openPulls, s = n > 0 && board.session != .out ? "\(n)" : nil
        if NSApp.dockTile.badgeLabel != s { NSApp.dockTile.badgeLabel = s }
    }

    static func isMain(_ w: NSWindow?) -> Bool { w?.identifier?.rawValue.hasPrefix("main") == true }
    var windowShown: Bool { NSApp.windows.contains { Self.isMain($0) && ($0.isVisible || $0.isMiniaturized) } }

    func show() {
        NSApp.setActivationPolicy(.regular)
        openWindow?(id: "main")
        // The window is kept after it closes, so it can come back even if SwiftUI does not bring it.
        if !windowShown { window?.makeKeyAndOrderFront(nil) }
        if !Self.checking { NSApp.activate(ignoringOtherApps: true) }
    }
}

/// The item itself: the mark when it waits, a ring that fills and a count while it works.
struct MenuLabel: View {
    @ObservedObject var board: Board
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: Self.icon(share: board.sweeping == nil || board.resting != nil ? nil : board.share))
            if board.sweeping != nil, board.resting == nil, board.total > 0 { Text("\(board.done.count)/\(board.total)").monospacedDigit() }
        }
        .accessibilityLabel(board.sweeping == nil ? "Trippy" : "Trippy, \(board.done.count) of \(board.total) done")
        .onAppear { Keeper.shared.openWindow = openWindow }
    }

    /// Drawn as a template, so macOS colours it for a light or dark menu bar.
    static func icon(share: Double?) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { r in
            NSColor.black.set()
            if let share {
                let c = NSPoint(x: r.midX, y: r.midY)
                let ring = NSBezierPath(ovalIn: r.insetBy(dx: 3, dy: 3)); ring.lineWidth = 2.5; NSColor.black.withAlphaComponent(0.3).setStroke(); ring.stroke()
                let arc = NSBezierPath(); arc.lineWidth = 2.5; arc.lineCapStyle = .round
                arc.appendArc(withCenter: c, radius: 6, startAngle: -90, endAngle: -90 + 360 * min(1, max(0.04, share)))
                NSColor.black.setStroke(); arc.stroke()
            } else {   // brand/mark.svg on an 18 point tile
                let p = NSBezierPath(); p.lineWidth = 1.9; p.lineCapStyle = .round
                for (a, b) in [((440, 236), (352, 788)), ((672, 236), (584, 788)), ((236, 412), (788, 412)), ((236, 612), (788, 612))] as [((CGFloat, CGFloat), (CGFloat, CGFloat))] {
                    func at(_ q: (CGFloat, CGFloat)) -> NSPoint { NSPoint(x: 9 + (q.0 - 512) * 0.0225, y: 9 + (q.1 - 512) * 0.0225) }
                    p.move(to: at(a)); p.line(to: at(b))
                }
                p.stroke()
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}

/// What drops down from it.
struct MenuPanel: View {
    @ObservedObject var board: Board
    @ObservedObject var prefs: Prefs
    var show: () -> Void = { Keeper.shared.show() }

    var title: String {
        if board.session == .out { return "Signed out" }
        if board.resting != nil { return "Resting" }
        if board.sweeping != nil { return "Fixing issues" }
        return !Keeper.shared.on(board) ? "Stopped" : board.trouble != nil ? "Waiting to try again" : "Watching for new issues"
    }
    var line: String {
        if board.session == .out { return "Open Trippy to sign in to GitHub." }
        if board.sweeping != nil { return board.progress }
        if let t = board.trouble { return t }
        let n = board.waiting(in: nil).count
        return n == 0 ? "Nothing left to try." : "\(n) \(n == 1 ? "issue" : "issues") to try."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                Text(line).font(.callout).foregroundColor(Look.sub).monospacedDigit().lineLimit(4).fixedSize(horizontal: false, vertical: true)
                if board.sweeping != nil, board.total > 0 { SweepBar(board: board) }
            }
            if !board.live.isEmpty { VStack(alignment: .leading, spacing: 12) { ForEach(going, id: \.self) { row($0) } } }
            if let u = board.usage, prefs.engine.usesPlan { LimitBars(usage: u, prefs: prefs) }
            buttons
        }
        .padding(16).frame(width: 320).foregroundColor(Look.text).tint(Look.accent)
    }

    /// The oldest five, so rows do not jump about.
    var going: [String] { Array(board.going.prefix(5)) }

    func row(_ id: String) -> some View {
        let l = board.live[id] ?? Live(), name = (id.split(separator: "/").last ?? "").replacingOccurrences(of: "#", with: " #")
        let doing: String = board.logs[id]?.last ?? l.step.words
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(board.issues.first { $0.id == id }?.shown ?? id).lineLimit(1)
                Text(name + ", " + doing).font(.callout).foregroundColor(Look.sub).lineLimit(1)
            }
            Spacer(minLength: 0)
            Clock(began: l.began)
        }
    }

    var buttons: some View {
        HStack(spacing: 8) {
            Button("Open Trippy", action: show).buttonStyle(MainButton())
            if board.session != .out { RunButton(board: board, prefs: prefs, main: false) }
            Spacer(minLength: 0)
            Menu { Button("Settings...") { openSettings() }; Button("Quit Trippy") { NSApp.terminate(nil) } } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundColor(Look.sub).accessibilityLabel("More")
        }
    }
}

/// The one button that runs Trippy. The same on every page and in the menu bar.
struct RunButton: View {
    @ObservedObject var board: Board
    @ObservedObject var prefs: Prefs
    var main = true
    var body: some View {
        if Keeper.shared.on(board) { Button("Stop") { Keeper.shared.stopLoop() }.buttonStyle(QuietButton()).help("Stop everything Trippy is doing") }
        else {
            let b = Button("Start") { Keeper.shared.startLoop() }.disabled(board.session != .signedIn).help("Fix issues, failing tests and App Store rejections until nothing is left")
            if main { b.buttonStyle(MainButton()) } else { b.buttonStyle(QuietButton()) }
        }
    }
}

/// How full the Claude plan is, with a mark where Trippy stops.
struct LimitBars: View {
    let usage: Usage
    @ObservedObject var prefs: Prefs
    var why = false   // Settings also says what the numbers are doing to the work
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { t in
            VStack(alignment: .leading, spacing: 12) {
                if let w = usage.five { bar("5-hour limit", w, prefs.stopFive == 0 ? Board.stops.five : prefs.stopFive, t.date) }
                if let w = usage.week { bar("Weekly limit", w, prefs.stopWeek == 0 ? Board.stops.week : prefs.stopWeek, t.date) }
                if why, prefs.stopWeek == 0, usage.ahead(now: t.date) { Text("Using the week up early, so smaller models go first.").font(.callout).foregroundColor(Look.sub) }
            }
        }
    }
    func bar(_ name: String, _ w: Usage.Window, _ stop: Int, _ now: Date) -> some View {
        let used = w.share(now), n = Int((used * 100).rounded())
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.callout)
                Spacer(minLength: 8)
                Text(now >= w.resets ? "0%" : "\(n)%, resets \(w.resets.clock)").font(.callout.monospacedDigit()).foregroundColor(Look.sub)
            }
            FillBar(used, n >= stop ? Look.bad : n >= stop - 10 ? Look.wait : Look.accent)
                .overlay { GeometryReader { g in if stop < 100 { Rectangle().fill(Look.text).frame(width: 1.5, height: 8).offset(x: g.size.width * Double(stop) / 100, y: -2) } } }
        }.accessibilityElement(children: .ignore).accessibilityLabel("\(name), \(n) percent used. Trippy stops at \(stop) percent.")
    }
}
