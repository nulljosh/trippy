import Foundation
import TripwireCore

// tripwire-cli list [owner/repo]
// tripwire-cli sweep [owner/repo] [--limit n] [--width n] [--hold|--open] [--engine ollama|claude|codex] [--model m] [--host url|github] [--proof sonnet]
// tripwire-cli send|status|merge [owner/repo]
// tripwire-cli tests                 every project and what is failing on its main branch and pull requests; only reads, so it is safe while the app runs
// tripwire-cli tries                 how each model did: goes, fixes written, merged, merged with nothing corrected, and what a go cost. Only reads a file on this Mac
// tripwire-cli store [app]           where every app stands on the App Store; with a name, what Apple wants and its search words. Only reads
// tripwire-cli launch                the Launch page in words: what to do next, and for each app what there is to buy and where it was posted. Only reads
// Shares its memory with the Mac app. --hold writes fixes and prints the diffs without opening anything.
// The free local model holds unless --open is given: it is small, so someone should look first.
setvbuf(stdout, nil, _IOLBF, 0)
var args = Array(CommandLine.arguments.dropFirst())
func flag(_ n: String) -> Bool { if let i = args.firstIndex(of: n) { args.remove(at: i); return true }; return false }
func value(_ n: String) -> String? { guard let i = args.firstIndex(of: n), i + 1 < args.count else { return nil }; let v = args[i + 1]; args.removeSubrange(i...(i + 1)); return v }

let holdFlag = flag("--hold"), openFlag = flag("--open"), limit = value("--limit").flatMap(Int.init) ?? .max, width = value("--width").flatMap(Int.init) ?? 1
let kind = EngineKind(rawValue: value("--engine") ?? "ollama") ?? .ollama
let engine = Engine(kind: kind, model: value("--model") ?? kind.models.first ?? LocalModel.samantha[0].id, host: value("--host") ?? Ollama.home, proof: value("--proof").map { .init(model: $0) })
let hold = holdFlag || (kind == .ollama && !openFlag)
let command = args.first ?? "list", repo = args.dropFirst().first
func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

