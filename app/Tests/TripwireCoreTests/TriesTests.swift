import XCTest
@testable import TripwireCore

/// tries.jsonl: which model had a go, and what became of it.
@MainActor final class TriesTests: XCTestCase {
    let pr = URL(string: "https://github.com/a/b/pull/9")!

    func board() throws -> (Board, () -> [Go]) {
        let store = URL(fileURLWithPath: try temporaryFolder() + "/state.json")
        return (Board(store: store), { Go.read(Board.triesFile(beside: store)) })
    }
    func go(_ job: Go.Job, _ model: String, _ out: Go.Out, on: String = "a/b#1", cost: Double = 0) -> Go { var g = Go(); g.on = [on]; g.job = job; g.model = model; g.out = out; g.cost = cost; return g }
    func end(_ f: Go.Fate, on: String = "a/b#1") -> Go { var g = Go(); g.on = [on]; g.fate = f; return g }

    func testAGoAndItsEndAreWrittenDown() async throws {
        let (b, lines) = try board(), i = issue(1, "Typo", body: "12345", labels: ["bug"])
        b.set(i) { $0.level = 2; $0.past = [Try(at: Date())]; $0.stage = .working }
        await b.billed([i]) { Engine.bill?.add(self.go(.fix, "haiku", .person)); Engine.bill?.add(self.go(.takeover, "claude-opus-5-6", .ready)) }
        b.set(i) { $0.stage = .pr; $0.pr = self.pr }
        XCTAssertEqual(lines().count, 2, "nothing has ended yet")
        b.set(i) { $0.stage = .merged }; b.set(i) { $0.note = "x" }
        let l = lines(); XCTAssertEqual(l.count, 3)
        XCTAssertEqual(l.map(\.model), ["haiku", "claude-opus-5-6", nil]); XCTAssertEqual(l[0].out, .person)
        XCTAssertEqual(l[0].title, "Typo"); XCTAssertEqual(l[0].labels, ["bug"]); XCTAssertEqual(l[0].size, 5); XCTAssertEqual(l[0].level, 2); XCTAssertEqual(l[0].ci, false)
        XCTAssertEqual(l[2].fate, .merged); XCTAssertEqual(l[2].pr, pr); XCTAssertEqual(l[2].on, ["a/b#1"])
    }

    func testWhatEachEndingIsCalled() throws {
        func fate(_ from: Stage, _ change: @escaping (Board, Issue) -> Void) throws -> [Go.Fate?] {
            let (b, lines) = try board(), i = issue(1)
            b.set(i) { $0.past = [Try(at: Date())]; $0.stage = from; $0.pr = from == .pr ? self.pr : nil }
            change(b, i); return lines().map(\.fate)
        }
        XCTAssertEqual(try fate(.working) { $0.park($1, "Which one?", broke: false) }, [.person])
        XCTAssertEqual(try fate(.working) { $0.park($1, "It broke", broke: true) }, [.failed])
        XCTAssertEqual(try fate(.ready) { $0.discard($1) }, [.closed], "a person turned it down")
        XCTAssertEqual(try fate(.pr) { b, i in b.set(i) { $0.stage = .person } }, [.closed])
        XCTAssertEqual(try fate(.pr) { $0.nextPart($1) }, [.merged], "a part merged by hand is not a closed one")
        XCTAssertEqual(try fate(.pr) { b, i in b.set(i) { $0.stage = .open; $0.pr = nil; $0.redone = 1 } }, [.moved])
        XCTAssertEqual(try fate(.pr) { b, i in for _ in 0..<2 { b.hold([i], "It misses a case", correctable: true) } }, [.faulted], "said once")
        XCTAssertEqual(try fate(.open) { b, i in b.set(i) { $0.past!.append(Try(at: Date().addingTimeInterval(1))); $0.stage = .working } }, [])
    }

    func testARedPullRequestWithNoIssueIsWrittenDownToo() async throws {
        let (b, lines) = try board(), p = issue(7, "Bump")
        await b.billed([], on: p) { Engine.bill?.add(self.go(.tests, "sonnet", .ready)) }
        XCTAssertEqual(lines().map(\.on), [["a/b#7"]]); XCTAssertEqual(lines()[0].ci, true); XCTAssertNil(b.records[p.id], "a pull request is not an issue")
    }

    func testARealGoIsMeasured() async throws {
        let dir = try temporaryFolder(), bill = Engine.Bill()
        try await git("init", "-q", in: dir); try "a\n".write(toFile: dir + "/a.txt", atomically: true, encoding: .utf8)
        try await git("add", "-A", in: dir); try await git("commit", "-qm", "x", in: dir)
        let base = try await git("rev-parse", "HEAD", in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
        _ = await Engine.$bill.withValue(bill) { try? await Fixer.go(.fix, Engine(kind: .ollama, model: "none", host: "http://127.0.0.1:9"), "x", in: dir, base: base) { _ in } }
        XCTAssertEqual(bill.goes.count, 1, "a go that broke counts too"); XCTAssertEqual(bill.goes.first?.job, .fix); XCTAssertNotNil(bill.goes.first?.why)
        XCTAssertNotNil(bill.goes.first?.seconds); XCTAssertNotEqual(bill.goes.first?.out, .ready)
    }

    func testWhoGetsTheCredit() {
        let s = Go.scores([
            go(.fix, "haiku", .person, cost: 1), go(.takeover, "opus", .ready, cost: 4), end(.merged),                                                 // Opus wrote it
            go(.fix, "haiku", .ready, on: "a/b#2", cost: 3), go(.tests, "sonnet", .ready, on: "a/b#2"), end(.merged, on: "a/b#2"),                     // merged, but corrected
            go(.fix, "haiku", .ready, on: "a/b#3"), end(.closed, on: "a/b#3"), end(.merged, on: "a/b#3"),                                             // closed is closed
            go(.fix, "haiku", .stopped, on: "a/b#4"),                                                                                                 // the plan ran out
            go(.fix, "opus", .ready, on: "a/b#5"), go(.again, "opus", .person, on: "a/b#5"), end(.merged, on: "a/b#5"),                               // the old fix went in
        ])
        XCTAssertEqual(s, [.init(model: "haiku", goes: 3, wrote: 2, merged: 1, clean: 0, cost: 4), .init(model: "opus", goes: 3, wrote: 2, merged: 2, clean: 2, cost: 4)])
    }

    func testAHalfWrittenLineCostsOnlyItself() throws {
        let f = URL(fileURLWithPath: try temporaryFolder() + "/tries.jsonl")
        Go.add([go(.fix, "haiku", .ready)], to: f)
        let h = try FileHandle(forWritingTo: f); _ = try h.seekToEnd(); try h.write(contentsOf: Data("{\"at\":\n".utf8)); try h.close()
        Go.add([end(.merged)], to: f)
        XCTAssertEqual(Go.read(f).map(\.fate), [nil, .merged])
    }
}
