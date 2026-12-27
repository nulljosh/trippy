import Foundation
#if os(macOS)

/// The last steps before a merge nobody watches, and what happens when one turns out wrong. One fix, several together and a fix that is
/// taken back all go through the same rules.
extension Board {
    /// A mistake in the change, something only the owner can settle, a change nobody may wave through, or a pull request that can't get as far as a merge.
    enum Kind { case mistake, owner, unread, stuck }
    enum Verdict: Equatable { case merged, wait, no(String, Kind) }

    /// The main branch is brought into a pull request this often, and then it waits for a person.
    nonisolated static let catches = 5
    /// GitHub shows a run that was started again within seconds. After this long it is not coming.
    nonisolated static let patience = 1800.0

    /// Merges when all of this holds for the very commit that is merged: nothing in it that a person has to see, everything in it that the
    /// main branch has, a yes from the last reader, and two separate passes of the project's own tests. The second pass comes last,
    /// so no machine is spent on a fix that is turned down.
    func judge(_ all: [Issue], _ pr: URL, engine: Engine, now: Date = Date()) async throws -> Verdict {
        guard let github else { return .wait }
        // Found behind before, and another one is still being tested: nothing to ask GitHub until that is over.
        if let s = pulls[all[0].id]?.sha, lagging.contains(s), inLine()[all[0].repo, default: 0] > 0 { return .wait }
        let (sha, diff, checks, unread, says, files) = try await github.review(pr), undo = record(all[0]).undo
        if let unread { all.forEach { i in set(i) { $0.reviewed = sha } }; return .no(unread, .unread) }
        if let not = try await catchUp(all, pr, sha) { return not }
        if all.contains(where: { record($0).reviewed != sha || record($0).held != nil }) {
            let parts = all.map { (issue: $0, part: record($0).patch?.part ?? (all.count == 1 && says)) }
            let words = { (folder: Bool, whole: String) in
                undo.map { Brief.undo($0, diff: diff, checks: checks, folder: folder, whole: whole) } ?? Brief.review(parts, diff: diff, checks: checks, folder: folder, whole: whole)
            }
            let answer = try await billed(all) {
                if let answers { return try await answers(words(true, "")) }
                guard let me else { throw Trouble("Not signed in to GitHub.", stops: true) }
                return try await Fixer(github: github, token: token, me: me, engine: engine.proof?.engine ?? engine.top).lastLook(pr, sha: sha, files: files, prompt: words)
            }
            let no = Brief.readReview(answer)
            for (i, part) in parts { set(i) { if undo == nil, all.count == 1 { $0.partial = part }; $0.reviewed = sha; if no == nil { $0.held = nil; $0.correctable = nil; $0.note = undo == nil ? "" : $0.note } } }
            if let no { return .no(no, Brief.mayCorrect(answer) ? .mistake : .owner) }
        }
        let s = try await github.status(pr)
        guard autoMerge, s.tested, s.sha == sha else { return .wait }
        if s.passes < 2 { return try await onceMore(all, s, sha, now) }
        if let not = try await catchUp(all, pr, sha) { return not }   // reading takes minutes, and the main branch may have moved
        let at = try await github.merge(pr, sha: sha)
        if undo == nil, let at { for i in all { set(i) { $0.landing = Landing(pr: pr, sha: at, at: now) } } }
        return .merged
    }

    /// Nil when the commit has everything the main branch has, so its tests say something about what is live after the merge.
    private func catchUp(_ all: [Issue], _ pr: URL, _ sha: String) async throws -> Verdict? {
        let repo = all[0].repo, n = record(all[0]).caught ?? 0
        guard let github, try await github.behind(repo, sha: sha) > 0 else { return nil }
        if n >= Self.catches { return .no("The main branch moved on each time its tests were running, so they never ran on the newest one.", .stuck) }
        // One at a time in a project, or each merge would send all the others round again.
        guard inLine()[repo, default: 0] == 0 else { lagging.insert(sha); return .wait }
        do { try await github.catchUp(pr, sha: sha) }
        catch let t as Trouble where !t.stops && [403, 422].contains(t.status ?? 0) {
            return t.text.lowercased().contains("expected head") ? .wait : .no("It is behind the main branch, and GitHub could not bring it up to date. \(t.text)", .stuck)
        }
        for i in all { set(i) { $0.caught = n + 1 }; pulls[i.id]?.checks = .running; green[i.id] = nil }
        return .wait
    }

    /// One pass can be luck, so the same commit is tested once more. A project where that can't be done is left for a person.
    private func onceMore(_ all: [Issue], _ s: PullStatus, _ sha: String, _ now: Date) async throws -> Verdict {
        guard let github, let pr = record(all[0]).pr else { return .wait }
        if let t = record(all[0]).twice, t.sha == sha {
            return now.timeIntervalSince(t.at) < Self.patience ? .wait : .no("Its tests passed once, and GitHub did not run them a second time.", .stuck)
        }
        do { for run in s.again { try await github.runAgain(all[0].repo, run: run) } }
        catch let t as Trouble where !t.stops && (400..<500).contains(t.status ?? 0) { return .no("Its tests passed once, and could not be run a second time. \(t.text)", .stuck) }
        for i in all { set(i) { $0.twice = Landing(pr: pr, sha: sha, at: now) }; pulls[i.id]?.checks = .running; green[i.id] = nil }
        return .wait
    }

    func hold(_ all: [Issue], _ why: String, correctable: Bool) {
        for i in all where record(i).held != why { tell(i, correctable ? .faulted : .held, why: why) }
        for i in all { set(i) { $0.held = why; $0.correctable = correctable ? true : nil; $0.note = "Held: \(why)" } }
    }

