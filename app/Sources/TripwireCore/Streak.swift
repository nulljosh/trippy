import Foundation

/// How long every main branch has been green. Worked out from GitHub's own runs, so it counts from the first look.
public struct Streak: Codable, Sendable, Equatable {
    public var since: Date?      // nil while something is red
    var checked: Date            // the last look
    public var ender = ""        // the project and workflow that last broke it, empty when none was seen
    public var endedAt: Date?

    /// `builds` are every main branch as they stand now, `was` what the last look made of them.
    public static func after(_ was: Streak?, _ builds: [Build], now: Date = Date()) -> Streak? {
        guard !builds.isEmpty else { return was }
        var s = was ?? Streak(checked: now)
        s.checked = now
        func end(_ b: Build) { s.ender = "\(b.project): \(b.name)"; s.endedAt = b.broke ?? b.at }
        let red = builds.filter { $0.state == .failed }
        if let first = red.min(by: { ($0.broke ?? $0.at) < ($1.broke ?? $1.at) }) {
            if s.since != nil || s.ender.isEmpty { end(first) }
            s.since = nil
            return s
        }
        // It can have gone red and been put right again between two looks.
        let mended = builds.filter { $0.mended != nil }.max { $0.mended! < $1.mended! }
        if let m = mended, was?.since.map({ m.broke! > $0 }) ?? s.ender.isEmpty { end(m) }
        // A busy project's list of runs does not reach back far. What it left out only counts if we looked since.
        let unseen = builds.filter { $0.cut }.compactMap(\.from).filter { $0 > (was?.checked ?? .distantPast) }.max()
        let start = was.map { $0.since ?? $0.checked }
        s.since = [start, mended?.mended, unseen].compactMap { $0 }.max() ?? builds.compactMap(\.from).min() ?? now
        return s
    }

    /// One line for the Tests page.
    public func words(now: Date = Date()) -> String {
        guard let since else { return endedAt.map { "\(ender) ended the last green run \($0.ago) ago" } ?? "" }
        let days = Int(now.timeIntervalSince(since) / 86_400)
        let run = "Every main branch green for " + (days == 0 ? "less than a day" : days == 1 ? "1 day" : "\(days) days")
        return endedAt.map { "\(run). Last ended by \(ender), \($0.ago) ago" } ?? run
    }

    public static func read(_ url: URL) -> Streak? { try? JSONDecoder().decode(Streak.self, from: Data(contentsOf: url)) }
}

extension Board {
    var streakFile: URL? { file?.deletingLastPathComponent().appendingPathComponent("streak.json") }
    func countGreen() {
        streak = Streak.after(streak, builds)
        if let streakFile, let streak { try? JSONEncoder().encode(streak).write(to: streakFile, options: .atomic) }
    }
}
