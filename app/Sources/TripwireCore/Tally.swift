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

    /// How much shorter a pile gets in a day, new work included. The last eight days count, and a day counts half as much as one two days later.
    /// A pile that hardly shrinks, or grows, still gets three tenths of what is finished in a day. Tried on the hourly counts of 16 to 27 December
    /// 2026 against other spans and weights, it was among the closest for issues and for pull requests, and it always had an answer. Typically
    /// it was still off by a factor of two, because the work itself comes in bursts.
    static func pace(_ p: Pile, _ all: [Tally], now: Date) -> (rate: Double, net: Double)? {
        let seen = all.filter { $0[p] != nil && now.timeIntervalSince($0.at) <= 780_000 }
        guard let a = seen.first, let b = seen.last, b.at.timeIntervalSince(a.at) >= 3 * 3600 else { return nil }
        var net = 0.0, done = 0.0, total = 0.0
        for (x, y) in zip(seen, seen.dropFirst()) {
            let days = y.at.timeIntervalSince(x.at) / 86_400
            guard days > 0 else { continue }
            func half(_ t: Date) -> Double { pow(0.5, max(0, now.timeIntervalSince(t)) / 172_800) }
            let weight = (half(y.at) - half(x.at)) / log(2) * 2, fewer = Double(x[p]! - y[p]!)   // the area under the curve between the two, in days
            net += weight * fewer / days; total += weight
            switch p {
            case .issues: done += weight * Double(max(0, y.closed - x.closed)) / days
            case .pulls: done += weight * Double(max(0, y.merged - x.merged)) / days
            case .tests, .apps: done += weight * max(0, fewer) / days
            }
        }
        guard total > 0 else { return nil }
        return (max(net, 0.3 * done) / total, net / total)
    }
    /// Days until a pile is gone: one number. Nil when nothing was finished.
    public static func eta(_ p: Pile, left: Int, _ all: [Tally], now: Date) -> Double? {
        guard left > 0 else { return 0 }
        guard let r = pace(p, all, now: now)?.rate, r > 0 else { return nil }
        return Double(left) / r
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
    /// Three hours have been counted, so no estimate means that it is not getting shorter.
    static func known(_ p: Pile, _ all: [Tally]) -> Bool {
        let seen = all.filter { $0[p] != nil }
        return seen.last.map { $0.at.timeIntervalSince(seen[0].at) >= 3 * 3600 } ?? false
    }
    public static func words(_ days: Double) -> String {
        func n(_ v: Double, _ one: String) -> String { let k = max(1, Int(v.rounded())); return "about \(k) \(one)\(k == 1 ? "" : "s")" }
        return days * 24 < 1 ? "under an hour" : days < 1.5 ? n(days * 24, "hour") : days < 28 ? n(days, "day") : days < 70 ? n(days / 7, "week") : days < 700 ? n(days / 30.4, "month") : "years"
    }
}