    /// Puts what the models took on the last try of these issues, an equal part each.
    /// `on` is what was worked on when that is not these issues themselves: a red pull request, which may have none.
    func billed<T>(_ all: [Issue], on: Issue? = nil, _ work: () async throws -> T) async rethrows -> T {
        let bill = Engine.Bill()
        defer {
            tell(bill.goes.map { g in
                var g = g; let i = on ?? all.first
                g.on = all.isEmpty ? [i?.id].compactMap { $0 } : all.map(\.id)
                g.title = i?.title; g.labels = i?.labels; g.size = i?.body.count; g.ci = on != nil || i?.failingRun != nil; g.level = all.first.flatMap { record($0).level }
                return g
            })
            let (cost, tokens) = bill.total
            if tokens > 0 || cost > 0 {
                for i in all {
                    set(i) {
                        if $0.past?.isEmpty != false { $0.past = [Try(at: Date())] }
                        let n = $0.past!.count - 1
                        $0.past![n].cost = ($0.past![n].cost ?? 0) + cost / Double(all.count); $0.past![n].tokens = ($0.past![n].tokens ?? 0) + tokens / all.count
                    }
                }
            }
        }
        return try await Engine.$bill.withValue(bill) { try await work() }
    }

    // MARK: taking one back

    /// Follows what merged by itself until the main branch has tested it. If that goes red because of it, a pull request takes it back.
    func watchLanded(now: Date = Date()) async {
        guard let github else { return }
        for (sha, part) in Dictionary(grouping: records.filter { $0.value.landing != nil }, by: { $0.value.landing!.sha }) {
            let l = part[0].value.landing!, all = part.map(\.key).sorted().compactMap(find)
            guard !all.isEmpty, now.timeIntervalSince(looked[sha] ?? .distantPast) > 300 else { continue }
            looked[sha] = now
            do {
                let after = try await github.after(all[0].repo, sha: sha), age = now.timeIntervalSince(l.at)
                switch after {
                case .broke(let test, let run): try await takeBack(all, l, test: test, run: run)
                case .waiting where age < 86_400, .nothing where age < Self.patience: continue   // it may be in line for a machine
                default: for i in all { set(i) { $0.landing = nil } }
                }
            } catch { trouble = "\(all[0].repo): \(error.localizedDescription)" }
        }
    }

    /// The issue behind a record. One that was closed is not on the list any more, and its number is all GitHub needs.
    private func find(_ id: String) -> Issue? {
        let p = id.split(separator: "#")
        return issues.first { $0.id == id } ?? (p.count == 2 ? Int(p[1]).map { Issue(repo: String(p[0]), number: $0, title: "", body: "") } : nil)
    }

    /// Opens the pull request, opens the issues again and says on each what happened.
    private func takeBack(_ all: [Issue], _ l: Landing, test: String, run: URL) async throws {
        guard let github else { return }
        let n = GitHub.number(of: l.pr), what = "\(test) passed on the main branch before #\(n) was merged, and failed right after: \(run.absoluteString)"
        var back: URL?, no = ""
        do { back = try await github.undo(l.pr, why: what) }
        catch let t as Trouble where !t.stops && (400..<500).contains(t.status ?? 0) { no = t.text }   // anything else is tried again
        for i in all {
            let mine = stage(i) == .merged   // a next part may be on its way already, and that keeps its place
            tell(i, .undone, pr: l.pr, why: what)
            set(i) {
                $0.landing = nil
                guard mine else { return }
                $0.unread(); $0.patch = nil; $0.partial = nil; $0.shared = nil; $0.closed = nil
                if let back {
                    $0.stage = .pr; $0.pr = back; $0.ours = true; $0.undo = l.pr
                    $0.note = "\(test) went red on the main branch right after this fix was merged. This pull request takes the fix back. Merge it, or close it to keep the fix."
                } else { $0.stage = .person; $0.note = "\(test) went red on the main branch right after this fix was merged, and GitHub could not take it back by itself. \(no)" }
            }
            diffs[i.id] = nil; pulls[i.id] = nil; green[i.id] = nil
            try? await github.say(i, "\(what)\n\n" + (back.map { "\($0.absoluteString) takes that fix back." } ?? "GitHub could not take that fix back by itself, so a person has to.") + " Written by [Trippy](https://trippy.jaybulb.com).")
            try? await github.reopen(i)
        }
        trouble = "\(all[0].repo): \(test) went red after #\(n) was merged. " + (back.map { "Pull request #\(GitHub.number(of: $0)) takes it back." } ?? "It could not be taken back by itself.")
    }

    /// What becomes of a pull request that takes a fix back. It merges by itself only when auto-merge is on and every rule holds for it too.
    func tendUndo(_ all: [Issue], _ pr: URL, _ s: PullStatus) async {
        if s.state == "MERGED" { tookBack(all); return }
        if s.state == "CLOSED" { for i in all { set(i) { $0.stage = .person; $0.pr = nil; $0.undo = nil; $0.unread(); $0.note = "You kept the fix. The issue is still open." } }; return }
        all.forEach { pulls[$0.id] = s }
        if autoMerge, !s.draft, let i = all.first, !record(i).stays, let engine = engineNow?(), !full(engine), ripe(i.id, s) { await settle(all, pr, engine: engine) }
    }
    /// The fix is out again, so the issue is to do again, after a rest.
    func tookBack(_ all: [Issue]) {
        for i in all { set(i) { $0.pr = nil; $0.undo = nil; $0.ours = nil; $0.unread() }; pulls[i.id] = nil; diffs[i.id] = nil; park(i, "Its fix broke the main branch and was taken back.", broke: true) }
    }
}
#endif
