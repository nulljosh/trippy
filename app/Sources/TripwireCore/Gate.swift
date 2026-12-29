import Foundation

/// What has to hold before a fix merges with nobody watching. A green tick is not enough: the project's own tests must have run,
/// twice on this very commit, with everything in it that the main branch has, and the change may not touch how it is tested.
enum Gate {
    static func has(_ s: some StringProtocol, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }

    // MARK: which steps are tests

    /// The steps of a workflow file by the name GitHub shows for them, and whether that is the tests. A job's own name proves nothing,
    /// so what counts is the command behind the step. When two steps share a name, both have to be tests.
    static func steps(_ yaml: String) -> [String: Bool] {
        let lines = yaml.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n"), bash = has(yaml, #"shell:\s*["']?bash"#)
        func indent(_ l: String) -> Int { l.prefix { $0 == " " }.count }
        func quiet(_ l: String) -> Bool { let t = l.drop { $0 == " " }; return t.isEmpty || t.hasPrefix("#") }
        var out: [String: Bool] = [:], n = 0
        while n < lines.count {
            let head = lines[n]; n += 1
            guard has(head, #"^\s*steps:\s*(#.*)?$"#) else { continue }
            var items: [[String]] = [], at: Int?
            while n < lines.count {
                let l = lines[n]
                if quiet(l) { if !items.isEmpty { items[items.count - 1].append(l) }; n += 1; continue }
                let i = indent(l), dash = l.dropFirst(i).hasPrefix("- ")
                if at == nil, dash, i >= indent(head) { at = i }
                guard let at, i > at || i == at && dash else { break }
                if i == at { items.append([String(repeating: " ", count: i + 1) + l.dropFirst(i + 1)]) } else { items[items.count - 1].append(l) }
                n += 1
            }
            for item in items {
                let key = indent(item[0]); var its: [String: [String]] = [:], now = ""
                for l in item {
                    if !quiet(l), indent(l) == key, let c = l.firstIndex(of: ":") { now = l[..<c].trimmingCharacters(in: CharacterSet(charactersIn: " \"'")); its[now] = [String(l[l.index(after: c)...])] } else { its[now]?.append(l) }
                }
                let run = its["run"].map(value) ?? ""
                guard let shown = its["name"].map(value) ?? (run.isEmpty ? its["uses"].map { "Run " + value($0) } : "Run " + run.prefix { $0 != "\n" }) else { continue }
                // A step that may fail shows up as passed when it failed.
                let sure = its["continue-on-error"].map(value) ?? "false" == "false"
                let real = sure && tests(run, pipefail: bash)
                out[shown] = (out[shown] ?? true) && real
            }
        }
        return out
    }
    /// One YAML value: the rest of its line, and the lines under it.
    private static func value(_ all: [String]) -> String {
        let first = all[0].trimmingCharacters(in: .whitespaces), rest = all.dropFirst()
        if let c = first.first, "|>".contains(c) {
            let deep = rest.first { !$0.allSatisfy { $0 == " " } }?.prefix { $0 == " " }.count ?? 0
            return rest.map { String($0.dropFirst(min(deep, $0.prefix { $0 == " " }.count))) }.joined(separator: c == "|" ? "\n" : " ").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let q = first.first, "\"'".contains(q) {
            let all = ([first] + rest.map { $0.trimmingCharacters(in: .whitespaces) }).joined(separator: " ").dropFirst()
            return String(all[..<(all.lastIndex(of: q) ?? all.endIndex)]).replacingOccurrences(of: q == "'" ? "''" : "\\\"", with: String(q))
        }
        return ([first] + rest.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.hasPrefix("#") }).joined(separator: " ")
            .replacingOccurrences(of: #"\s#.*$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// Whether these commands run tests and stop when one fails. Anything it is not sure of is a no, and then a person merges.
    static func tests(_ run: String, pipefail: Bool = false) -> Bool {
        if has(run, #"set \+e|set \+o errexit"#) { return false }
        let pipes = pipefail || run.contains("pipefail")
        var depth = 0, until: String?, found = false
        for raw in run.replacingOccurrences(of: "\\\n", with: " ").components(separatedBy: "\n") {
            let bare = raw.trimmingCharacters(in: .whitespaces)
            if let end = until { if bare == end { until = nil }; continue }   // text that is handed to a program
            if let m = bare.firstMatch(of: /<<-?\s*["']?(\w+)/) { until = String(m.output.1) }
            if bare.isEmpty || bare.hasPrefix("#") { continue }
            let line = bare.replacingOccurrences(of: #""[^"]*"|'[^']*'"#, with: "_", options: .regularExpression)
            // Inside an if or a case nobody knows whether it ran.
            let opens = has(line, #"^(if|case)\s"#), inside = depth > 0 || opens
            if opens { depth += 1 }
            if has(line, #"(^|[;\s])(fi|esac)\s*$"#) { depth = max(0, depth - 1) }
            if inside { continue }
            let sides = line.components(separatedBy: "||")
            if sides.count > 1, !has(sides[1], #"\bexit [1-9]"#) { continue }   // a failure is waved through
            var maybe = false
            for part in sides[0].components(separatedBy: ";").flatMap({ $0.components(separatedBy: "&&") }) {
                let p = part.trimmingCharacters(in: .whitespaces)
                if has(p, #"^(\[|test\s)"#) { maybe = true; continue }
                let pieces = p.components(separatedBy: "|")
                if !maybe, pieces.enumerated().contains(where: { (pipes || $0.offset == pieces.count - 1) && command($0.element) }) { found = true }
            }
        }
        return found
    }

    private static let before = #"^\s*(\(|\{|do\s|time\s|sudo\s|env\s|nice\s|caffeinate\s|[A-Za-z_][A-Za-z0-9_]*=\S*\s|timeout\s+\S+\s|arch\s+-\S+\s|xvfb-run\s+(-\S+\s+)*|npx\s+(-\S+\s+)*|bunx\s|pnpm\s+(exec|dlx)\s|yarn\s+exec\s|bundle\s+exec\s|(uv|poetry|pipenv|hatch|rye)\s+run\s+(-\S+\s+)*|python[0-9.]*\s+-m\s|coverage\s+run\s+(-\S+\s+)*)"#
    private static let known = [
        #"^swift\s+test(\s|$)(?!\s*list)"#, #"^node\s+(\S+\s+)*--test(\s|$)"#, #"^(cargo\s+(\+\S+\s+)?(test|nextest\s+run)|(go|dotnet|flutter|dart|mix|stack|cabal|sbt|lein|bazel|deno|maestro)\s+test)(\s|$)"#,
        #"^(npm|pnpm|yarn|bun|deno)(\s+(--prefix|-C|--cwd|-w|--workspace|--filter|-F|workspace)[=\s]\S+|\s+--?[\w-]+)*(\s+(run|run-script|task))?(\s+--?[\w-]+)*\s+(t|test|e2e|vitest|jest|test[:_-](?!lint|type|format|build|watch)[\w:.-]+)(\s|$)"#,
        #"^(\S*/)?(jest|vitest|mocha|ava|jasmine|cypress\s+run|playwright\s+test|pytest|py\.test|unittest|nose2|tox|nox|rspec|cucumber|phpunit|pest|ctest|bats)(\s|$)"#,
        #"^(rake|(bin/)?rails|composer(\s+run)?|just|task|make(\s+-\S+(\s+\S+)?)*|zig\s+build|fastlane(\s+(ios|mac))?|python[0-9.]*\s+manage\.py)\s+(test|tests|spec|check|scan)(\s|$)"#,
        #"^(\./)?(mvnw?|gradlew?)(\s+\S+)*\s+(:?[\w-]+:)*(test\w*|verify|check|connected\w*Test|\w+UnitTest)(\s|$)"#,
        // The project's own script, by its name or the folder it is in.
        #"^((bash|sh|zsh|node|python[0-9.]*|ruby|tsx|ts-node|bun|php|perl)\s+(-\S+\s+)*(\S*/)?|\./(\S*/)?|/?(\S+/)+)(run[-_]?)?(tests?|specs?)([-_.][\w.-]+)?(\s|$)"#,
        #"^((bash|sh|zsh|node|python[0-9.]*|ruby|tsx|ts-node|bun|php|perl)\s+(-\S+\s+)*|\./)?(\S*/)?(tests?|__tests__|e2e)/\S+(\s|$)"#,
    ]
    /// Asked to list, build or check them only, or fine with there being none.
    private static let hollow = #"--(passWithNoTests|if-present|list|list-tests|listTests|collect-only|co|dry-run|no-run|build-only|version|help|typecheck)(\s|=|$)|\s-h(\s|$)|-DskipTests|-Dmaven\.test\.skip|(-x|--exclude-task)\s+\S*[tT]est"#

    private static func command(_ s: String) -> Bool {
        var c = s.trimmingCharacters(in: .whitespaces)
        while let r = c.range(of: before, options: .regularExpression) { c = c[r.upperBound...].trimmingCharacters(in: .whitespaces) }
        c = c.trimmingCharacters(in: CharacterSet(charactersIn: " )}"))
        if has(c, hollow) { return false }
        if c.hasPrefix("xcodebuild ") {   // `test` is what it does, not the value of -scheme
            let w = c.split(separator: " ").map(String.init)
            return w.indices.contains { ["test", "test-without-building"].contains(w[$0]) && $0 > 0 && (!w[$0 - 1].hasPrefix("-") || ["-quiet", "-verbose"].contains(w[$0 - 1])) }
        }
        return known.contains { has(c, $0) }
    }

    /// GitHub fills in what stands between the braces before it shows the name, so there only the start can match.
    static func isTest(_ shown: String, in steps: [String: Bool]) -> Bool {
        if let real = steps[shown] { return real }
        let like = steps.filter { k, _ in k.range(of: "${{").map { k[..<$0.lowerBound].count > 3 && shown.hasPrefix(k[..<$0.lowerBound]) } ?? false }
        return !like.isEmpty && like.values.allSatisfy { $0 }
    }

    // MARK: changes to the tests

    typealias File = (name: String, was: String?, status: String, patch: String)

    static func isTestFile(_ f: String) -> Bool {
        let parts = f.split(separator: "/").map(String.init), n = parts.last ?? ""
        return parts.dropLast().contains { has($0, #"^(?i)(tests?|__tests__|specs?|e2e|cypress)$|(Tests|UITests|_tests?|-tests?)$"#) }
            || has(n, #"^(test|tests|conftest)\.|^test[-_.]|[-_.](test|tests|spec|specs)\.\w+$|_spec\.rb$|(Tests?|Spec)\.(swift|kt|java|cs|scala|m|mm)$"#)
    }
    private static let config = #"^(jest|vitest|playwright|cypress|karma|wdio|ava|web-test-runner)\.?(config|conf|setup)?\.\w+$|^\.(mocharc|nycrc|c8rc|taprc|rspec|coveragerc)|^(pytest\.ini|tox\.ini|conftest\.py|noxfile\.py|phpunit\.xml(\.dist)?|codecov\.ya?ml|\.codecov\.ya?ml)$|\.xctestplan$"#
    /// In a file with other things in it, only these lines say what is tested.
    private static let setting = #"passWithNoTests|coverageThreshold|testPathIgnorePatterns|testMatch|\[tool\.(pytest|coverage)|addopts|testpaths|python_files|fail_under|--deselect|-skip-testing"#
    /// Adding one of these is fine. Changing or losing one is not.
    private static let runs = #"["'](pre|post)?test([:_-][\w:-]*)?["']\s*:|["'](jest|vitest|mocha|ava|c8|nyc)["']\s*:\s*[\[{]|\.testTarget\(|^\s*(tests?|check)\s*[:{]"#
    private static let mixed = #"^(package|composer|deno|project)\.jsonc?$|\.(toml|cfg|ini|gradle|kts|ya?ml|pbxproj|xcscheme|mk)$|^(Package\.swift|[Mm]akefile|Rakefile|[Jj]ustfile|CMakeLists\.txt)$"#
    private static let skip = #"\b(it|test|describe|context|suite|bench)\.(skip|only|todo|fixme|fails|skipIf|runIf)\b|\b(xit|xtest|xdescribe|xcontext|fit|fdescribe|fcontext)\s*\(|pytest\.(mark\.)?(skip|xfail|importorskip)|@?unittest\.(skip|expectedFailure)|\bself\.skipTest\(|XCTSkip|XCTExpectFailure|withKnownIssue|\.disabled\(|\.enabled\(if|@(Disabled|Ignore)\b|\[Ignore|\bSkip\s*=\s*"|#\[ignore|\bt\.Skip(Now|f)?\(|GTEST_SKIP|\bDISABLED_|\bskip:\s*(true|["'])|^\s*pending\b\s*(\(|["']|$)|#if\s+(false|0)\b|if\s*\(?\s*(false|0)\s*\)?\s*[:{]"#
    private static let checks = #"\bXCT(Assert|Unwrap|Fail)|#(expect|require)\b|\bexpect\s*\(|\bassert|\bAssert\.|\bshould\b|\bt\.(is|deepEqual|true|false|Error|Fatal|equal|ok)\b|\brequire\.\w+\(t|(^|[\s.])(ok|check|eq|equal|deepEqual|strictEqual)\("#
    private static let cases = [#"\bfunc\s+([tT]est\w*)"#, #"\bdef\s+(test\w*)"#, #"\b(?:it|test|describe|context|specify)(?:\.\w+)*\s*\(\s*(["'`].*?["'`])"#, #"\b(?:TEST|TEST_F|TEST_P)\(\s*(\w+\s*,\s*\w+)"#, #"@Test\b.*?\bfunc\s+(\w+)"#, #"@Test\b(?:\([^)]*\))?\s*(?:public\s+)?(?:void|fun)\s+(`[^`]+`|\w+)"#]

    private static func names(_ line: String) -> [String] {
        cases.compactMap { p in
            guard let r = try? NSRegularExpression(pattern: p), let m = r.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)), let at = Range(m.range(at: 1), in: line) else { return nil }
            return String(line[at])
        }
    }
    /// Why a person has to look when a change steers what runs later: notes a model takes orders from, and what installing runs by itself.
    static func steers(_ files: [File]) -> String? {
        for f in files {
            if let name = [f.name, f.was].compactMap({ $0 }).first(where: { ["claude.md", "claude.local.md", "agents.md"].contains(($0 as NSString).lastPathComponent.lowercased()) }) {
                return "It changes what later runs are told (\(name)), so a person should read it."
            }
            let script = #""(preinstall|install|postinstall|prepublish|preprepare|prepare|postprepare)"\s*:"#
            if (f.name as NSString).lastPathComponent == "package.json", f.patch.components(separatedBy: "\n").contains(where: { $0.hasPrefix("+") && has($0, script) }) {
                return "It changes what installing the project runs (\(f.name)), so a person should read it."
            }
        }
        return nil
    }

    /// Why a person has to look when a change takes away from the tests. Adding tests and changing what one expects is ordinary work,
    /// and the reader sees that; a test that is gone, switched off or checks less is not for a model to decide.
    static func weaker(_ files: [File]) -> String? {
        func lines(_ f: File, _ sign: Character) -> [String] {
            f.patch.components(separatedBy: "\n").filter { $0.first == sign }.map { String($0.dropFirst()) }.filter { !has($0, #"^\s*(//|/?\*|#(?![\[ei])|--)"#) }   // a test that is a comment now is gone
        }
        let added = Set(files.flatMap { lines($0, "+").flatMap(names) })
        for f in files {
            let n = (f.name as NSString).lastPathComponent, was = f.was ?? f.name, test = isTestFile(f.name) || isTestFile(was), plus = lines(f, "+"), minus = lines(f, "-")
            if isTestFile(was), f.status == "removed" || !isTestFile(f.name) { return "It takes away tests (\(was)), so a person should decide." }
            if has(n, config) || has((was as NSString).lastPathComponent, config) { return "It changes how the tests run (\(f.name)), so a person should decide." }
            func bare(_ l: String) -> String { l.trimmingCharacters(in: CharacterSet(charactersIn: " \t,")) }   // a comma for the line after it is no change
            let kept = Set(plus.map(bare)), lost = minus.filter { !kept.contains(bare($0)) }
            // The lines of a make target stand under its name, which may not have changed itself.
            let near = has(n, #"^([Mm]akefile|Rakefile|[Jj]ustfile)$"#) ? f.patch.components(separatedBy: "\n").map { String($0.dropFirst()) } : []
            if has(n, mixed), let l = (plus + lost).first(where: { has($0, setting) }) ?? (lost + near).first(where: { has($0, runs) }) {
                return "It changes how the tests run (\(f.name): \(l.trimmingCharacters(in: .whitespaces).prefix(60))), so a person should decide."
            }
            if has(n, #"\.xcscheme$"#), minus.contains(where: { $0.contains("Testable") }) || plus.contains(where: { has($0, #"skipped\s*=\s*"YES""#) }) { return "It changes how the tests run (\(f.name)), so a person should decide." }
            // Rust keeps its tests beside the code, and these words mean one thing wherever they stand.
            if let l = plus.filter({ !minus.map(bare).contains(bare($0)) }).first(where: { has($0, test ? skip : #"#\[ignore|XCTSkip|pytest\.mark\.(skip|xfail)|#\[cfg\(any\(\)\)\]"#) }) {
                return "It switches off a test (\(f.name): \(l.trimmingCharacters(in: .whitespaces).prefix(60))), so a person should decide."
            }
            if let gone = minus.flatMap(names).first(where: { !added.contains($0) }) { return "It removes or renames the test \(gone.prefix(60)) (\(f.name)), so a person should decide." }
            guard test else { continue }
            if minus.filter({ has($0, checks) }).count > plus.filter({ has($0, checks) }).count { return "It leaves fewer checks in the tests (\(f.name)), so a person should decide." }
            if has(n, #"\.(sh|bash|zsh|bats)$"#), minus.contains(where: { !$0.allSatisfy(\.isWhitespace) }) { return "It changes a script that runs the tests (\(f.name)), so a person should decide." }
            if f.status != "added", plus.contains(where: { has($0, #"^\s*(/\*(?!.*\*/)|<!--(?!.*-->))"#) }) || f.patch.contains("\n+/*") { return "It comments out part of the tests (\(f.name)), so a person should decide." }
        }
        return nil
    }
}

// MARK: what GitHub knows

/// How often the tests passed on one commit, and the runs to start again when that was only once.
struct Proof: Sendable, Equatable { var passes = 0, again: [Int] = [] }

/// Finding that out takes a few questions, and nothing changes until a check runs again, so each answer is kept.
final class Proofs: @unchecked Sendable {
    private let lock = NSLock(); private var all: [String: Proof] = [:]
    subscript(key: String) -> Proof? {
        get { lock.withLock { all[key] } }
        set { lock.withLock { if all.count > 1000 { all = [:] }; all[key] = newValue } }
    }
    func clear() { lock.withLock { all = [:] } }
}

extension GitHub {
    static let proofs = Proofs()

    /// Reads the runs on this commit down to the step. A pass is a job that got a machine and went through a step that runs the tests,
    /// and two passes are two that started at different times: when only the failed jobs run again, GitHub lists the others a second time.
    /// With several test jobs the one that passed least often counts.
    /// Runs started by hand, by a clock or by pull_request_target are left out, because they may have tested something else.
    func proof(_ repo: String, sha: String, key: String) async throws -> Proof {
        let key = "\(repo) \(sha) \(key)"
        if let p = Self.proofs[key] { return p }
        struct Runs: Decodable {
            struct R: Decodable { struct Used: Decodable { let path: String }; let id: Int; let path: String?; let event: String?; let status: String; let conclusion: String?; let runAttempt: Int?; let referencedWorkflows: [Used]? }
            let workflowRuns: [R]
        }
        struct Jobs: Decodable { struct J: Decodable { struct S: Decodable { let name: String; let conclusion: String? }; let name: String; let conclusion: String?; let startedAt: String?; let steps: [S]? }; let jobs: [J] }
        let runs = try await get("/repos/\(repo)/actions/runs?head_sha=\(sha)&per_page=100", as: Runs.self).workflowRuns.filter { ["pull_request", "push"].contains($0.event ?? "") }
        var began: [String: Set<String>] = [:], home: [String: Int] = [:]
        for r in runs where r.status == "completed" && r.conclusion == "success" {
            guard let path = r.path?.components(separatedBy: "@")[0] else { continue }
            var steps: [String: Bool] = [:]
            let own = (r.referencedWorkflows ?? []).compactMap { u in u.path.hasPrefix(repo + "/") ? u.path.dropFirst(repo.count + 1).components(separatedBy: "@")[0] : nil }
            for p in [path] + own { if let t = try await text(repo, p, at: sha) { steps.merge(Gate.steps(t)) { $0 && $1 } } }
            guard steps.values.contains(true) else { continue }
            for n in 1...max(1, r.runAttempt ?? 1) {
                for j in try await get("/repos/\(repo)/actions/runs/\(r.id)/attempts/\(n)/jobs?per_page=100", as: Jobs.self).jobs
                where j.conclusion == "success" && (j.steps ?? []).contains(where: { $0.conclusion == "success" && Gate.isTest($0.name, in: steps) }) {
                    began["\(path) \(j.name)", default: []].insert(j.startedAt ?? ""); home["\(path) \(j.name)"] = r.id
                }
            }
        }
        let p = Proof(passes: began.values.map(\.count).min() ?? 0, again: Set(began.filter { $0.value.count < 2 }.compactMap { home[$0.key] }).sorted())
        // The runs can be a moment behind the tick, so only an answer about finished ones is kept.
        if !runs.isEmpty, runs.allSatisfy({ $0.status == "completed" }) { Self.proofs[key] = p }
        return p
    }

    /// A file as it is in one commit. Nil when it is not there.
    func text(_ repo: String, _ path: String, at sha: String) async throws -> String? {
        struct C: Decodable { let content: String? }
        do {
            let c = try await get("/repos/\(repo)/contents/\(path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)?ref=\(sha)", as: C.self)
            return c.content.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }.map { String(decoding: $0, as: UTF8.self) }
        } catch let t as Trouble where t.status == 404 { return nil }
    }

    /// Every job of a run once more, on the same commit.
    func runAgain(_ repo: String, run: Int) async throws { _ = try await data("POST", "/repos/\(repo)/actions/runs/\(run)/rerun") }

    /// How many commits the main branch has that this one lacks.
    func behind(_ repo: String, sha: String) async throws -> Int {
        struct C: Decodable { let behindBy: Int }
        let main = try await defaultBranch(repo)
        return try await get("/repos/\(repo)/compare/\(main.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? main)...\(sha)?per_page=1", as: C.self).behindBy
    }
    /// Puts what is new on the main branch into the pull request. Its tests start again by themselves.
    func catchUp(_ pr: URL, sha: String) async throws { _ = try await data("PUT", "/repos/\(Self.repo(of: pr))/pulls/\(Self.number(of: pr))/update-branch", ["expected_head_sha": sha]) }

    /// What the main branch's own tests say about a commit that was merged.
    enum After: Equatable, Sendable { case waiting, fine, broke(test: String, run: URL), nothing }
    /// It broke the main branch when a workflow has a real failure on it and the run right before it passed. Red before, a run in between
    /// that was cut short, or a job that never got a machine is not blamed on it.
    func after(_ repo: String, sha: String) async throws -> After {
        struct Runs: Decodable { struct R: Decodable { let id: Int; let name: String?; let workflowId: Int; let runNumber: Int; let event: String?; let status: String; let conclusion: String?; let headBranch: String?; let htmlUrl: URL }; let workflowRuns: [R] }
        let runs = try await get("/repos/\(repo)/actions/runs?head_sha=\(sha)&event=push&per_page=100", as: Runs.self).workflowRuns
        if runs.isEmpty { return .nothing }
        for r in runs where ["failure", "timed_out"].contains(r.conclusion ?? "") {
            guard let log = try await failedLog(repo, run: String(r.id)), !Self.unlucky(log) else { continue }
            let main = (r.headBranch ?? "").addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            let all = try await get("/repos/\(repo)/actions/workflows/\(r.workflowId)/runs?branch=\(main)&event=push&per_page=50", as: Runs.self).workflowRuns
            if all.filter({ $0.runNumber < r.runNumber }).max(by: { $0.runNumber < $1.runNumber })?.conclusion == "success" { return .broke(test: r.name ?? "A test", run: r.htmlUrl) }
        }
        return runs.contains { $0.status != "completed" } ? .waiting : .fine
    }

    /// Opens a pull request that takes a merged one back. GitHub makes it, so it is the exact opposite. The same one is found again when an answer got lost.
    func undo(_ pr: URL, why: String) async throws -> URL {
        struct P: Decodable { let nodeId: String; let title: String }
        struct Open: Decodable { let htmlUrl: URL; let body: String? }
        struct R: Decodable { struct D: Decodable { let revertPullRequest: V? }; struct V: Decodable { let revertPullRequest: U? }; struct U: Decodable { let url: URL }; struct E: Decodable { let message: String }; let data: D?; let errors: [E]? }
        let repo = Self.repo(of: pr), n = Self.number(of: pr), mark = "This takes back #\(n)."
        if let there = try await get("/repos/\(repo)/pulls?state=open&per_page=100", as: [Open].self).first(where: { $0.body?.hasPrefix(mark) == true }) { return there.htmlUrl }
        let p = try await get("/repos/\(repo)/pulls/\(n)", as: P.self)
        let q = "mutation($i:RevertPullRequestInput!){revertPullRequest(input:$i){revertPullRequest{url}}}"
        let d = try await data("POST", "/graphql", ["query": q, "variables": ["i": ["pullRequestId": p.nodeId, "title": "Take back: \(p.title)", "body": "\(mark) \(why)\n\nOpened by [Trippy](https://trippy.jaybulb.com). Read it before you merge."]]])
        let r = try JSONDecoder().decode(R.self, from: d)
        guard let url = r.data?.revertPullRequest?.revertPullRequest?.url else { throw Trouble(r.errors?.first?.message ?? "GitHub did not say why.", status: 422) }
        return url
    }
    func reopen(_ i: Issue) async throws { _ = try await data("PATCH", "/repos/\(i.repo)/issues/\(i.number)", ["state": "open"]) }
}
