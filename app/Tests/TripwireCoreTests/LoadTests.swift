import XCTest
@testable import TripwireCore

#if os(macOS)
/// How much of the Mac a sweep may take.
final class LoadTests: XCTestCase {
    func testABusyMacGetsFewerFixes() {
        func most(_ l: Load, _ s: Load.Share = .automatic) -> Int { l.room(s).most(3) }
        XCTAssertEqual(most(Load(mine: 0.2, others: 0.3)), 3); XCTAssertEqual(Load().room().most(1), 1)
        XCTAssertEqual(most(Load(others: 0.5)), 1); XCTAssertEqual(most(Load(others: 0.8)), 0)
        XCTAssertEqual(most(Load(mine: 0.5)), 1, "its own use only slows it down, or it would wait for itself")
        XCTAssertEqual(most(Load(mine: 1)), 1)
        XCTAssertEqual(most(Load(heat: .fair)), 3); XCTAssertEqual(most(Load(heat: .serious)), 1); XCTAssertEqual(most(Load(heat: .critical)), 0)
        XCTAssertEqual(most(Load(memory: 2)), 1); XCTAssertEqual(most(Load(memory: 4)), 0); XCTAssertEqual(most(Load(saving: true)), 1)
        XCTAssertEqual(most(Load(others: 0.8, saving: true)), 0, "the stricter one counts")
    }

    func testThePickInSettings() {
        XCTAssertEqual(Load().room(.little).most(3), 1); XCTAssertEqual(Load(others: 0.5).room(.little).most(3), 0)
        XCTAssertEqual(Load(mine: 0.9, others: 0.9).room(.all).most(3), 3)
        XCTAssertEqual(Load(heat: .critical).room(.all).most(3), 0, "heat and memory count whatever was picked"); XCTAssertEqual(Load(memory: 2).room(.all).most(3), 1)
        var p = Pace(); p.take(Load(others: 0.9)); XCTAssertEqual(p.room.most(3), 0)
        p.pick(.all); XCTAssertEqual(p.room, .full, "at once, not after two minutes")
    }

    func testItNeverGoesBackAndForth() {
        let t = Date(); var p = Pace(), n = 0.0
        func look(_ others: Double) -> Int { n += 1; p.take(Load(others: others), now: t + n * Pace.every); return p.room.most(3) }
        XCTAssertEqual(look(0.1), 3); XCTAssertEqual(look(1), 3, "a spike changes nothing")
        XCTAssertEqual((0..<4).map { _ in look(0.1) }, [3, 3, 3, 3])
        let up = (0..<10).map { _ in look(1) }; XCTAssertEqual(up, up.sorted(by: >)); XCTAssertEqual(up.last, 0)
        let down = (0..<12).map { _ in look(0.1) }
        XCTAssertEqual(down, down.sorted(), "only ever more"); XCTAssertEqual(down.prefix(8).max(), 0, "two quiet minutes first"); XCTAssertEqual(down.last, 3, "and it recovers by itself")
        // Busy every other look for ten minutes: it may slow down, but it does not change its mind.
        let odd = (0..<40).map { look($0 % 2 == 0 ? 1 : 0.1) }; XCTAssertLessThanOrEqual(zip(odd, odd.dropFirst()).filter { $0 != $1 }.count, 2)
    }

    @MainActor func testASweepWaitsForTheMacAndSaysWhy() async {
        let b = Board(store: nil), e = Engine(kind: .codex, model: "default")
        var n = await b.allowed(e, 3); XCTAssertEqual(n, 3); XCTAssertNil(b.hold(e))
        b.mac.pace.take(Load(others: 0.9)); n = await b.allowed(e, 3); XCTAssertEqual(n, 0); XCTAssertTrue(b.full(e)); XCTAssertFalse(b.spent(e), "the plan has nothing to do with it")
        let wait = Task { await b.rest(e) }; try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(b.resting, "Waiting for this Mac"); XCTAssertEqual(b.progress, "Other programs need this Mac. Carrying on when there is room.")
        wait.cancel(); await wait.value; XCTAssertNil(b.resting)
        XCTAssertEqual(b.mac.words, "Using 0% of it now. Other programs need this Mac. Fixes wait.")
    }

    func testNoticesAnAppThatIsBusyWithNothing() {
        let t = Date(); var s = Spin()
        XCTAssertEqual((0..<8).map { s.hear(0.75, helpers: false, now: t + Double($0) * 15) }, [false, false, false, false, true, false, false, false], "once, after a minute")
        XCTAssertFalse(s.hear(0.75, helpers: true, now: t + 200), "a fix is in hand"); XCTAssertFalse(s.hear(0.75, helpers: false, now: t + 215)); XCTAssertTrue(s.hear(0.75, helpers: false, now: t + 275))
        let sample = """
            701 start  (in dyld) + 1896  [0x1]
            + 701 main  (in Trippy) + 9  [0x1]  App.swift:0
            + ! 2 closure #1 in StorePage.tabs(_:)  (in Trippy) + 444  [0x1]  StorePage.swift:51
            + ! : 1 closure #1 in Color.init(light:dark:_:_:)  (in Trippy) + 190  [0x1]  Look.swift:43
            + ! 1 closure #1 in StorePage.tabs(_:)  (in Trippy) + 911  [0x1]  StorePage.swift:51
            + 3 -[NSView layout]  (in AppKit) + 65  [0x1]
        """
        XCTAssertEqual(Spin.names(sample, app: "Trippy"), "closure #1 in StorePage.tabs(_:); closure #1 in Color.init(light:dark:_:_:)")
    }

    /// The numbers come from macOS, so this looks at real ones: a helper that works counts, and it goes last in line.
    func testMeasuresItsHelpersAndRunsThemLast() async throws {
        var m = Meter(); XCTAssertNil(m.read())
        let busy = Task { try await Shell.$yielding.withValue(true) { try await Shell.run("/bin/sh", ["-c", "(while :; do :; done) & k=$!; sleep 6; ps -o pri= -p $k; kill $k"]) } }
        try await Task.sleep(nanoseconds: 1_200_000_000)
        var r = try XCTUnwrap(m.read())
        // Last in line on a crowded Mac, the helper may only just have started, so it gets up to three more looks.
        for _ in 0..<3 where r.load.mine * Double(ProcessInfo.processInfo.activeProcessorCount) <= 0.3 {
            try await Task.sleep(nanoseconds: 1_200_000_000); r = try XCTUnwrap(m.read())
        }
        XCTAssertTrue(r.helpers)
        XCTAssertGreaterThan(r.load.mine * Double(ProcessInfo.processInfo.activeProcessorCount), 0.3); XCTAssertLessThanOrEqual(r.load.mine + r.load.others, 1.01)
        XCTAssertGreaterThan(Meter.named("xctest"), 0); XCTAssertEqual(Meter.named("no-such-program"), 0)
        let pri = try await busy.value.out.trimmingCharacters(in: .whitespacesAndNewlines); XCTAssertLessThanOrEqual(Int(pri) ?? 99, 20)
    }

    /// The whole file used to be written, and every page drawn again, for each open pull request once a minute.
    @MainActor func testNoNewsIsNotWrittenOrDrawn() {
        let b = Board(store: nil), i = issue(1, "T"); b.issues = [i]; b.set(i) { $0.stage = .pr }
        var drawn = 0; let c = b.objectWillChange.sink { drawn += 1 }; defer { c.cancel() }
        b.set(i) { $0.stage = .pr }; XCTAssertEqual(drawn, 0)
        b.set(i) { $0.stage = .merged }; XCTAssertEqual(drawn, 1)
    }
}
#endif
