#if os(macOS)
import Foundation

/// A local model has no tools of its own, so Trippy does the legwork: it picks the files the issue is about,
/// hands them over, and applies the edits the model writes back.
public struct Ollama: Sendable {
    public static let home = "http://localhost:11434"
    /// In place of an address: a free GitHub machine runs the model (think.yml), for Macs too small to.
    public static let github = "github"
    public let host: String, model: String, context: Int
    var runner: GitHub?   // set when the model runs on GitHub
    var tries = 2         // how often it may write its edits, when the first ones do not fit
    public init(host: String, model: String, context: Int = 16384, runner: GitHub? = nil, tries: Int = 2) {
        self.runner = runner; self.tries = tries
        self.host = host.hasSuffix("/") ? String(host.dropLast()) : host; self.model = model; self.context = context
    }
    public var onThisMac: Bool { ["localhost", "127.0.0.1", "::1", "[::1]"].contains(URL(string: host)?.host ?? "") }

    public func models() async -> [String]? {
        if host == Self.github { return LocalModel.samantha.map(\.id) }
        struct R: Decodable { struct M: Decodable { let name: String }; let models: [M] }
        guard let u = URL(string: host + "/api/tags"), let (d, _) = try? await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 4)) else { return nil }
        return (try? JSONDecoder().decode(R.self, from: d))?.models.map(\.name).filter { !$0.contains("embed") }
    }

    func chat(_ messages: [(role: String, text: String)]) async throws -> String {
        if host == Self.github {
            guard let runner else { throw Trouble("Not signed in to GitHub.", stops: true) }
            return try await runner.think(model: model, context: context, messages: messages.map { ["role": $0.role, "content": $0.text] })
        }
        guard let u = URL(string: host + "/api/chat") else { throw Trouble("That Ollama address does not look right.", stops: true) }
        var r = URLRequest(url: u, timeoutInterval: 20 * 60)
        r.httpMethod = "POST"
        let turns: [[String: String]] = messages.map { ["role": $0.role, "content": $0.text] }
        let options: [String: Any] = ["temperature": 0.2, "num_ctx": context]
        let body: [String: Any] = ["model": model, "stream": false, "messages": turns, "options": options]
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let d: Data, res: URLResponse
        do { (d, res) = try await URLSession.shared.data(for: r) }
        catch let e as URLError where e.code != .cancelled { throw Trouble("Ollama stopped answering at \(host).", stops: true) }
        struct R: Decodable { struct M: Decodable { let content: String }; let message: M }
        guard (res as? HTTPURLResponse)?.statusCode == 200 else { throw Trouble("Ollama said: " + String(decoding: d.prefix(300), as: UTF8.self), stops: true) }
        return try JSONDecoder().decode(R.self, from: d).message.content
    }

    static let format = """
    Write every edit as a block like this, copying the SEARCH lines exactly from the file. SEARCH must match one place only:

    FILE: path/to/file
    <<<<<<< SEARCH
    the old lines
    =======
    the new lines
    >>>>>>> REPLACE

    For a new file leave SEARCH empty.
    """

    /// Tokens kept back for the answer.
    static func answerRoom(_ context: Int) -> Int { min(4400, context * 2 / 7) }

    func fix(_ prompt: String, in dir: String, log: @Sendable (String) -> Void) async throws -> String {
        let tracked = try await Shell.must("git", ["ls-files"], in: dir).split(separator: "\n").map(String.init)
        // About 3 characters a token, with room left to answer. What the prompt already takes comes off the top.
        let files = FilePicker.pick(prompt, files: tracked, in: dir, budget: max(3000, (context - Self.answerRoom(context)) * 3 - prompt.count - Self.format.count))
        log("Handing over \(files.count) files: " + files.map(\.name).joined(separator: ", "))
        let code = files.map { "FILE: \($0.name)\n```\n\($0.text)\n```" }.joined(separator: "\n\n")
        var messages: [(role: String, text: String)] = [("user", "\(prompt)\n\n\(Self.format)\n\nThe files most likely to matter. \(FilePicker.gap) marks lines left out:\n\n\(code)")]
        for attempt in 1...max(1, tries) {
            log(attempt == 1 ? "\(LocalModel.named(model)?.title ?? model) is thinking" + (host == Self.github ? " on a GitHub machine, which takes a few minutes" : "") : "Asking again, the edits did not fit")
            let answer = try await chat(messages)
            try Task.checkCancellation()
            let edits = Edit.parse(answer)
            if edits.isEmpty { return Edit.strip(answer) }
            do {
                for f in try Edit.apply(edits, in: dir) { log("Edited \(f)") }
                return Edit.strip(answer)
            } catch let e as Trouble {
                messages += [("assistant", answer), ("user", "\(e.text) Nothing was changed. Write all the blocks again, copying the SEARCH lines exactly.")]
            }
        }
        throw Trouble("\(model) could not write edits that fit the files.")
    }
}

public struct Edit: Equatable, Sendable {
    public var file: String, search: String, replace: String

