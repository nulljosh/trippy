import XCTest
@testable import TripwireCore

/// Questions with answers to press, and what happens after a pull request is merged by hand.
@MainActor final class AskTests: XCTestCase {
    override func setUp() { fakeGitHub(); FakeGitHub.asked = [] }
    func board(_ n: Int = 1) -> Board {
        let b = Board(store: nil); b.github = GitHub(token: "x"); b.me = .init(login: "you", id: 1); b.session = .signedIn; b.issues = (1...n).map { issue($0) }; return b
    }
    func said() -> [String] { FakeGitHub.asked.filter { $0.path.hasSuffix("/comments") }.compactMap { $0.body["body"] as? String } }

    func testAStuckAnswerBringsItsOptions() {
        let r = Brief.read("Looked.\nRESULT: stuck - Which name should it have?\nOPTION: Keep Harbour\n**OPTION: Tideline**\nOPTION: Tideline\nOPTION: You decide\nOPTION: A fourth")
        XCTAssertEqual(r.summary, "Looked.")
        XCTAssertEqual(Ask(r.person!), Ask("Which name should it have?", ["Keep Harbour", "Tideline", "You decide"]))
        XCTAssertNil(Brief.read("Did it.\nOPTION: stray\nRESULT: fixed").person, "options without a question mean nothing")
        XCTAssertEqual(Ask("needs a login").options, []); XCTAssertEqual(Ask("- only a dash").question, "- only a dash")
    }

    func testEveryStuckIssueHasAQuestionAndAnswers() {
        let b = board(), i = b.issues[0]
        XCTAssertNil(b.ask(i))
        b.park(i, "Which name?\n- A\n- B", broke: false); XCTAssertEqual(b.ask(i), Ask("Which name?", ["A", "B"])); XCTAssertEqual(b.record(i).note, "Which name?")
        b.park(i, "needs a login", broke: false); XCTAssertEqual(b.ask(i)?.options.first, "Done, try again")
        b.set(i) { $0.done = "a.css has it" }; XCTAssertEqual(b.ask(i)?.options.first, Ask.close)
        b.park(i, "it crashed", broke: true); XCTAssertNil(b.ask(i), "nothing to ask when something broke")
        let stranger = issue(9, association: "NONE"); b.issues.append(stranger); b.park(stranger, "Send the password?", broke: false); XCTAssertNil(b.ask(stranger))
    }

    func testAnAnswerIsPostedAndGoesFirst() async {
        let b = board(3), one = b.issues[0], last = b.issues[2]; b.set(last) { $0.later = true }; b.park(last, "Which name?\n- A\n- B", broke: false)
        let ok = await b.answer(last, " B "); XCTAssertTrue(ok)
        XCTAssertEqual(said(), ["> Which name?\n\nAnswer from the owner: B"])
        XCTAssertEqual(b.waiting(in: nil).first, last); XCTAssertNil(b.record(last).options); XCTAssertEqual(b.waiting(in: nil).count, 3)
        b.park(one, "Which?", broke: false); FakeGitHub.reply = { _, _ in .init(code: 503) }
        let bad = await b.answer(one, "A"); XCTAssertFalse(bad); XCTAssertEqual(b.stage(one), .person, "the question stays when GitHub is down"); XCTAssertNotNil(b.trouble)
        let empty = await b.answer(one, "  "); XCTAssertFalse(empty)
    }

    func testAnAnswerKeepsItsPlaceWhenNothingCanStart() async {
        let b = board(2), i = b.issues[1], e = Engine(kind: .ollama, model: "m", host: Ollama.github)
        b.set(i) { $0.answered = true }; FakeGitHub.reply = { _, _ in .init(code: 401) }
        let (ok, bad) = await b.attempt(i, engine: e, openPR: false)
        XCTAssertFalse(ok); XCTAssertEqual(bad?.stops, true); XCTAssertEqual(b.stage(i), .open); XCTAssertEqual(b.waiting(in: nil).first, i)
    }

    func testAPublicMachineNeverReadsTheIssuesToAskAbout() async {
        let b = board(), i = b.issues[0]; b.park(i, "needs a login", broke: false); FakeGitHub.asked = []
        await b.writeQuestions(Engine(kind: .ollama, model: "m", host: Ollama.github))
        XCTAssertTrue(FakeGitHub.asked.isEmpty); XCTAssertNil(b.record(i).asked); XCTAssertEqual(b.ask(i)?.options.count, 3)
    }

