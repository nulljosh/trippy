import Foundation

/// How much was open at one moment, and how much had been finished by then.
public struct Tally: Codable, Equatable, Sendable, Identifiable {
    public var at: Date, issues: Int, pulls: Int, closed: Int, merged: Int
    public var tests: Int?, apps: Int?   // GitHub and Apple keep no history of these, so they start on the day Trippy did
    public var id: Date { at }
    public init(at: Date, issues: Int, pulls: Int, closed: Int, merged: Int, tests: Int? = nil, apps: Int? = nil) {
        self.at = at; self.issues = issues; self.pulls = pulls; self.closed = closed; self.merged = merged; self.tests = tests; self.apps = apps
    }

    public enum Pile: CaseIterable, Sendable { case issues, pulls, tests, apps }
    public subscript(_ p: Pile) -> Int? { switch p { case .issues: issues; case .pulls: pulls; case .tests: tests; case .apps: apps } }

    /// The moments GitHub is asked about: every hour of the last day and every midnight of the last eight, unless something near is known.
    static func missing(_ have: [Tally], now: Date, calendar: Calendar = .current) -> [Date] {
        let hour = calendar.dateInterval(of: .hour, for: now)!.start, today = calendar.startOfDay(for: now)
        func known(_ t: Date, _ slack: Double) -> Bool { have.contains { $0.at <= t.addingTimeInterval(60) && t.timeIntervalSince($0.at) <= slack } }
        let hours = (0...24).map { hour.addingTimeInterval(-Double($0) * 3600) }.filter { !known($0, 900) }
        let days = (0...8).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }.filter { !known($0, 3900) }
        return Set(hours + days).sorted()
    }

    /// Everything from the last day, one an hour for eight days, one a day before that.
    static func thin(_ all: [Tally], now: Date) -> [Tally] {
        var out: [Tally] = []
        for t in all.sorted(by: { $0.at < $1.at }) {
            let age = now.timeIntervalSince(t.at), gap = age < 90_000 ? 290 : age < 9 * 86_400 ? 3500 : 86_000.0, n = out.count
            // The newest one always stays. The one before it goes when it came too soon after its neighbour.
            if n > 1, out[n - 1].at.timeIntervalSince(out[n - 2].at) < gap { out[n - 1] = t } else { out.append(t) }
        }
        return out
    }

    public struct Done: Equatable, Sendable, Identifiable { public let from: Date, to: Date, closed: Int, merged: Int; public var id: Date { from } }
    /// What was finished in each hour or each day.
    public static func finished(_ all: [Tally], by unit: Calendar.Component, count: Int, now: Date, calendar: Calendar = .current) -> [Done] {
        guard let last = calendar.dateInterval(of: unit, for: now)?.start else { return [] }
        func at(_ t: Date) -> Tally? { all.last { $0.at <= t.addingTimeInterval(60) } }
        return (0..<count).reversed().compactMap { n in
            guard let a = calendar.date(byAdding: unit, value: -n, to: last), let b = calendar.date(byAdding: unit, value: 1, to: a), let from = at(a), let to = at(b) else { return nil }
            return Done(from: a, to: b, closed: max(0, to.closed - from.closed), merged: max(0, to.merged - from.merged))
        }
    }

    /// Days until a pile is gone, new work included: the quickest and the slowest, going by the last six hours, the last day and the last eight days.
    /// Nil when none of those got shorter. One date would promise more than the numbers know.
    public static func range(_ p: Pile, left: Int, _ all: [Tally], now: Date) -> (Double, Double)? {
        guard left > 0 else { return (0, 0) }
        let days: [Double] = [22_200.0, 87_000, 780_000].compactMap { span in
            let seen = all.filter { $0[p] != nil && now.timeIntervalSince($0.at) <= span }
            guard let a = seen.first, let b = seen.last, b.at.timeIntervalSince(a.at) >= 3 * 3600, a[p]! > b[p]! else { return nil }
            return Double(left) / (Double(a[p]! - b[p]!) / (b.at.timeIntervalSince(a.at) / 86_400))
        }
        guard let quick = days.min(), let slow = days.max() else { return nil }
        return (quick, slow)
    }
    /// What was finished and what came in over the last day, per day. Tests and apps have no such count, so for them every step down or up is one.
    public static func flow(_ p: Pile, _ all: [Tally], now: Date) -> (done: Double, new: Double)? {
        let seen = all.filter { $0[p] != nil && now.timeIntervalSince($0.at) <= 87_000 }
        guard let a = seen.first, let b = seen.last, b.at.timeIntervalSince(a.at) >= 3 * 3600 else { return nil }
        let days = b.at.timeIntervalSince(a.at) / 86_400
        var done = 0, new = 0
        switch p {
        case .issues: done = max(0, b.closed - a.closed); new = max(0, b.issues - a.issues + done)
        case .pulls: done = max(0, b.merged - a.merged); new = max(0, b.pulls - a.pulls + done)
        case .tests, .apps: for (x, y) in zip(seen, seen.dropFirst()) { done += max(0, x[p]! - y[p]!); new += max(0, y[p]! - x[p]!) }
        }
        return (Double(done) / days, Double(new) / days)
    }
    public static func words(_ quick: Double, _ slow: Double) -> String {
        // "about 1 to 7 days", not "about 24 hours to 7 days"
        let a = quick >= 0.95 && slow >= 1.5 && quick < 1.5 ? "about 1 day" : words(quick), b = words(slow)
        if a == b { return a }
        let x = a.split(separator: " "), y = b.split(separator: " ")   // "about 4 to 9 hours", not the unit twice
        if x.count == 3, y.count == 3, x[0] == "about", y[0] == "about", y[2].hasPrefix(x[2].hasSuffix("s") ? x[2].dropLast() : x[2]) { return "about \(x[1]) to \(y[1]) \(y[2])" }
        return a + " to " + b.replacingOccurrences(of: "about ", with: "")
    }
    /// Three hours have been counted, so no estimate means that it is not getting shorter.
    static func known(_ p: Pile, _ all: [Tally]) -> Bool {
        let seen = all.filter { $0[p] != nil }
        return seen.last.map { $0.at.timeIntervalSince(seen[0].at) >= 3 * 3600 } ?? false
    }
    public static func words(_ days: Double) -> String {
        func n(_ v: Double, _ one: String) -> String { let k = max(1, Int(v.rounded())); return "about \(k) \(one)\(k == 1 ? "" : "s")" }
        return days * 24 < 1 ? "under an hour" : days < 1.5 ? n(days * 24, "hour") : days < 14 ? n(days, "day") : days < 70 ? n(days / 7, "week") : days < 700 ? n(days / 30.4, "month") : "years"
    }
}

