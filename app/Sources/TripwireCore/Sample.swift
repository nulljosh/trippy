import Foundation

/// Made-up issues for screenshots and for looking round before signing in.
@MainActor public extension Board {
    static func sample() -> Board {
        let b = Board(store: nil); b.me = .init(login: "you", id: 1); b.session = .signedIn
        func add(_ r: String, _ n: Int, _ t: String, _ s: Stage, _ note: String = "", body: String = "", trusted: Bool = true) {
            let i = Issue(repo: "you/\(r)", number: n, title: t, body: body, labels: n == 12 ? ["bug"] : [], author: trusted ? "you" : "passerby", association: trusted ? "OWNER" : "NONE", updated: Date().addingTimeInterval(-Double(n * n) * 5000))
            b.issues.append(i); b.set(i) { $0.stage = s; $0.note = note }
        }
        add("harbour", 12, "Tide times are an hour out after the clocks change", .ready)
        add("harbour", 9, "Settings sheet cuts off its last row on a small phone", .pr)
        add("ferry", 31, "Search misses names with accents", .working)
        add("ferry", 28, "CI: Tests #204", .merged)
        add("harbour", 15, "Add Command R to refresh", .open, body: "Every other app on the Mac does this. Ours does nothing.")
        add("ferry", 33, "Crash when the list is empty", .open, trusted: false)
        add("lantern", 4, "Export button does nothing in Safari", .open)
        add("lantern", 2, "New App Store screenshots", .person, "needs new screenshots")
        add("harbour", 3, "Pick a better name", .person, "choosing a name is yours")
        b.set(b.issues[0]) {
            $0.seconds = 140
            $0.patch = Patch(dir: "", files: ["Sources/Tides.swift"], diff: """
            diff --git a/Sources/Tides.swift b/Sources/Tides.swift
            @@ -18,7 +18,8 @@ struct Tides {
                 func next(after date: Date) -> Tide? {
            -        let offset = TimeZone.current.secondsFromGMT()
            +        // the station's offset on that day, not today's
            +        let offset = station.zone.secondsFromGMT(for: date)
                     return table.first { $0.time + offset > date }
                 }
            """, summary: "Tide times used today's clock offset for every date, so days after a clock change were an hour out. The offset now comes from the station's own time zone on that day. To check, open any day after the change.")
        }
        b.set(b.issues[1]) { $0.pr = URL(string: "https://github.com/you/harbour/pull/16") }
        b.pulls["you/harbour#9"] = PullStatus(state: "OPEN", checks: .passed, mergeable: "MERGEABLE")
        b.logs["you/ferry#31"] = ["Cloning you/ferry", "Read Sources/Search.swift", "Edited Sources/Search.swift"]
        b.loadedAt = Date()
        return b
    }
}

public extension DeviceLogin.Code {
    static let sample = DeviceLogin.Code(deviceCode: "", userCode: "WDJB-MJHT", verificationUri: URL(string: "https://github.com/login/device")!, expiresIn: 900, interval: 5)
}
