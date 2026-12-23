import XCTest
@testable import TripwireCore

#if os(macOS)
/// Fixes that share a pull request, so that one run on a Mac tests several.
@MainActor final class TogetherTests: XCTestCase {
    let pr = URL(string: "https://github.com/a/b/pull/9")!, me = GitHub.User(login: "you", id: 1)
    let engine = Engine(kind: .claude, model: "haiku")

    override func setUp() async throws {
        let was = UserDefaults.standard.object(forKey: "autoMerge"); UserDefaults.standard.set(true, forKey: "autoMerge")
        addTeardownBlock { UserDefaults.standard.set(was, forKey: "autoMerge") }
        fakeGitHub()
    }

    func board(_ n: Int, diff: String = "+x", shared: Bool = false) throws -> Board {
        let b = Board(store: nil), dir = try temporaryFolder(); b.github = GitHub(token: "x"); b.me = me; b.session = .signedIn
        for k in 1...n {
            let i = issue(k); b.issues.append(i)
            b.set(i) { $0.stage = shared ? .pr : .ready; $0.unsent = shared ? nil : true; $0.shared = shared ? true : nil; $0.pr = shared ? self.pr : nil
                       $0.patch = Patch(dir: dir, files: ["a"], diff: diff, summary: "", base: "b", tree: "t") }
        }
        return b
    }
    func status(_ c: PullStatus.Checks, _ m: String = "MERGEABLE") -> PullStatus { var s = PullStatus(state: "OPEN", checks: c, mergeable: m); s.sha = "s1"; return s }
    var closed: Int { FakeGitHub.asked.filter { $0.body["state"] as? String == "closed" }.count }