    public static func parse(_ text: String) -> [Edit] {
        var out: [Edit] = [], file = "", search: [String] = [], replace: [String] = []
        enum At { case outside, search, replace }
        var at = At.outside
        for line in text.components(separatedBy: "\n") {
            switch at {
            case .outside:
                if line.hasPrefix("FILE:") { file = line.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " `*")) }
                else if line.hasPrefix("<<<<<<< SEARCH") { at = .search; search = []; replace = [] }
            case .search: if line == "=======" { at = .replace } else { search.append(line) }
            case .replace:
                if line.hasPrefix(">>>>>>> REPLACE") { out.append(Edit(file: file, search: search.joined(separator: "\n"), replace: replace.joined(separator: "\n"))); at = .outside }
                else { replace.append(line) }
            }
        }
        return out
    }

    static func strip(_ text: String) -> String {
        text.replacing(/(?s)(FILE:[^\n]*\n)?(```\w*\n)?<<<<<<< SEARCH.*?>>>>>>> REPLACE(\n```)?/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// All of the edits or none: everything is worked out in memory first. Returns the files it wrote.
    @discardableResult
    public static func apply(_ edits: [Edit], in dir: String) throws -> [String] {
        let root = URL(fileURLWithPath: dir).resolvingSymlinksInPath().path
        var new: [String: String] = [:], order: [String] = []
        for e in edits {
            let path = URL(fileURLWithPath: root + "/" + e.file).standardizedFileURL.resolvingSymlinksInPath().path
            guard !e.file.isEmpty, path.hasPrefix(root + "/"), !path.hasPrefix(root + "/.git/") else { throw Trouble("\(e.file) is outside the repo.") }
            let old = new[path] ?? (try? String(contentsOfFile: path, encoding: .utf8))
            if e.search.isEmpty {
                guard old == nil else { throw Trouble("\(e.file) already exists, so SEARCH cannot be empty.") }
                new[path] = e.replace + "\n"
            } else {
                guard let old else { throw Trouble("There is no \(e.file).") }
                let hits = old.components(separatedBy: e.search).count - 1
                guard hits == 1 else { throw Trouble("The SEARCH lines for \(e.file) match \(hits) places, not one.") }
                new[path] = old.replacingOccurrences(of: e.search, with: e.replace)
            }
            if !order.contains(path) { order.append(path) }
        }
        for p in order {
            try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try new[p]!.write(toFile: p, atomically: true, encoding: .utf8)
        }
        return order.map { String($0.dropFirst(root.count + 1)) }
    }
}

/// Scores files by how many of the issue's names they mention. The same idea as pick.py in fix.yml.
enum FilePicker {
    static let source = /\.(js|mjs|ts|tsx|jsx|py|go|rs|swift|kt|java|rb|css|html|c|h|cpp|sh|md)$/
    static let skip = /(^|\/)(node_modules|vendor|dist|build)\/|\.min\./

    static func pick(_ text: String, files: [String], in dir: String, budget: Int = 36_000) -> [(name: String, text: String)] {
        var names = Set(text.matches(of: /`([^`\n]{3,60})`/).map { String($0.output.1) })
        names.formUnion(text.matches(of: /\b[A-Z][a-z]+[A-Z][A-Za-z0-9]+\b/).map { String($0.output) })
        let lines: [String] = text.components(separatedBy: "\n")
        let title: String = lines.firstIndex { $0.hasPrefix("<issue") }.flatMap { $0 + 1 < lines.count ? lines[$0 + 1] : nil } ?? ""
        let dull: Set<String> = ["needs", "should", "would", "there", "their", "which", "about", "support", "note", "with", "have", "able"]
        let words: Set<String> = Set(title.lowercased().matches(of: /[a-z]{4,}/).map { String($0.output) }).subtracting(dull)
        var scored: [(Int, String, Int)] = []
        for f in files where f.contains(source) && !f.contains(skip) {
            guard let src = try? String(contentsOfFile: dir + "/" + f, encoding: .utf8), src.utf8.count < 400_000 else { continue }
            let low = src.lowercased()
            var n = 0
            if text.contains(f) { n = 8 } else if text.contains((f as NSString).lastPathComponent) { n = 5 }
            n += names.filter(src.contains).count * 2
            n += words.filter(low.contains).count
            if n > 0 { scored.append((f.hasSuffix(".md") ? n / 2 : n, f, src.utf8.count)) }
        }
        scored.sort { (a: (Int, String, Int), b: (Int, String, Int)) -> Bool in
            if a.0 != b.0 { return a.0 > b.0 }
            return a.2 < b.2
        }
        var left = budget
        var out: [(name: String, text: String)] = []
        let share = max(3000, budget / 3)   // one long file must not push out the rest
        for (_, f, _) in scored where left > 600 && out.count < 10 {
            guard let src = try? String(contentsOfFile: dir + "/" + f, encoding: .utf8) else { continue }
            let part = excerpt(src, names: names, words: words, room: min(left, share))
            guard !part.isEmpty else { continue }
            out.append((f, part)); left -= part.utf8.count
        }
        return out
    }

    static let gap = "[...]"

    /// The whole file when it fits, otherwise the stretches around the lines that mention the issue, in their own words:
    /// the model copies SEARCH lines from here, so nothing inside a stretch may be changed.
    static func excerpt(_ src: String, names: Set<String>, words: Set<String>, room: Int) -> String {
        if src.utf8.count <= room { return src }
        let lines = src.components(separatedBy: "\n")
        let scores: [Int] = lines.map { l in
            let low = l.lowercased()
            return names.filter(l.contains).count * 3 + words.filter(low.contains).count
        }
        var keep = Set<Int>(), used = 0
        let best = scores.indices.filter { scores[$0] > 0 }.sorted { scores[$0] != scores[$1] ? scores[$0] > scores[$1] : $0 < $1 }
        for hit in best.isEmpty ? [0] : best where !keep.contains(hit) {
            let new = (max(0, hit - 12)...min(lines.count - 1, hit + 20)).filter { !keep.contains($0) }
            let cost = new.reduce(gap.count + 2) { $0 + lines[$1].utf8.count + 1 }
            if used + cost > room { continue }
            keep.formUnion(new); used += cost
        }
        var out: [String] = [], last = -1
        for n in keep.sorted() {
            if n != last + 1 { out.append(gap) }
            out.append(lines[n]); last = n
        }
        if !keep.isEmpty, last < lines.count - 1 { out.append(gap) }
        return out.joined(separator: "\n")
    }
}
#endif