/// One line on the Progress page: what is left of a pile, how much of it waits for a person, and how long the rest takes.
public struct Left: Equatable, Sendable, Identifiable {
    public let pile: Tally.Pile, count: Int, yours: Int, days: Double?, more: String
    public var counted = true   // false until there are three hours to go by
    public var slow: Double? = nil   // the far end of the estimate, when `days` is the near one
    public var quiet = false   // it is not getting shorter, so `days` is how long it takes once nothing new comes in
    public var flow: String = ""   // finished and new in a day
    public var unread = false   // nobody has looked yet, which is not the same as none
    public var id: Tally.Pile { pile }
    /// How long until this pile is gone, for the list of times.
    public var time: String {
        if unread { return pile == .apps ? "Not signed in" : "Still reading" }
        guard count > 0 else { return "Done" }
        guard count > yours else { return "Waits for you" }
        return days.map { Tally.words($0, slow ?? $0).capitalizedFirst } ?? (counted ? "Can't tell yet" : "Still counting")
    }
    /// What that time depends on.
    public var why: String {
        guard count > 0 else { return "" }
        return [yours > 0 ? "\(yours) \(yours == 1 ? "waits" : "wait") for you" : "", flow, quiet && count > yours ? "If nothing new comes in" : ""].filter { !$0.isEmpty }.joined(separator: ". ")
    }
    public var note: String {
        if unread { return time }
        guard count > 0 else { return "Done" }
        var s: [String] = []
        if count > yours { s.append((quiet ? nil : days).map { Tally.words($0, slow ?? $0).capitalizedFirst + (yours > 0 ? " for the rest" : "") } ?? (counted ? "Not getting shorter" : "Estimate after three hours of counting")) }
        if yours > 0 { s.insert("\(yours) \(yours == 1 ? "waits" : "wait") for you", at: 0) }
        return (s + [more].filter { !$0.isEmpty }).joined(separator: ". ")
    }
    /// The one part of the note that fits on a tile: what waits for you, then what is particular to it, then how long it takes.
    public var brief: String {
        if unread { return time }
        guard count > 0 else { return "Done" }
        if yours > 0 { return "\(yours) \(yours == 1 ? "waits" : "wait") for you" }
        if !more.isEmpty { return more.components(separatedBy: ", ")[0] }
        return (quiet ? nil : days).map { Tally.words($0, slow ?? $0).capitalizedFirst } ?? (counted ? "Not getting shorter" : "Still counting")
    }
}
extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }

