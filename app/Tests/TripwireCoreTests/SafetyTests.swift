import XCTest
@testable import TripwireCore

/// Each of these was a real bug: a way for something nobody was shown to end up in a pull request.
final class SafetyTests: XCTestCase {
    var dir = "", base = ""

    let me = GitHub.User(login: "you", id: 1)

    override func setUp() async throws {
        dir = try temporaryFolder()
        try FileManager.default.createDirectory(atPath: dir + "/.github/workflows", withIntermediateDirectories: true)
        try write("a.txt", "one\n"); try write(".github/workflows/ci.yml", "on: push\njobs: {}\nname: the workflow\n")
        try await git("init", "-q", in: dir); try await git("add", "-A", in: dir); try await git("commit", "-qm", "x", in: dir)
        base = try await git("rev-parse", "HEAD", in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func write(_ f: String, _ s: String) throws { try s.write(toFile: dir + "/" + f, atomically: true, encoding: .utf8) }

    func read(_ f: String) -> String? { try? String(contentsOfFile: dir + "/" + f, encoding: .utf8) }

    func fix(_ text: String = "two\n") async throws -> Patch {
        try write("a.txt", text)
        guard case .ready(let p) = try await Fixer.collect(dir, "Fixed it.\nRESULT: fixed", base: base) else { throw Trouble("not ready") }
        return p
    }

    func testARefusedSecondTryIsNeverSent() async throws {
        let p = try await fix()
        try write(".github/workflows/ci.yml", "on: evil\n"); try write("new.txt", "x"); try write("a.txt", "three\n")
        guard case .person = try await Fixer.collect(dir, "ok", base: base, before: p.tree) else { return XCTFail() }
        // even before the checkout is put back, the commit is only what was shown
        let c = try await Fixer.commit(p, message: "m", me: me)
        let sent = try await Shell.must("git", ["diff", "--name-only", base, c], in: dir); XCTAssertEqual(sent, "a.txt\n")
        try await Fixer.restore(dir, p.tree!)
        XCTAssertEqual(read("a.txt"), "two\n"); XCTAssertNil(read("new.txt")); XCTAssertTrue(read(".github/workflows/ci.yml")!.contains("push"))
    }

    func testRenamingAWorkflowIsRefused() async throws {
        try await Shell.must("git", ["mv", ".github/workflows/ci.yml", "notes.txt"], in: dir)
        guard case .person(let why) = try await Fixer.collect(dir, "ok", base: base) else { return XCTFail() }
        XCTAssertTrue(why.contains("workflow"))
    }

    func testAWorkflowFixIsKeptToCopyAndStillNotSent() async throws {
        try write(".github/workflows/ci.yml", "on: pull_request\n"); try write("a.txt", "two\n")
        guard case .person(let why) = try await Fixer.collect(dir, "ok", base: base) else { return XCTFail() }
        XCTAssertTrue(why.contains("workflow"))
        let kept = try XCTUnwrap(Fixer.takeKept(at: dir))
        XCTAssertTrue(kept.contains("+on: pull_request")); XCTAssertTrue(kept.contains("+two"))
        XCTAssertNil(Fixer.takeKept(at: dir))
    }

    func testAChangeWithAKeyInItIsNotKept() async throws {
        try write(".github/workflows/ci.yml", "on: pull_request\n"); try write(".env", "KEY=1")
        try await Shell.must("git", ["add", "-A", "-f"], in: dir)
        guard case .person = try await Fixer.collect(dir, "ok", base: base) else { return XCTFail() }
        XCTAssertNil(Fixer.takeKept(at: dir))
    }

    func testASecondTryThatChangesNothingKeepsTheFirst() async throws {
        let p = try await fix()
        guard case .person(let why) = try await Fixer.collect(dir, "Which file do you mean?", base: base, before: p.tree) else { return XCTFail() }
        XCTAssertTrue(why.contains("Which file"))
    }

    func testASecondTryShowsTheWholeFix() async throws {
        let p = try await fix(); _ = try await Fixer.commit(p, message: "a push that failed", me: me); try write("b.txt", "more\n")
        guard case .ready(let q) = try await Fixer.collect(dir, "ok", base: base, before: p.tree) else { return XCTFail() }
        XCTAssertEqual(q.files, ["a.txt", "b.txt"]); XCTAssertTrue(q.diff.contains("+two"))
    }

    func testACommitRefusesSecretsToo() async throws {
        try write(".env", "KEY=1"); try await Shell.must("git", ["add", "-A", "-f"], in: dir)
        let tree = try await Shell.must("git", ["write-tree"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
        do { _ = try await Fixer.commit(Patch(dir: dir, files: [], diff: "", summary: "", base: base, tree: tree), message: "m", me: me); XCTFail() } catch {}
    }

    func testQuittingInASecondTryKeepsTheFix() async throws {
        let p = try await fix(), file = URL(fileURLWithPath: dir + "/.git/state.json")
        var r = Record(fingerprint: "x"); r.stage = .working; r.patch = p
        var lone = Record(fingerprint: "y"); lone.stage = .working
        try JSONEncoder().encode(["a/b#1": r, "a/b#2": lone]).write(to: file)
        await MainActor.run { let b = Board(store: file); XCTAssertEqual(b.records["a/b#1"]?.stage, .ready); XCTAssertEqual(b.records["a/b#2"]?.stage, .open) }
    }

    func testRefusedPaths() {
        XCTAssertNil(Fixer.refuse(["src/a.swift", ".github/ISSUE_TEMPLATE.md", ".env.example", "src/actions/cart.js", "web/credentials.html", "docs/service-accounts.md", "scripts/build.sh"]))
        for f in [".github/actions/setup/action.yml", ".github/actions/setup/run.sh", "deploy/action.yaml", ".gitlab-ci.yml", ".circleci/config.yml", "ios/ci_scripts/ci_post_clone.sh", "fastlane/Fastfile", ".github/dependabot.yml",
                  ".husky/pre-commit", ".vscode/tasks.json", ".pre-commit-config.yaml", ".gitmodules", "app/.claude/settings.json", "app/.mcp.json", ".cursor/rules",
                  ".npmrc", ".dev.vars", ".netrc", "keys/id_ed25519", "service-account-prod.json", "a.keystore", "x.pfx"] { XCTAssertNotNil(Fixer.refuse([f]), f) }
        for f in [".github/workflows/x.yml", ".env", "a/.env.local", "k/AuthKey.p8", ".claude/settings.json"] { XCTAssertNotNil(Fixer.refuse([f]), f) }
    }
}
