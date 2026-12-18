import XCTest
@testable import TripwireCore

/// Each of these was a real bug: a way for something nobody was shown to end up in a pull request, or to vanish from the screen.
final class SafetyTests: XCTestCase {
    var dir = "", base = ""
    let me = GitHub.User(login: "you", id: 1)

    override func setUp() async throws {
        dir = NSTemporaryDirectory() + "tw-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir + "/.github/workflows", withIntermediateDirectories: true)
        try write("a.txt", "one\n"); try write(".github/workflows/ci.yml", "on: push\njobs: {}\nname: the workflow\n")
        try await Shell.must("git", ["init", "-q"], in: dir); try await Shell.must("git", ["add", "-A"], in: dir)
        try await Shell.must("git", ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "x"], in: dir)
        base = try await Shell.must("git", ["rev-parse", "HEAD"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }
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
    func testStrangersPullRequestsAreNotOurs() {
        XCTAssertFalse(GitHub.ours("NONE", "passerby")); XCTAssertFalse(GitHub.ours("CONTRIBUTOR", "passerby"))
        XCTAssertTrue(GitHub.ours("OWNER", "you")); XCTAssertTrue(GitHub.ours("NONE", "github-actions[bot]"))
    }
    func testWhatHappenedToAFileIsShown() {
        let f = DiffFile.parse("diff --git a/i.png b/i.png\nindex 1..2 100644\nBinary files a/i.png and b/i.png differ\ndiff --git a/o b/n\nsimilarity index 100%\nrename from o\nrename to n\ndiff --git a/r.sh b/r.sh\nold mode 100644\nnew mode 100755\ndiff --git a/d b/d\ndeleted file mode 100644\n--- a/d\n+++ /dev/null\n@@ -1 +0,0 @@\n-x", all: ["i.png", "o", "n", "r.sh", "d", "left-out.txt"])
        XCTAssertEqual(f.map(\.name), ["i.png", "n", "r.sh", "d", "left-out.txt"])
        XCTAssertEqual(f.map { $0.notes.first ?? "" }, ["Not text, so there are no lines to show", "Renamed from o", "Now executable", "Deleted", ""])
        XCTAssertEqual(f[3].removed, 1); XCTAssertTrue(f[4].cut)
    }
    func testALongDiffStillCountsEveryFile() {
        let f = DiffFile.parse("diff --git a/a b/a\n@@ -0,0 +1,9 @@\n" + String(repeating: "+x\n", count: 9) + "diff --git a/b b/b\n@@ -1 +1 @@\n-x\n+y", limit: 5)
        XCTAssertEqual(f.map(\.added), [9, 1]); XCTAssertEqual(f[1].removed, 1); XCTAssertTrue(f[0].cut); XCTAssertTrue(f[1].cut)
    }
    func testNothingInAnIssueVanishes() {
        let a = "https://github.com/user-attachments/assets/1", b = "https://github.com/user-attachments/assets/2"
        XCTAssertEqual(Prose.parse("![before](\(a)) ![after](\(b)) the button moves"), [.picture(URL(string: a)!), .picture(URL(string: b)!), .text("the button moves")])
        XCTAssertEqual(Prose.parse("```npm run build``` fails\n\n# Steps"), [.code("npm run build"), .text("fails"), .heading("Steps")])
    }
    func testPromptsFitASmallModel() {
        let long = String(repeating: "x", count: 60_000), i = Issue(repo: "a/b", number: 1, title: "T", body: long)
        for c in [8192, 16384, 32768] {
            let room = Engine(kind: .ollama, model: "m", context: c).room
            for p in [Brief.fix(i, comments: [long], log: long, room: room), Brief.again(i, diff: long, summary: "s", note: "n", room: room)] { XCTAssertLessThan(p.count, (c - 4400) * 3 - 1000, "\(c)") }
        }
        XCTAssertEqual(Engine(kind: .claude, model: "sonnet").room, .max)
    }
}
