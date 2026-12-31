import CryptoKit
import Foundation

public struct Issue: Identifiable, Hashable, Codable, Sendable {
    public let repo: String          // owner/name
    public let number: Int
    public let title: String
    public let body: String
    public let labels: [String]
    public let author: String
    public let association: String
    public let updated: Date
    public init(repo: String, number: Int, title: String, body: String, labels: [String] = [],
                author: String = "", association: String = "OWNER", updated: Date = .distantPast) {
        self.repo = repo; self.number = number; self.title = title; self.body = body; self.labels = labels
        self.author = author; self.association = association; self.updated = updated
    }

    public var id: String { "\(repo)#\(number)" }
    /// The title without the tag of whatever filed it, for reading.
    public var shown: String { let t = title.replacing(/^(?:\[tripwire\]|\(Note "[^"]*"\))\s*/, with: ""); return t.isEmpty ? title : String(t) }
    public var name: String { repo.split(separator: "/").last.map(String.init) ?? repo }
    public var url: URL { URL(string: "https://github.com/\(repo)/issues/\(number)")! }

    /// The words as GitHub shows them. A model reads these and never the raw ones, which can hold text nobody sees.
    public var seenTitle: String { Brief.clean(title) }
    public var seenBody: String { Brief.clean(body) }
    public var hides: Bool { !seenTitle.unicodeScalars.elementsEqual(title.unicodeScalars) || !seenBody.unicodeScalars.elementsEqual(body.unicodeScalars) }

    /// Issue text becomes instructions to a model that edits code, so a sweep only takes issues written by
    /// people who can already push to the repo. A stranger's issue waits for a person to read it and press Fix.
    public var trusted: Bool { ["OWNER", "MEMBER", "COLLABORATOR"].contains(association) }
    public var blocked: Bool { !Set(labels.map { $0.lowercased() }).isDisjoint(with: ["wontfix", "duplicate", "needs-human"]) }

    /// The failing run behind an issue the Trippy worker filed.
    public var failingRun: String? {
        guard title.hasPrefix("[tripwire] CI failing"), let m = body.firstMatch(of: /\/actions\/runs\/(\d+)/) else { return nil }
        return String(m.output.1)
    }

    /// Changes when the words change, not when GitHub bumps the date, so an edited issue is looked at again.
    public var fingerprint: String {
        SHA256.hash(data: Data((title + "\n" + body).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

public enum Stage: String, Codable, Sendable {
    case open, queued, working, ready, pr, person, failed, merged
    public var words: String {
        switch self {
        case .open: "To do"
        case .queued: "Queued"
        case .working: "Working"
        case .ready: "Ready to look at"
        case .pr: "Pull request open"
        case .person: "Has a question"
        case .failed: "Did not work"
        case .merged: "Fixed"
        }
    }
}

public struct Patch: Codable, Sendable, Equatable {
    public var dir: String
    public var files: [String]
    public var diff: String
    public var summary: String
    /// The commit it was cloned at and the exact files as they were shown. A pull request sends these and nothing else.
    public var base: String?, tree: String?
    /// Who wrote it, when it was not the engine that was asked first.
    public var by: String?
    /// It moves a big issue along without finishing it, so the pull request leaves the issue open.
    public var part: Bool?
}

/// What is happening to an issue right now. It is gone once the issue is dealt with.
public struct Live: Sendable, Equatable {
    public enum Step: Int, CaseIterable, Sendable {
        case code, write, check, send
        public var words: String {
            switch self { case .code: "Get the code"; case .write: "Write the fix"; case .check: "Check it"; case .send: "Pull request" }
        }
    }
    public var began: Date, stepBegan: Date
    public var step = Step.code { didSet { if step != oldValue { stepBegan = Date() } } }
    public var steps = Step.allCases   // without .check when nobody proofreads
    public var diff = ""               // the change so far
    public init(began: Date = Date(), steps: [Step] = Step.allCases) { self.began = began; stepBegan = began; self.steps = steps }

    /// How far along the current step looks: quick at first, never full until the step really ends.
    public func share(_ now: Date) -> Double { 1 - exp(-max(0, now.timeIntervalSince(stepBegan)) / (step == .code || step == .send ? 8 : 120)) }
    /// The same for the whole issue, 0 to 1.
    public func whole(_ now: Date) -> Double { (Double(steps.firstIndex(of: step) ?? 0) + share(now)) / Double(max(1, steps.count)) }
}

/// One go at an issue: what it took and how it ended.
public struct Try: Codable, Sendable, Equatable {
    public enum End: String, Codable, Sendable { case merged, closed, person, failed }
    public var at: Date
    public var seconds: Double?
    public var cost: Double?     // in dollars, the way Claude Code counts it, corrections and the last reading included
    public var tokens: Int?
    public var end: End?         // nil while it goes on, or when it was cut short
}

/// A fix that merged by itself, until the main branch has tested it.
public struct Landing: Codable, Sendable, Equatable { public var pr: URL, sha: String, at: Date }

/// What Trippy remembers about an issue between launches.
public struct Record: Codable, Sendable, Equatable {
    public var fingerprint: String
    public var stage: Stage = .open
    public var sorted = false        // a model has decided whether code can settle it
    public var note = ""             // why it needs a person, or what went wrong
    public var patch: Patch?
    public var kept: String?         // a workflow change Trippy wrote and may not send, for a person to copy
    public var pr: URL?
    public var seconds: Double?
    public var reviewed: String?     // the commit that was read before merging by itself
    public var ours: Bool?           // the pull request is on a tripwire/ branch, so it is Trippy's even with no patch kept
    public var partial: Bool?        // that pull request says it is only part of the issue
    public var held: String?         // why that reading said no
    public var correctable: Bool?    // the no is about a mistake Trippy may correct. Anything else only a person can settle
    public var twice: Landing?       // the commit whose tests were started a second time, and when
    public var caught: Int?          // how often the main branch was brought into its pull request
    public var landing: Landing?     // it merged by itself, and the main branch has not tested it yet
    public var undo: URL?            // the merged pull request that the one in `pr` takes back
    public var past: [Try]?          // every go at it, oldest first
    public var redone: Int?          // how often it was written again because the main branch moved
    public var later: Bool?          // a hard one, so it waits until the easy ones are done
    public var level: Int?           // how much model it needs, 1 to 3, when Trippy picks
    public var tries: Int?           // how often it was tried and parked
    public var again: Date?          // when a parked one is tried again
    public var rounds: Int?          // how many parts of a big issue have been merged
    public var done: String?         // what shows it was settled already
    public var closed: Date?         // when Trippy closed it for that reason
    public var sent: Date?           // when the iPhone handed it to GitHub Actions
    public var mended: Int?          // how often its pull request was corrected after a red check or a no from the reader
    public var reran: Int?           // how often checks that GitHub dropped were started again
    public var unsent: Bool?         // finished, but not sent: it waits for the project's next pull request, or sending failed
    public var shared: Bool?         // its pull request holds other fixes too
    public var most: Int?            // with how many others at most it may share a pull request; 1 is alone
    public var packs: Int?           // how many shared pull requests it was taken out of
    public var left: URL?            // the last one of those, which GitHub's list may still show for a while
    public var options: [String]?    // answers to press for the question in `note`
    public var asked: Bool?          // `note` has been turned into a question, or could not be
    public var answered: Bool?       // you just answered it, so it goes first
    public init(fingerprint: String) { self.fingerprint = fingerprint }

    /// Held for a reason only a person can settle, so nothing touches it until they do.
    public var stays: Bool { held != nil && correctable != true }
    /// Forgets what was found out about a pull request, for when it is another one or has another change in it.
    mutating func unread() { held = nil; correctable = nil; reviewed = nil; twice = nil; caught = nil }

    /// Someone merged it by hand. Without this the go would count as closed, because the issue goes straight from "pull request" to somewhere else.
    mutating func landed() { if let n = past?.indices.last, past![n].end == nil { past![n].end = .merged } }
    /// Writes down how the last go ended when the issue moves to where that shows.
    mutating func close(from was: Stage) {
        guard stage != was, let n = past?.indices.last, past![n].end == nil else { return }
        switch stage {
        case .merged: past![n].end = closed != nil ? .closed : .merged
        case .failed: past![n].end = .failed
        case .person: past![n].end = was == .pr ? .closed : .person
        case .open where was == .pr: past![n].end = .closed
        default: break
        }
    }
    /// What it took so far, in one line.
    public var took: String? {
        guard let past, let last = past.last else { return nil }
        let s = past.compactMap(\.seconds).reduce(0, +), cost = past.compactMap(\.cost).reduce(0, +), tokens = past.compactMap(\.tokens).reduce(0, +)
        let ends: [Try.End: String] = [.merged: "merged", .closed: "closed", .person: "asked you something", .failed: "did not work"]
        let parts = [past.count == 1 ? "1 try" : "\(past.count) tries", s > 0 ? (s < 90 ? "\(Int(s)) seconds" : "\(Int(s / 60 + 0.5)) minutes") : "",
                     cost > 0 ? String(format: "$%.2f at API prices", cost) : "", tokens > 0 ? (tokens < 1_000_000 ? "\(max(1, tokens / 1000))k tokens" : String(format: "%.1fM tokens", Double(tokens) / 1_000_000)) : ""]
        return parts.filter { !$0.isEmpty }.joined(separator: ", ") + (last.end.map { past.count == 1 ? ": \(ends[$0]!)" : ", the last one \(ends[$0]!)" } ?? "")
    }
}