Task { @MainActor in
    if command == "tries" {
        let all = Go.read(Board.triesFile(beside: Board.defaultStore)), s = Go.scores(all)
        guard !s.isEmpty else { print("No goes written down yet."); exit(0) }
        func row(_ c: [String]) { print(c.enumerated().map { $1.padding(toLength: $0 == 0 ? 28 : 10, withPad: " ", startingAt: 0) }.joined()) }
        row(["Model", "Goes", "Wrote", "Merged", "Clean", "A go"])
        for m in s { row([m.model, "\(m.goes)", "\(m.wrote)", "\(m.merged)", "\(m.clean)", String(format: "$%.2f", m.cost / Double(max(1, m.goes)))]) }
        exit(0)
    }
    if command == "tests" {
        guard let token = await Board.ghToken() else { fail("Sign in first: gh auth login") }
        let b = Board(store: nil)
        do { try await b.signIn(token) } catch { fail(error.localizedDescription) }
        await b.loadBuilds()
        if let t = b.trouble { fail(t) }
        // What the app last saw reaches back further than one look can.
        if let s = Streak.after(Streak.read(Board.defaultStore.deletingLastPathComponent().appendingPathComponent("streak.json")), b.builds) { print(s.words() + "\n") }
        for s in Project.Pile.allCases {
            let part = b.projects.filter { $0.pile == s }; print("\(s.rawValue)  \(part.count)")
            for p in part {
                print("  \(p.name)  \(p.what)" + (b.standing(p).map { "  (\($0))" } ?? ""))
                for r in p.red { print("    \(r.name) #\(r.number)  \(r.at.ago)  \(r.url)") }
                for r in p.pulls { print("    \(r.title.prefix(70))  \(r.url)") }
            }
        }
        exit(0)
    }
    if command == "store" {
        guard let apple = AscLine() else { fail("Install the asc tool and sign in to it first") }
        do {
            let all = try await apple.apps()
            guard let name = repo else {
                for s in StoreVersion.Stage.allCases { let part = all.filter { $0.stage == s }; print("\(s.words)  \(part.count)"); for a in part { print("  \(a.facts)") } }
                exit(0)
            }
            guard let a = all.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) else { fail("No app called \(name)") }
            print(a.facts)
            if a.stage == .rejected, let r = try await apple.rejection(a.id) { print("\n\(r.rules.joined(separator: "\n"))\n\n\(r.asks)") }
            if let v = a.latest.first(where: \.editable) ?? a.latest.first { for w in try await apple.words(a, v) { print("\n\(w.locale)  \(w.field)"); for p in w.problems { print("  \(p)") } } }
        } catch { fail(error.localizedDescription) }
        exit(0)
    }
    if command == "launch" {
        guard let token = await Board.ghToken() else { fail("Sign in first: gh auth login") }
        guard let apple = AscLine() else { fail("Install the asc tool and sign in to it first") }
        let b = Board(store: nil)
        do {
            try await b.signIn(token)
            await b.loadBuilds()
            let apps = try await apple.apps(), repos = Set(b.everyRepo)
            var homes: [String: String] = [:]
            for a in apps { if let r = Board.named(a.name, in: repos) { homes[a.id] = r } }
            let kits = try await b.github?.kits(repos.sorted()) ?? [:], plans = await apple.plans(for: apps.map(\.id))
            // The app keeps its Product Hunt token in the Keychain, which would ask on screen before letting this tool read it.
            var hunts: [Hunt] = [], hunted = false
            if let t = ProcessInfo.processInfo.environment["PRODUCTHUNT_TOKEN"], !t.isEmpty { hunts = try await ProductHunt(t).posts().posts; hunted = true }
            let all = Launch.pitches(apps: apps, homes: homes, sales: MoneyCache.read()?.sales, plans: plans, kits: kits, hunts: hunts)
            func wide(_ s: String, _ n: Int) -> String { s.count >= n ? String(s.prefix(n)) : s.padding(toLength: n, withPad: " ", startingAt: 0) }
            for l in Launch.says(all) { print(l) }
            print("\nDo next")
            for s in Launch.steps(all, hunted: hunted) { print("  \(s.title)\n      \(s.why)") }
            print("\n  " + wide("App", 22) + wide("30 days", 9) + wide("To buy", 16) + wide("Product Hunt", 16) + "Words and links")
            for p in all {
                let hunt = p.hunt.map { "\($0.votes) votes" + (p.oldName != nil ? ", old name" : "") } ?? (p.onHunt ? "posted" : "-")
                let rest = [p.kit.written ? "words" : nil, p.kit.threads.isEmpty ? nil : "\(p.kit.threads.count) for Reddit", p.oldWords ? "OLD WORDS" : nil].compactMap { $0 } + Place.allCases.filter { $0 != .hunt && !p.kit.links($0).isEmpty }.map(\.words)
                print("  " + wide(p.name, 22) + wide(p.lately > 0 ? "\(p.lately)" : "-", 9) + wide(p.app == nil ? "-" : p.selling.words, 16) + wide(hunt, 16) + rest.joined(separator: ", "))
            }
        } catch { fail(error.localizedDescription) }
        exit(0)
    }
    let board = Board()
    guard let token = await Board.ghToken() else { fail("Sign in first: gh auth login") }
    do { try await board.signIn(token) } catch { fail(error.localizedDescription) }
    await board.load(repo)
    if let t = board.trouble { fail(t) }
    @MainActor func show() {
        for i in board.issues(in: repo) {
            let r = board.record(i)
            print("\(r.stage.rawValue.padding(toLength: 8, withPad: " ", startingAt: 0)) \(i.id)  \(i.title.prefix(80))" + (r.note.isEmpty ? "" : "\n           \(r.note.prefix(200))") + (r.pr.map { "\n           \($0)" } ?? ""))
        }
    }
    switch command {
    case "list": show(); print("\(board.issues.count) open")
    case "sweep":
        let sub = Task { @MainActor in
            var shown: [String: Int] = [:], last = ""
            while !Task.isCancelled {
                if board.progress != last { last = board.progress; print("== \(last)") }
                for (id, lines) in board.logs { for l in lines.dropFirst(shown[id] ?? 0) { print("[\(id)] \(l)") }; shown[id] = lines.count }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        await board.run(.init(repo: repo, limit: limit, width: width, openPRs: !hold), engine: engine)
        try? await Task.sleep(nanoseconds: 700_000_000); sub.cancel()
        show()
        if hold { for i in board.issues(in: repo) where board.stage(i) == .ready { print("\n===== \(i.id)\n\(board.record(i).patch!.summary)\n\n\(board.record(i).patch!.diff)") } }
        if let t = board.trouble { fail(t) }
    case "send":  // open a pull request for every fix a --hold sweep left ready
        for i in board.issues(in: repo) where board.stage(i) == .ready { await board.openPR(i, engine: engine); print("\(i.id)  \(board.record(i).pr?.absoluteString ?? board.record(i).note)") }
    case "status", "merge":
        await board.checkPulls(in: repo)
        if command == "merge" { let out = board.leftOutWords; await board.mergeAll(in: repo); if let out { print(out) } }
        for i in board.issues(in: repo) where board.stage(i) == .pr || command == "merge" && board.pulls[i.id]?.state == "MERGED" {
            print("\(i.id)  \(board.pulls[i.id]?.words ?? "?")  \(board.record(i).pr?.absoluteString ?? "")")
        }
        if let t = board.trouble { fail(t) }
    default: fail("tripwire-cli list | tests | tries | store | sweep | send | status | merge [owner/repo]")
    }
    exit(0)
}
dispatchMain()