extension GitHub {
    /// GitHub keeps no count of what was open, but it does know when each one was opened and closed.
    func tallies(_ login: String, at dates: [Date], now: Date) async throws -> [Tally] {
        let who = login.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }, f = ISO8601DateFormatter()
        func ask(_ parts: [(String, String)]) async throws -> [String: Int] {
            struct R: Decodable { struct C: Decodable { let issueCount: Int }; let data: [String: C]? }
            let q = "query{" + parts.map { "\($0.0): search(query: \"user:\(who) archived:false \($0.1)\", type: ISSUE) { issueCount }" }.joined(separator: " ") + "}"
            guard let d = try JSONDecoder().decode(R.self, from: await data("POST", "/graphql", ["query": q])).data else { throw Trouble("GitHub did not say how much is open.") }
            return d.mapValues(\.issueCount)
        }
        let n = try await ask([("i", "is:issue is:open"), ("p", "is:pr is:open"), ("c", "is:issue is:closed"), ("m", "is:pr is:merged")])
        guard let i = n["i"], let p = n["p"], let c = n["c"], let m = n["m"] else { throw Trouble("GitHub did not say how much is open.") }
        var out = [Tally(at: now, issues: i, pulls: p, closed: c, merged: m)]
        for start in stride(from: 0, to: dates.count, by: 6) {   // a few at a time, or GitHub gives up on the question
            let some = Array(dates[start..<min(start + 6, dates.count)])
            let d = try await ask(some.enumerated().flatMap { n, t in
                let s = f.string(from: t)
                return [("a\(n)", "is:issue created:<=\(s)"), ("b\(n)", "is:issue closed:<=\(s)"), ("c\(n)", "is:pr created:<=\(s)"), ("d\(n)", "is:pr closed:<=\(s)"), ("e\(n)", "is:pr merged:<=\(s)")]
            })
            for (n, t) in some.enumerated() {
                guard let a = d["a\(n)"], let b = d["b\(n)"], let c = d["c\(n)"], let e = d["d\(n)"], let m = d["e\(n)"] else { continue }
                out.append(Tally(at: t, issues: a - b, pulls: c - e, closed: b, merged: m))
            }
        }
        return out.sorted { $0.at < $1.at }
    }
}

public extension Board {
    var failingTests: Int { projects.filter { $0.pile == .failing }.count }
    /// Apps with something still to do: turned down, not sent, or with Apple.
    var openApps: Int { apps.filter { $0.stage != .live }.count }