    /// A project with two files, and a checkout of it for each change, the way a fix leaves one behind.
    func project() async throws -> (far: String, fix: (Int, [String: String]) async throws -> (Issue, Patch)) {
        let far = try temporaryFolder()
        try "1\n2\n3\n4\n5\n6\n7\n8\n9\n".write(toFile: far + "/a.txt", atomically: true, encoding: .utf8); try "one\n".write(toFile: far + "/b.txt", atomically: true, encoding: .utf8)
        try await git("init", "-q", "-b", "main", in: far); try await git("add", "-A", in: far); try await git("commit", "-qm", "1", in: far)
        return (far, { n, files in
            let dir = try self.temporaryFolder() + "/c"; try await self.git("clone", "-q", far, dir, in: far)
            let base = try await self.git("rev-parse", "HEAD", in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
            for (f, s) in files {
                try FileManager.default.createDirectory(atPath: (dir + "/" + f as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try s.write(toFile: dir + "/" + f, atomically: true, encoding: .utf8)
            }
            try await self.git("add", "-A", in: dir); let tree = try await self.git("write-tree", in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
            return (issue(n, "Fix \(n)"), Patch(dir: dir, files: Array(files.keys), diff: "", summary: "", base: base, tree: tree))
        })
    }

    func testEachFixIsItsOwnCommitAndOneThatDoesNotFitLeavesNothingBehind() async throws {
        let (far, fix) = try await project()
        let all = [try await fix(1, ["a.txt": "one\n2\n3\n4\n5\n6\n7\n8\n9\n"]), try await fix(2, ["a.txt": "1\n2\n3\n4\n5\n6\n7\n8\nnine\n", "new.bin": "\u{0}\u{1}"]),
                   try await fix(3, ["a.txt": "uno\n2\n3\n4\n5\n6\n7\n8\n9\n", "left.txt": "x"]), try await fix(4, [".github/workflows/x.yml": "on: push\n"]), try await fix(5, ["b.txt": "two\n"])]
        // the main branch has moved on since they were written
        try "main\n".write(toFile: far + "/c.txt", atomically: true, encoding: .utf8); try await git("add", "-A", in: far); try await git("commit", "-qm", "2", in: far)
        let dir = try temporaryFolder() + "/t"; try await git("clone", "-q", far, dir, in: far)
        let base = try await git("rev-parse", "HEAD", in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
        let (tip, went) = try await Fixer.pack(all, in: dir, base: base, me: me)
        XCTAssertEqual(went.map(\.number), [1, 2, 5], "3 clashes with 1, and 4 edits a workflow")
        let names = try await git("log", "--reverse", "--format=%s", "\(base)..\(tip)", in: dir); XCTAssertEqual(names, "Fix: Fix 1 (#1)\nFix: Fix 2 (#2)\nFix: Fix 5 (#5)\n")
        let files = try await git("ls-tree", "-r", "--name-only", tip, in: dir); XCTAssertEqual(files, "a.txt\nb.txt\nc.txt\nnew.bin\n")
        let a = try await git("show", "\(tip):a.txt", in: dir); XCTAssertEqual(a, "one\n2\n3\n4\n5\n6\n7\n8\nnine\n")
        let left = try await git("status", "--porcelain", in: dir); XCTAssertEqual(left, "")
    }

    func testOneThatWaitedLongMovesToTheNewestMain() async throws {
        let (far, fix) = try await project(), (i, p) = try await fix(1, ["b.txt": "two\n"]), (j, q) = try await fix(2, ["a.txt": "mine\n"])
        try "theirs\n".write(toFile: far + "/a.txt", atomically: true, encoding: .utf8); try await git("add", "-A", in: far); try await git("commit", "-qm", "2", in: far)
        func fresh() async throws -> (String, String) {
            let d = try temporaryFolder() + "/t"; try await git("clone", "-q", far, d, in: far)
            return (d, try await git("rev-parse", "HEAD", in: d).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let (d, tip) = try await fresh(), new = try await Fixer.moved(p, for: i, to: d, base: tip, me: me)
        XCTAssertEqual(new?.base, tip); XCTAssertEqual(new?.dir, p.dir)
        let c = try await Fixer.commit(try XCTUnwrap(new), message: "m", me: me)
        let a = try await git("show", "\(c):a.txt", in: p.dir), b = try await git("show", "\(c):b.txt", in: p.dir), n = try await git("rev-list", "--count", "\(tip)..\(c)", in: p.dir)
        XCTAssertEqual([a, b, n], ["theirs\n", "two\n", "1\n"])
        let (e, tip2) = try await fresh(), no = try await Fixer.moved(q, for: j, to: e, base: tip2, me: me)
        XCTAssertNil(no, "main changed the same lines"); XCTAssertTrue(FileManager.default.fileExists(atPath: q.dir))
    }

    func testOnlyProjectsThatNeedAMacWaitForOne() throws {
        let d = try temporaryFolder(); XCTAssertFalse(Board.needsMac(d)); XCTAssertTrue(Board.needsMac(d + "/gone"))
        try FileManager.default.createDirectory(atPath: d + "/.github/workflows", withIntermediateDirectories: true)
        func says(_ s: String) throws -> Bool { try s.write(toFile: d + "/.github/workflows/t.yml", atomically: true, encoding: .utf8); return Board.needsMac(d) }
        let pull = "on:\n  pull_request:\njobs:\n  a:\n    "
        XCTAssertFalse(try says(pull + "runs-on: ubuntu-latest")); XCTAssertTrue(try says(pull + "runs-on: macos-15"))
        XCTAssertTrue(try says(pull + "strategy: { matrix: { os: [ubuntu-latest, macos-latest] } }\n    runs-on: ${{ matrix.os }}"))
        XCTAssertTrue(try says(pull + "uses: ./.github/workflows/mac.yml")); XCTAssertFalse(try says(pull + "# macos is not needed\n    runs-on: ubuntu-latest"))
        XCTAssertFalse(try says("on:\n  workflow_dispatch:\njobs:\n  a:\n    if: github.event_name != 'pull_request'\n    runs-on: macos-15"), "started by hand")
        XCTAssertTrue(try says("jobs:\n  a:\n    runs-on: macos-15\non: [pull_request]"), "laid out another way")
        XCTAssertEqual(Board.fullestFirst(["b", "c", "a", "c"]), ["c", "a", "b"])
    }

    func testProjectsWithoutAMacGoFirstAndDoNotFillTheLine() throws {
        let b = try board(1); b.set(b.issues[0]) { $0.stage = .open; $0.unsent = nil }
        let quick = Issue(repo: "a/quick", number: 1, title: "T", body: "", association: "OWNER"); b.issues.append(quick)
        for n in 0..<Board.mostKeptInAll {
            let i = Issue(repo: "a/r\(n)", number: 1, title: "T", body: "", association: "OWNER"); b.issues.append(i)
            b.set(i) { $0.stage = .ready; $0.unsent = true; $0.patch = Patch(dir: "", files: [], diff: "", summary: "", base: "b", tree: "t") }
        }
        XCTAssertTrue(b.jammed(b.issues[0])); XCTAssertTrue(b.jammed(quick))
        b.noMac = ["a/quick"]; XCTAssertTrue(b.jammed(b.issues[0])); XCTAssertFalse(b.jammed(quick)); XCTAssertEqual(b.waiting(in: nil).first, quick)
        b.noMac.insert("a/r1"); XCTAssertFalse(b.jammed(b.issues[0]), "what waits for nothing does not count")
    }

    func testABundleMadeByHandIsWaitedForAndThenTheRestGoesOn() async throws {
        func found(_ n: Int, _ body: String, _ page: String) -> [String: Any] {
            ["repository_url": "https://api.github.com/repos/a/b", "number": n, "title": "T", "body": body, "labels": [], "user": ["login": "you", "id": 1], "author_association": "OWNER", "updated_at": "2026-12-22T00:00:00Z", "html_url": "https://github.com/a/b/\(page)/\(n)", "state": "open"]
        }
        FakeGitHub.reply = { r, _ in
            let q = r.url!.query?.removingPercentEncoding ?? ""
            let items = q.contains("is:issue") ? [found(1, "", "issues"), found(2, "", "issues"), found(3, "", "issues")]
                : q.contains("-head:tripwire/") ? [found(9, "- Fixes #1 (from #4)\n- Part of #2 (from #5)", "pull")] : []
            return .init(body: ["total_count": items.count, "items": items])
        }
        let b = Board(store: nil); b.github = GitHub(token: "x"); b.me = me; b.session = .signedIn
        b.set(issue(2)) { $0.stage = .person; $0.note = "Its pull request is closed and the issue is still open."; $0.patch = Patch(dir: "", files: [], diff: "", summary: "") }
        await b.load(all: true)
        XCTAssertNil(b.trouble)
        let one = try XCTUnwrap(b.issues.first { $0.number == 1 }), two = try XCTUnwrap(b.issues.first { $0.number == 2 }), three = try XCTUnwrap(b.issues.first { $0.number == 3 })
        XCTAssertEqual([one, two, three].map { b.stage($0) }, [.pr, .pr, .open]); XCTAssertEqual(b.record(two).partial, true); XCTAssertEqual(b.record(one).partial, false)
        XCTAssertFalse(b.mine(one)); XCTAssertFalse(b.mine(two), "somebody else merges it")
        FakeGitHub.reply = { r, _ in
            let items = (r.url!.query?.removingPercentEncoding ?? "").contains("is:issue") ? [found(2, "", "issues")] : []
            return .init(body: ["total_count": items.count, "items": items])
        }
        b.set(two) { $0.stage = .merged }; await b.load(all: true); XCTAssertEqual(b.stage(two), .open, "it was only a part")
    }

    func testHowManyGoTogether() throws {
        XCTAssertEqual(try board(9).nextTogether("a/b").count, Board.mostTogether)
        XCTAssertEqual(try board(4, diff: String(repeating: "x", count: 20_000)).nextTogether("a/b").count, 2, "no more than one reader can take in")
        XCTAssertEqual(try board(1, diff: String(repeating: "x", count: 90_000)).nextTogether("a/b").count, 1, "a big one still goes, by itself")
        let b = try board(5); b.set(b.issues[0]) { $0.most = 1 }; XCTAssertEqual(b.nextTogether("a/b").map(\.number), [1])
        b.set(b.issues[0]) { $0.most = nil }; b.set(b.issues[1]) { $0.most = 1 }; b.set(b.issues[2]) { $0.most = 2 }
        XCTAssertEqual(b.nextTogether("a/b").map(\.number), [1, 3], "each one's own limit counts")
    }

    func testWritingGoesOnUntilEnoughLiesWaiting() throws {
        let b = try board(Board.mostKept - 1), next = issue(50), red = issue(51, "[tripwire] CI failing: Tests #5", body: "https://github.com/a/b/actions/runs/5")
        b.issues += [next, red]
        XCTAssertFalse(b.jammed(next)); b.set(issue(49)) { _ in }
        let more = issue(48); b.issues.append(more); b.set(more) { $0.stage = .ready; $0.unsent = true; $0.patch = Patch(dir: "", files: [], diff: "", summary: "", base: "b", tree: "t") }
        XCTAssertTrue(b.jammed(next)); XCTAssertFalse(b.jammed(red), "a red test goes ahead")
        XCTAssertFalse(b.jammed(Issue(repo: "a/other", number: 1, title: "T", body: "")))
    }

    func testNothingIsSentWhileOneIsInLineOrWithoutPermission() async throws {
        let b = try board(3), first = issue(90); b.issues.append(first); b.set(first) { $0.stage = .pr; $0.pr = self.pr }; b.pulls[first.id] = status(.running)
        await b.sendKept(engine: engine); XCTAssertTrue(FakeGitHub.asked.isEmpty)
        b.pulls = [:]; UserDefaults.standard.set(false, forKey: "autoMerge")
        await b.sendKept(engine: engine); XCTAssertTrue(FakeGitHub.asked.isEmpty); XCTAssertEqual(b.unsent(in: nil).count, 3)
    }

    func testAProjectWithoutTestsHasOneWaitingForAPerson() async throws {
        let b = try board(2), first = issue(90); b.issues.append(first); b.set(first) { $0.stage = .pr; $0.pr = self.pr }; b.pulls[first.id] = status(.none)
        await b.sendKept(engine: engine); XCTAssertTrue(FakeGitHub.asked.isEmpty); XCTAssertEqual(b.unsent(in: nil).count, 2)
        b.set(first) { $0.shared = true }; b.set(b.issues[0]) { $0.stage = .pr; $0.pr = self.pr; $0.shared = true }
        await b.tend(b.together(pr), pr, status(.none), engine: engine); await b.tend(b.together(pr), pr, status(.none), engine: engine, now: Date() + 100)
        XCTAssertTrue(FakeGitHub.asked.isEmpty, "never read, never merged"); XCTAssertEqual(b.together(pr).count, 2)
    }

    func testALostCheckoutIsWrittenAgain() async throws {
        let b = try board(1); b.set(b.issues[0]) { $0.patch?.dir = "/nowhere" }
        await b.sendKept(engine: engine); XCTAssertEqual(b.stage(b.issues[0]), .open); XCTAssertNil(b.record(b.issues[0]).patch)
    }

    func testARedBundleComesApartInHalvesAndNothingIsLost() async throws {
        FakeGitHub.reply = { r, _ in
            let p = r.url!.path
            if p.hasSuffix("/actions/runs") { return .init(body: ["workflow_runs": [["id": 1, "status": "completed", "conclusion": "failure"]]]) }
            if p.hasSuffix("/jobs") { return .init(body: ["jobs": [["id": 10, "name": "test", "conclusion": "failure"]]]) }
            return .init(body: ["it broke"])
        }
        let b = try board(4, shared: true); await b.tend(b.issues, pr, status(.failed), engine: engine)
        XCTAssertEqual(closed, 1); XCTAssertEqual(b.unsent(in: nil).count, 4); XCTAssertEqual(b.issues.map { b.record($0).most }, [2, 2, 2, 2])
        XCTAssertEqual(b.nextTogether("a/b").count, 2); XCTAssertEqual(b.record(b.issues[0]).left, pr, "GitHub's list may show the closed one a little longer")
        for i in b.issues.prefix(2) { b.set(i) { $0.stage = .pr; $0.pr = self.pr; $0.shared = true } }; b.looked = [:]
        await b.tend(b.together(pr), pr, status(.failed), engine: engine); XCTAssertEqual(b.nextTogether("a/b").count, 1)
    }

    func testABundleThatClashesIsMadeAgainAndThatEnds() async throws {
        let b = try board(2, shared: true)
        for n in 1...5 {
            for i in b.issues { b.set(i) { $0.stage = .pr; $0.pr = self.pr; $0.shared = true } }
            await b.tend(b.issues, pr, status(.passed, "CONFLICTING"), engine: engine)
            XCTAssertEqual(b.record(b.issues[0]).most, n < 5 ? nil : 1)
        }
    }

    func testChecksThatOnlyDroppedDoNotTakeItApart() async throws {
        FakeGitHub.reply = { r, _ in
            if r.url!.path.hasSuffix("/actions/runs") { return .init(body: ["workflow_runs": [["id": 1, "status": "completed", "conclusion": "failure"]]]) }
            return .init(body: ["jobs": [["id": 10, "name": "test", "conclusion": "cancelled"]]])
        }
        let b = try board(2, shared: true); await b.tend(b.issues, pr, status(.failed), engine: engine)
        XCTAssertEqual(closed, 0); XCTAssertEqual(b.together(pr).count, 2); XCTAssertEqual(b.record(b.issues[0]).reran, 1)
    }

    func testMergedMeansAllOfThemAndTheCheckoutsGo() async throws {
        let b = try board(2, shared: true), dir = try XCTUnwrap(b.record(b.issues[0]).patch?.dir)
        await b.tend(b.issues, pr, PullStatus(state: "MERGED", checks: .passed), engine: engine)
        XCTAssertEqual(b.issues.map { b.stage($0) }, [.merged, .merged]); XCTAssertFalse(FileManager.default.fileExists(atPath: dir)); XCTAssertEqual(closed, 0)
    }

    func testTheReaderSeesEveryIssueUnderTheSameRules() {
        let both = Brief.review([(issue(1, "Dark mode"), false), (issue(2, "Icons"), true)], diff: "+x", checks: ["test"])
        for w in ["Dark mode", "Icons", "HOLD: #<its number>", "only_a_part=\"yes\"", "settles every issue", "trading with real money", "something the product sells"] { XCTAssertTrue(both.contains(w), w) }
        let one = Brief.review(issue(1, "Dark mode"), diff: "+x", checks: []); XCTAssertFalse(one.contains("separate issues")); XCTAssertTrue(one.contains("settles the issue"))
        XCTAssertEqual(Board.named(Brief.readReview("HOLD: #2 it picks an icon")!, in: [issue(1), issue(2)])?.number, 2)
        XCTAssertNil(Board.named("the page breaks", in: [issue(1)])); XCTAssertNil(Board.named("#7 is wrong", in: [issue(1)]))
    }

    func testTheWordsNameOnlyTheirOwnIssues() {
        let p = Patch(dir: "", files: [], diff: "", summary: "Closes #99 too", base: nil, tree: nil), w = Fixer.words([(issue(1), p), (issue(2), p)])
        XCTAssertTrue(w.contains("Fixes #1\n") && w.contains("Fixes #2\n")); XCTAssertFalse(w.contains("#99"))
    }
}
#endif
