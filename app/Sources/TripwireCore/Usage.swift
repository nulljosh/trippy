import Foundation

/// How much of a Claude plan is used. Claude Code says so in the middle of every answer, so Trippy asks nobody else for it.
public struct Usage: Codable, Equatable, Sendable {
    public struct Window: Codable, Equatable, Sendable {
        public var used: Double      // 0 to 1
        public var resets: Date
        public init(used: Double, resets: Date) { self.used = used; self.resets = resets }
        /// Once it has reset, the old number means nothing.
        public func share(_ now: Date = Date()) -> Double { now >= resets ? 0 : used }
    }
    public var five: Window?, week: Window?
    public var shut: Date?           // Claude turned a request down, and says when to come back
    public var at: Date
    public init(five: Window? = nil, week: Window? = nil, shut: Date? = nil, at: Date = Date()) { self.five = five; self.week = week; self.shut = shut; self.at = at }

    /// One line of Claude Code's stream. Nil when it is about something else.
    static func read(_ e: [String: Any], now: Date = Date()) -> Usage? {
        guard e["type"] as? String == "rate_limit_event", let i = e["rate_limit_info"] as? [String: Any] else { return nil }
        func window(_ d: [String: Any]?) -> Window? {
            guard let d, let u = (d["utilization"] as? NSNumber)?.doubleValue, let r = (d["resetsAt"] as? NSNumber)?.doubleValue else { return nil }
            return Window(used: u, resets: Date(timeIntervalSince1970: r))
        }
        let all = i["unifiedWindows"] as? [String: Any], kind = i["rateLimitType"] as? String
        var u = Usage(five: window(all?["five_hour"] as? [String: Any]), week: window(all?["seven_day"] as? [String: Any]), at: now)
        if u.five == nil, kind == "five_hour" { u.five = window(i) }     // older versions name only the limit that is closest
        if u.week == nil, kind == "seven_day" { u.week = window(i) }
        if i["status"] as? String == "rejected", i["isUsingOverage"] as? Bool != true {
            u.shut = (i["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? now.addingTimeInterval(1800)
        }
        return u
    }

    /// What was just heard on top of what was known: a line may name only one of the two limits.
    func merged(with new: Usage) -> Usage { Usage(five: new.five ?? five, week: new.week ?? week, shut: new.shut, at: new.at) }

    /// The week is being used up faster than it goes by, so it would run out before it resets.
    public func ahead(now: Date = Date()) -> Bool {
        guard let week, week.resets > now else { return false }
        return week.used > 1 - week.resets.timeIntervalSince(now) / (7 * 86_400) + 0.1
    }

    /// What a sweep may do next.
    public enum Room: Equatable, Sendable { case full, one, none(until: Date, why: String) }

    /// Full speed, then one at a time for the last ten points, then nothing until the limit resets. `five` and `week` are percentages.
    public func room(five a: Int, week b: Int, now: Date = Date()) -> Room {
        var holds: [(until: Date, why: String)] = [], close = false
        if let shut, shut > now { holds.append((shut, "Claude's limit is used up.")) }
        for (w, stop, name) in [(five, a, "5-hour"), (week, b, "weekly")] {
            guard let w else { continue }
            let used = w.share(now) * 100
            if used >= Double(stop) { holds.append((w.resets, "\(Int(used.rounded()))% of the \(name) limit is used.")) }
            else if used >= Double(stop - 10) { close = true }
        }
        // With both limits full, the later one is the one that counts.
        if let h = holds.max(by: { $0.until < $1.until }) { return .none(until: h.until, why: h.why) }
        return close ? .one : .full
    }
}

public extension Date {
    /// "10:30 AM", or "Mon 8:00 AM" when it is not within the next half day.
    var clock: String {
        timeIntervalSinceNow < 43_200 ? formatted(date: .omitted, time: .shortened) : formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}
