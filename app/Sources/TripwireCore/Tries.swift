import Foundation

/// One line of tries.jsonl: a model had a go at something, or what became of the last one. An issue's record is wiped when its words change and
/// forgets old goes, so this file is what picking a model can learn from. It is only ever added to, and it never leaves this Mac.
public struct Go: Codable, Sendable, Equatable {
    public enum Job: String, Codable, Sendable {
        case fix, takeover       // the first model, and the bigger one after it gave up
        case proof, rest, again  // checking a small model's fix, writing what a second look missed, and once more with a person's note
        case tests, review       // correcting a pull request after red tests, or after a no from the last reader
        var writes: Bool { [.fix, .takeover, .rest, .again].contains(self) }
    }
    /// `stopped` is the plan, the sign-in or a person pressing Stop, so it says nothing about the model.
    public enum Out: String, Codable, Sendable { case ready, person, done, broke, stopped }
    public enum Fate: String, Codable, Sendable { case merged, closed, person, failed, faulted, held, undone, moved }   // moved: the main branch changed, so it is written again

    public var at = Date(), on: [String] = []   // the issues it was for, or the one pull request
    public var job: Job?, model: String?, out: Out?, seconds: Double?, cost: Double?, tokens: Int?, files: [String]?, lines: Int?
    /// What was known before it began.
    public var title: String?, labels: [String]?, size: Int?, ci: Bool?, level: Int?
    public var fate: Fate?, pr: URL?, why: String?

    /// Added at the end in one write, so a crash costs one line at most.
    static func add(_ all: [Go], to file: URL) {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let d = all.compactMap { try? e.encode($0) }.reduce(into: Data()) { $0 += $1 + Data("\n".utf8) }
        guard !d.isEmpty else { return }
        if let h = try? FileHandle(forWritingTo: file) { defer { try? h.close() }; _ = try? h.seekToEnd(); try? h.write(contentsOf: d) }
        else if !FileManager.default.fileExists(atPath: file.path) { try? d.write(to: file) }
    }
    public static func read(_ file: URL) -> [Go] {
        let j = JSONDecoder(); j.dateDecodingStrategy = .iso8601
        return ((try? Data(contentsOf: file)) ?? Data()).split(separator: 10).compactMap { try? j.decode(Go.self, from: $0) }
    }

    public struct Score: Equatable, Sendable { public var model: String, goes = 0, wrote = 0, merged = 0, clean = 0, cost = 0.0 }
    /// How each model did. A merge counts for whoever wrote the fix, and it is clean when nothing had to be corrected on the way.
    public static func scores(_ all: [Go]) -> [Score] {
        var by: [String: Score] = [:], open: [String: (model: String, clean: Bool)] = [:]
        for g in all {
            if let job = g.job, let m = g.model, g.out != .stopped {
                if job.writes {
                    by[m, default: Score(model: m)].goes += 1; by[m]!.cost += g.cost ?? 0
                    if g.out == .ready { by[m]!.wrote += 1 }
                    if g.out == .ready || job != .again { for i in g.on { open[i] = g.out == .ready ? (m, true) : nil } }   // a second try that fails leaves the old fix
                } else { for i in g.on { open[i]?.clean = false } }
            }
            switch g.fate {
            case .merged: for i in g.on { if let o = open.removeValue(forKey: i) { by[o.model]!.merged += 1; if o.clean { by[o.model]!.clean += 1 } } }
            case .closed, .failed, .moved: for i in g.on { open[i] = nil }
            case .faulted: for i in g.on { open[i]?.clean = false }
            default: break
            }
        }
        return by.values.sorted { $0.model < $1.model }
    }
}

extension Board {
    public nonisolated static func triesFile(beside store: URL) -> URL { store.deletingLastPathComponent().appendingPathComponent("tries.jsonl") }
    func tell(_ all: [Go]) { if let file { Go.add(all, to: Self.triesFile(beside: file)) } }
    func tell(_ i: Issue, _ fate: Go.Fate, pr: URL? = nil, why: String? = nil) {
        var g = Go(); g.on = [i.id]; g.fate = fate; g.pr = pr ?? record(i).pr; g.why = why.map { String($0.prefix(300)) }; tell([g])
    }
}