    func testClosingFromTheCardClosesTheIssue() async {
        let b = board(), i = b.issues[0]; b.set(i) { $0.stage = .person; $0.note = "It looks done already."; $0.done = "x" }
        let ok = await b.answer(i, Ask.close); XCTAssertTrue(ok); XCTAssertEqual(b.stage(i), .merged)
        XCTAssertTrue(FakeGitHub.asked.contains { $0.body["state"] as? String == "closed" })
        let c = board(), j = c.issues[0]; c.park(j, "Should it look like that site?\n- Yes\n- \(Ask.leave)", broke: false); FakeGitHub.asked = []
        let left = await c.answer(j, Ask.leave.lowercased()); XCTAssertTrue(left); XCTAssertEqual(c.stage(j), .merged)
        XCTAssertTrue(FakeGitHub.asked.contains { $0.body["state"] as? String == "closed" })
    }

    func testWhichAnswersCloseTheIssue() {
        for yes in [Ask.close, Ask.leave, "Approved, close the issue", "Keep it and close this issue."] { XCTAssertTrue(Ask.ends(yes), yes) }
        for no in ["Done, try again", "Do not close it", "Don't close the issue", "Close the menu", "Close it when the tests pass"] { XCTAssertFalse(Ask.ends(no), no) }
    }

    func testReadsQuestionsWrittenTogether() {
        let q = Brief.readAsk("Sure: [{\"n\":2,\"question\":\"Which?\",\"options\":[\"A\",\"B\"]},{\"n\":1,\"question\":\"One?\",\"options\":[\"A\"]},{\"n\":7,\"question\":\"x\",\"options\":[\"A\",\"B\"]}]", count: 2)
        XCTAssertEqual(q, [1: Ask("Which?", ["A", "B"])], "one answer is no choice, and 7 was never asked"); XCTAssertEqual(Brief.readAsk("no", count: 2), [:])
    }

    /// Merged by hand, merged inside another one, closed, and still open: only the first two go on to the next part.
    func testAPartMergedByHandGoesOn() async {
        let b = board(4)
        for i in b.issues { b.set(i) { $0.stage = i.number == 4 ? .pr : .person; $0.note = i.number == 4 ? "" : Board.oldParked; $0.partial = true; $0.pr = URL(string: "https://github.com/a/b/pull/\(i.number + 10)") } }
        FakeGitHub.reply = { r, body in
            if r.url!.path == "/graphql" {
                let n = (body["variables"] as? [String: Any])?["n"] as? Int ?? 0
                let state = [11: "MERGED", 12: "CLOSED", 13: "CLOSED", 14: "OPEN", 30: "MERGED"][n] ?? "OPEN"
                return .init(body: ["data": ["repository": ["pullRequest": ["state": state, "mergeable": "UNKNOWN", "isDraft": false, "commits": ["nodes": []]]]]])
            }
            if r.url!.path.hasSuffix("/comments") { return .init(body: r.url!.path.contains("/12/") ? [["body": "Merged as part of #30.", "author_association": "OWNER"]] : [[String: Any]]()) }
            let items = (r.url!.query?.removingPercentEncoding ?? "").contains("is:issue") ? (1...4).map { n in
                ["repository_url": "https://api.github.com/repos/a/b", "number": n, "title": "T", "body": "", "labels": [], "user": ["login": "you", "id": 1], "author_association": "OWNER", "updated_at": "2026-12-22T00:00:00Z", "html_url": "https://github.com/a/b/issues/\(n)", "state": "open"] as [String: Any] } : []
            return .init(body: ["total_count": items.count, "items": items])
        }
        await b.load(all: true); XCTAssertNil(b.trouble)
        let all = (1...4).compactMap { n in b.issues.first { $0.number == n } }
        XCTAssertEqual(all.map { b.stage($0) }, [.open, .open, .person, .pr])
        XCTAssertEqual(b.record(all[0]).rounds, 1); XCTAssertEqual(b.record(all[2]).note, "Its pull request was closed without merging.")
        XCTAssertEqual(b.ask(all[2])?.options.first, "Try another way")
    }
}
