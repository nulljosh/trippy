import XCTest
@testable import TripwireCore

/// What a model is told, and how its answer is read.
final class BriefTests: XCTestCase {
    func testVerdictLine() {
        XCTAssertEqual(Brief.read("Did it.\n\nRESULT: fixed").summary, "Did it.")
        XCTAssertNil(Brief.read("Did it.\nRESULT: fixed").person)
        XCTAssertEqual(Brief.read("No.\n**RESULT: person - needs a store listing**").person, "needs a store listing")
        XCTAssertNil(Brief.read("no verdict at all").person)
    }

    func testHowATryEnds() {
        XCTAssertEqual(Brief.read("x\nRESULT: part - the web half").end, .part)
        XCTAssertEqual(Brief.read("x\nRESULT: done - web/a.css line 4 has it").end, .done("web/a.css line 4 has it"))
        XCTAssertEqual(Brief.read("x\nRESULT: done").end, .fixed, "done without proof does not count")
        XCTAssertEqual(Brief.read("RESULT: stuck - needs a store account").person, "needs a store account")
        XCTAssertTrue(Brief.readDone("CLOSE: a.css line 4").close)
        for no in ["KEEP: the Mac half is missing", "CLOSE:", "", "CLOSE: a.css\nKEEP: not sure"] { XCTAssertFalse(Brief.readDone(no).close, no) }
    }

    func testSortAnswer() {
        let v = Brief.readSort("Sure:\n```json\n[{\"n\":1,\"kind\":\"code\"},{\"n\":2,\"kind\":\"person\",\"why\":\"store\"},{\"n\":9,\"kind\":\"code\"}]\n```", count: 2)
        XCTAssertEqual(v, [0: Verdict(fixable: true, why: ""), 1: Verdict(fixable: false, why: "store")])
        XCTAssertTrue(Brief.readSort("I cannot", count: 2).isEmpty)
    }

    func testOnlyAClearYesMerges() {
        XCTAssertNil(Brief.readReview("MERGE"))
        XCTAssertNil(Brief.readReview("It settles the issue.\n**MERGE**"))
        XCTAssertEqual(Brief.readReview("HOLD: no check builds the app"), "no check builds the app")
        XCTAssertNotNil(Brief.readReview("MERGE\nHOLD: wait"), "a no wins")
        XCTAssertNotNil(Brief.readReview("I would not MERGE this"))
        XCTAssertEqual(Brief.readReview("**FIX: the link is dead**"), "the link is dead")
        XCTAssertNotNil(Brief.readReview(""))
    }

    func testWhatTheModelIsTold() {
        let i = issue(1), log = Brief.mend(i, diff: "+x", log: "VERSION is still 1.0", objection: nil), no = Brief.mend(i, diff: "+x", log: nil, objection: "The HTML is malformed")
        XCTAssertTrue(log.contains("VERSION is still 1.0") && log.contains(Brief.rules) && !log.contains("<objection>"))
        XCTAssertTrue(no.contains("The HTML is malformed") && no.contains("has to approve") && !no.contains("<failing_checks>"))
    }

    func testTheOwnersRulesReachTheWriterAndTheLastReader() {
        let was = UserDefaults.standard.string(forKey: "houseRules"); defer { UserDefaults.standard.set(was, forKey: "houseRules") }
        let i = Issue(repo: "me/air", number: 4, title: "Redesign", body: "")
        UserDefaults.standard.set("  ", forKey: "houseRules")
        XCTAssertFalse(Brief.fix(i, comments: [], log: nil).contains("owner_rules")); XCTAssertFalse(Brief.review(i, diff: "", checks: []).contains("<owner_rules>"))
        UserDefaults.standard.set("Never beige.", forKey: "houseRules")
        XCTAssertTrue(Brief.fix(i, comments: [], log: nil).contains("Never beige.")); XCTAssertTrue(Brief.review(i, diff: "", checks: []).contains("Never beige."))
    }

    func testPromptsFitASmallModel() {
        let long = String(repeating: "x", count: 60_000), i = Issue(repo: "a/b", number: 1, title: "T", body: long)
        for c in [8192, 16384, 32768] {
            let room = Engine(kind: .ollama, model: "m", context: c).room
            for p in [Brief.fix(i, comments: [long], log: long, room: room), Brief.again(i, diff: long, summary: "s", note: "n", room: room)] { XCTAssertLessThan(p.count, (c - 4400) * 3 - 1000, "\(c)") }
        }
        XCTAssertEqual(Engine(kind: .claude, model: "sonnet").room, .max)
    }

    func testAPartSaysSoInItsTitle() {
        let i = issue(1, "Landing page refresh")
        XCTAssertEqual(Fixer.title(i), "Fix: Landing page refresh"); XCTAssertEqual(Fixer.title(i, part: true), "Part of: Landing page refresh")
        XCTAssertTrue(Brief.done(i, why: "x").contains("named after the issue")); XCTAssertTrue(Brief.review(i, diff: "", checks: []).contains("something the product sells")); XCTAssertTrue(Brief.review(i, diff: "", checks: []).contains("trading with real money"))
    }

    func testTitles() {
        XCTAssertEqual(Fixer.title(issue(1, "(Note \"Elah\") Better icons")), "Fix: Better icons")
        XCTAssertEqual(Fixer.title(issue(1, "[tripwire] CI failing: Tests #5")), "Fix: CI: Tests #5")
    }

    func testPicksTheModel() {
        let e = Engine(kind: .claude, model: EngineKind.auto)
        XCTAssertEqual([1, 2, 3].map { e.at($0).model }, ["haiku", "sonnet", EngineKind.opus]); XCTAssertEqual(e.at(nil).model, "sonnet")
        XCTAssertEqual(e.at(3, thrifty: true).model, "sonnet"); XCTAssertEqual(e.at(1, thrifty: true).model, "haiku")
        XCTAssertTrue(e.at(1).climbs); XCTAssertFalse(e.at(3).climbs); XCTAssertEqual(e.at(1).top.model, EngineKind.opus)
        let own = Engine(kind: .claude, model: "haiku"); XCTAssertEqual(own.at(3).model, "haiku", "a picked model is kept"); XCTAssertEqual(own.top.model, "haiku")
        XCTAssertEqual(Brief.readSort(#"[{"n":1,"kind":"code","level":3}]"#, count: 1)[0]?.level, 3)
    }

    func testOpusIsNamedInFull() {
        XCTAssertEqual(Engine(kind: .claude, model: EngineKind.opus).label, "Claude Code (Opus 5.6)")
        XCTAssertEqual(EngineKind.claude.models.first, EngineKind.auto)
        XCTAssertEqual(EngineKind.title("sonnet"), "Sonnet")
    }

    func testOnlyALocalModelIsProofread() {
        XCTAssertNotNil(Engine(kind: .ollama, model: "m", proof: .init(model: "sonnet")).proof)
        XCTAssertNil(Engine(kind: .claude, model: "opus", proof: .init(model: "sonnet")).proof)
    }

    func testSignedOutStopsTheSweep() {
        XCTAssertTrue(Engine.trouble("Claude usage limit reached").stops)
        XCTAssertFalse(Engine.trouble("error_max_turns").stops)
    }
}