/// One line on the Progress page: what is left of a pile, how much of it waits for a person, and how long the rest takes.
public struct Left: Equatable, Sendable, Identifiable {
    public let pile: Tally.Pile, count: Int, yours: Int, days: Double?, more: String
    public var counted = true   // false until there are three hours to go by
    public var quiet = false   // as much comes in as gets finished, so `days` is the least certain
    public var flow: String = ""   // finished and new in a day
    public var unread = false   // nobody has looked yet, which is not the same as none
    public var id: Tally.Pile { pile }
    /// How long until this pile is gone, for the list of times.
    public var time: String {
        if unread { return pile == .apps ? "Not signed in" : "Still reading" }
        guard count > 0 else { return "Done" }
        guard count > yours else { return "Stuck" }
        return days.map { Tally.words($0).capitalizedFirst } ?? (counted ? "Can't tell yet" : "Still counting")
    }
    /// What that time depends on.
    public var why: String {
        guard count > 0 else { return "" }
        return [yours > 0 ? "\(yours) stuck" : "", flow, quiet && count > yours ? "Not getting shorter yet" : ""].filter { !$0.isEmpty }.joined(separator: ". ")
    }
    public var note: String {
        if unread { return time }
        guard count > 0 else { return "Done" }
        var s: [String] = []
        if count > yours { s.append((quiet ? nil : days).map { Tally.words($0).capitalizedFirst + (yours > 0 ? " for the rest" : "") } ?? (counted ? "Not getting shorter" : "Estimate after three hours of counting")) }
        if yours > 0 { s.insert("\(yours) stuck", at: 0) }
        return (s + [more].filter { !$0.isEmpty }).joined(separator: ". ")
    }
    /// The one part of the note that fits on a tile: what is stuck, then what is particular to it, then how long it takes.
    public var brief: String {
        if unread { return time }
        guard count > 0 else { return "Done" }
        if yours > 0 { return "\(yours) stuck" }
        if !more.isEmpty { return more.components(separatedBy: ", ")[0] }
        return (quiet ? nil : days).map { Tally.words($0).capitalizedFirst } ?? (counted ? "Not getting shorter" : "Still counting")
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
            return Left(pile: p, count: n, yours: yours, days: Tally.eta(p, left: n - yours, tallies, now: now), more: more, counted: Tally.known(p, tallies),
                        quiet: (Tally.pace(p, tallies, now: now)?.net ?? 1) <= 0, flow: flow)
        }
        let at = Dictionary(grouping: apps, by: \.stage).mapValues(\.count)
        let words = [(StoreVersion.Stage.rejected, "turned down"), (.draft, "not sent"), (.review, "with Apple")].compactMap { s, w in at[s].map { "\($0) \(w)" } }.joined(separator: ", ")
        /// Nothing goes to Apple without a click, so what is turned down or not sent waits for you. Apple answers the rest when it likes.
        func store(_ at: [StoreVersion.Stage: Int]) -> Left {
            let theirs = (at[.review] ?? 0) + turned.count - owed.count   // an answer to Apple waits for Apple too
            return Left(pile: .apps, count: openApps, yours: openApps - theirs, days: theirs > 0 ? Self.appleDays : nil, more: words.capitalizedFirst, flow: theirs > 0 ? "\(theirs) with Apple" : "", unread: apps.isEmpty && apple == nil)
        }
        // Until the tests are read again, what was failing last time is closer than a dash.
        let last = tallies.last { $0.tests != nil }?.tests
        var tests = line(.tests, buildsRead || isSample ? failingTests : last ?? 0); tests.unread = !buildsRead && !isSample && last == nil
        return [line(.issues, openIssues, yours: stuck), line(.pulls, tallies.last?.pulls ?? openPulls, openPulls > 0 ? "They fix \(openPulls) issue\(openPulls == 1 ? "" : "s")" : ""), tests, store(at)]
    }
    /// A fixed guess: Apple gives no date, and nothing here measures how long its answers take.
    nonisolated static var appleDays: Double { 3 }
    /// When all of it is finished, and what that leaves out.
    var outlook: (String, String) { Self.outlook(left) }
    nonisolated static func outlook(_ all: [Left]) -> (String, String) {
        func list(_ l: [Left]) -> String { ListFormatter.localizedString(byJoining: l.map { [.issues: "issues", .pulls: "pull requests", .tests: "tests", .apps: "the App Store"][$0.pile] ?? "" }) }
        let unread = all.filter(\.unread), open = all.filter { $0.count > $0.yours && !$0.unread }, yours = all.reduce(0) { $0 + $1.yours }
        guard !open.isEmpty else { return yours > 0 ? ("The rest is stuck", "") : ("Everything is done", "") }
        let blind = open.filter { $0.days == nil }
        guard let days = open.compactMap(\.days).max(), !blind.contains(where: { $0.pile == .issues }) else { return ("No estimate yet", "") }
        return ("\(yours > 0 ? "All but \(yours)" : "Everything") fixed in \(Tally.words(days))", [unread.isEmpty ? "" : "\(list(unread).capitalizedFirst) not read yet.", yours > 0 ? "\(yours) \(yours == 1 ? "is" : "are") stuck." : "", blind.isEmpty ? "" : "No time yet for \(list(blind))."].filter { !$0.isEmpty }.joined(separator: " "))
    }
}
