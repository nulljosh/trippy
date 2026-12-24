import XCTest
@testable import TripwireCore

#if os(macOS)
/// The line for GitHub's machines.
final class QueueTests: XCTestCase {
    /// The line only counts with auto-merge off, and another test may have left it on.
    private var was: Any?
    override func setUp() { was = UserDefaults.standard.object(forKey: "autoMerge"); UserDefaults.standard.set(false, forKey: "autoMerge") }
    override func tearDown() { UserDefaults.standard.set(was, forKey: "autoMerge") }

    @MainActor func testAProjectWithThreeFixesInLineWaitsAndTheOthersGoOn() {
        let b = Board(store: nil); b.session = .signedIn
        func add(_ r: String, _ n: Int, _ s: Stage, _ c: PullStatus.Checks? = nil, _ t: String = "Fix it") {
            let i = Issue(repo: "me/" + r, number: n, title: t, body: ""); b.issues.append(i)
            b.set(i) { $0.stage = s; if c != nil { $0.pr = URL(string: "https://github.com/me/\(r)/pull/\(n + 100)") } }
            if let c { b.pulls[i.id] = PullStatus(checks: c) }
        }
        for n in 1...2 { add("a", n, .pr, .running) }; add("a", 3, .pr, .passed); add("a", 4, .open)
        XCTAssertEqual(b.inLine()["me/a"], 2); XCTAssertFalse(b.jammed(b.issues[3]))
        add("a", 5, .pr, .running); XCTAssertTrue(b.jammed(b.issues[3])); XCTAssertFalse(b.shouldCarryOn())
        add("a", 6, .open, nil, "[tripwire] App Store: A 1.0 for iPhone was rejected"); XCTAssertFalse(b.jammed(b.issues[5])); XCTAssertTrue(b.shouldCarryOn())
        add("b", 7, .open); XCTAssertFalse(b.jammed(b.issues[6]))
        XCTAssertEqual(b.waitingForMachines(in: nil), "1 waiting for GitHub's machines, ")
    }

    /// Two each in many projects is still a long line: nothing new is written until it is under twenty.
    @MainActor func testALongLineAcrossProjectsHoldsEveryNewFix() {
        let b = Board(store: nil); b.session = .signedIn
        func add(_ r: String, _ n: Int, _ s: Stage, _ t: String = "Fix it") {
            let i = Issue(repo: "me/" + r, number: n, title: t, body: ""); b.issues.append(i)
            b.set(i) { $0.stage = s; if s == .pr { $0.pr = URL(string: "https://github.com/me/\(r)/pull/\(n)") } }
            if s == .pr { b.pulls[i.id] = PullStatus(checks: .running) }
        }
        add("new", 1, .open)
        for n in 1..<Board.mostInLine { add("p\(n / 2)", n, .pr) }
        XCTAssertFalse(b.jammed(b.issues[0])); XCTAssertTrue(b.shouldCarryOn())
        add("last", 99, .pr); XCTAssertTrue(b.jammed(b.issues[0])); XCTAssertFalse(b.shouldCarryOn())
        add("air", 5, .open, "[tripwire] App Store: Air 1.0 was rejected"); XCTAssertTrue(b.shouldCarryOn())
        b.pulls["me/last#99"] = PullStatus(checks: .passed); XCTAssertFalse(b.jammed(b.issues[0]))
    }
}
#endif