    /// Counts what is open now, and fills in the hours the app was not running.
    func tally(olderThan age: TimeInterval = 0) async {
        guard file != nil, let github, let me, !tallying, Date().timeIntervalSince(talliedAt ?? .distantPast) >= age else { return }
        tallying = true; defer { tallying = false }
        let now = Date()
        guard var new = try? await github.tallies(me.login, at: Tally.missing(tallies, now: now), now: now), self.me?.id == me.id else { return }
        talliedAt = now
        if !issues.isEmpty { new[new.count - 1].issues = openIssues }   // the same number as in the sidebar
        new[new.count - 1].tests = buildsRead ? failingTests : nil
        new[new.count - 1].apps = appsAt == nil ? nil : openApps
        tallies = Tally.thin(tallies + new, now: now)
        if let talliesFile { try? JSONEncoder().encode(tallies).write(to: talliesFile, options: .atomic) }
    }

    var left: [Left] {
        let now = tallies.last?.at ?? Date(), stuck = issues.filter { i in let r = record(i); return [.person, .failed].contains(r.stage) || (r.stage == .pr && r.held != nil) }.count
        func line(_ p: Tally.Pile, _ n: Int, yours: Int = 0, _ more: String = "") -> Left {
            let f = Tally.flow(p, tallies, now: now), flow = f.map { "\(Int($0.done.rounded())) finished and \(Int($0.new.rounded())) new a day" } ?? ""
            var r = Tally.range(p, left: n - yours, tallies, now: now), quiet = false
            if r == nil, let f, f.done > 0 { let d = Double(n - yours) / f.done; r = (d, d); quiet = true }   // it grew: how long the work itself takes
            return Left(pile: p, count: n, yours: yours, days: r?.0, more: more, counted: Tally.known(p, tallies), slow: r?.1, quiet: quiet, flow: flow)
        }
        let at = Dictionary(grouping: apps, by: \.stage).mapValues(\.count)
        let words = [(StoreVersion.Stage.rejected, "turned down"), (.draft, "not sent"), (.review, "with Apple")].compactMap { s, w in at[s].map { "\($0) \(w)" } }.joined(separator: ", ")
        /// Nothing goes to Apple without a click, so what is turned down or not sent waits for you. Apple answers the rest when it likes.
        func store(_ at: [StoreVersion.Stage: Int]) -> Left {
            let theirs = at[.review] ?? 0
            return Left(pile: .apps, count: openApps, yours: openApps - theirs, days: theirs > 0 ? 1 : nil, more: words.capitalizedFirst, slow: 7, flow: theirs > 0 ? "\(theirs) with Apple, which often takes 1 to 7 days" : "", unread: apps.isEmpty && apple == nil)
        }
        var tests = line(.tests, failingTests); tests.unread = !buildsRead && !isSample
        return [line(.issues, openIssues, yours: stuck), line(.pulls, tallies.last?.pulls ?? openPulls, openPulls > 0 ? "They fix \(openPulls) issue\(openPulls == 1 ? "" : "s")" : ""), tests, store(at)]
    }
    /// When all of it is finished, and what that leaves out.
    var outlook: (String, String) { Self.outlook(left) }
    nonisolated static func outlook(_ all: [Left]) -> (String, String) {
        func list(_ l: [Left]) -> String { ListFormatter.localizedString(byJoining: l.map { [.issues: "issues", .pulls: "pull requests", .tests: "tests", .apps: "the App Store"][$0.pile] ?? "" }) }
        let unread = all.filter(\.unread), open = all.filter { $0.count > $0.yours && !$0.unread }, yours = all.reduce(0) { $0 + $1.yours }
        guard !open.isEmpty else { return yours > 0 ? ("The rest waits for you", "") : ("Everything is done", "") }
        let blind = open.filter { $0.days == nil }
        guard let quick = open.compactMap(\.days).max(), let slow = open.compactMap({ $0.days == nil ? nil : $0.slow ?? $0.days }).max(), !blind.contains(where: { $0.pile == .issues }) else { return ("No estimate yet", "") }
        return ("Everything fixed in \(Tally.words(quick, slow))", [unread.isEmpty ? "" : "\(list(unread).capitalizedFirst) not read yet.", yours > 0 ? "Not counting \(yours) that \(yours == 1 ? "waits" : "wait") for you." : "", blind.isEmpty ? "" : "No time yet for \(list(blind))."].filter { !$0.isEmpty }.joined(separator: " "))
    }
}
