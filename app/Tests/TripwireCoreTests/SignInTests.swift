import Combine
import XCTest
@testable import TripwireCore

@MainActor final class SignInTests: XCTestCase {
    typealias Answer = FakeGitHub.Answer
    let good = "ghp_" + String(repeating: "a", count: 36), other = "ghp_" + String(repeating: "b", count: 36)
    var store = MemoryStore()

    override func setUp() async throws {
        fakeGitHub(); store = MemoryStore()
        github()
    }

    /// A GitHub that knows one token per account and has no issues.
    func github(scopes: String? = "repo, workflow", knows: [String: Int]? = nil, down: URLError.Code? = nil) {
        let knows = knows ?? [good: 1]
        FakeGitHub.reply = { r, _ in
            if let down { return Answer(down: down) }
            guard let id = knows[(r.value(forHTTPHeaderField: "Authorization") ?? "").replacingOccurrences(of: "Bearer ", with: "")] else { return Answer(code: 401, body: ["message": "Bad credentials"]) }
            if r.url!.path == "/user" { return Answer(headers: scopes.map { ["X-OAuth-Scopes": $0] } ?? [:], body: ["login": "user\(id)", "id": id]) }
            return Answer(body: ["items": [Any](), "total_count": 0] as [String: Any])
        }
    }
    func board(_ saved: String? = nil, cli: String? = nil) -> Board {
        let b = Board(store: nil); store.value = saved; b.tokens = store; b.cli = { cli }; return b
    }
    func settle(_ flow: SignInFlow) async { await flow.task?.value; for _ in 0..<50 { await Task.yield() }; try? await Task.sleep(nanoseconds: 100_000_000) }
    func error(_ work: () async throws -> Void) async -> Trouble? { do { try await work(); return nil } catch { return error as? Trouble } }

    // MARK: pasting a token

    func testCleansWhatWasPasted() throws {
        let pat = "github_pat_" + String(repeating: "x", count: 60), old = String(repeating: "0a", count: 20)
        for t in [good, pat, old] { XCTAssertEqual(try GitHub.clean(t), t) }
        for t in ["  \(good)\n", "\"\(good)\"", "`\(good)`", "Bearer \(good)", "token \(good)", "TOKEN \(good) "] { XCTAssertEqual(try GitHub.clean(t), good, t) }
    }
    func testRefusesWhatIsNotAToken() {
        for t in ["", "   ", "hunter2", "ghp_short", "ghp_", good + " " + other, good + "\n" + other, "ssh-rsa AAAA", "someone@example.com", "ghp_" + String(repeating: "a", count: 20) + "\r\nX-Evil: 1"] {
            XCTAssertThrowsError(try GitHub.clean(t), t)
        }
    }
    // MARK: the saved list

    func testTheListIsThereAtOnceAndOnlyChangesAreRead() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("list-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("state.json")
        func row(_ n: Int, _ title: String, _ state: String = "open") -> [String: Any] {
            ["repository_url": "https://api.github.com/repos/a/b", "number": n, "title": title, "labels": [Any](), "author_association": "OWNER", "updated_at": "2026-12-0\(n)T00:00:00Z", "html_url": "https://github.com/a/b/issues/\(n)", "state": state]
        }
        var questions: [String] = []
        func answer(_ rows: [[String: Any]]) {
            FakeGitHub.reply = { r, _ in
                if r.url!.path == "/user" { return Answer(headers: ["X-OAuth-Scopes": "repo"], body: ["login": "user1", "id": 1] as [String: Any]) }
                let q = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value ?? ""
                if q.contains("is:pr") { return Answer(body: ["items": [Any](), "total_count": 0] as [String: Any]) }
                questions.append(q); return Answer(body: ["items": rows, "total_count": rows.count] as [String: Any])
            }
        }
        func open() -> Board { let b = Board(store: file); store.value = good; b.tokens = store; b.cli = { nil }; return b }
        answer([row(1, "one"), row(2, "two")])
        let first = open(); XCTAssertTrue(first.issues.isEmpty); await first.refresh()
        XCTAssertEqual(first.issues.count, 2); XCTAssertFalse(questions[0].contains("updated:"))

        let second = open(); XCTAssertEqual(second.issues.map(\.number).sorted(), [1, 2], "shown before GitHub is asked anything")
        answer([row(1, "one", "closed"), row(2, "two, edited"), row(3, "three")]); await second.refresh()
        XCTAssertTrue(questions[1].contains("updated:>=")); XCTAssertEqual(second.issues.map(\.title), ["three", "two, edited"])
        answer([row(3, "three")]); await second.refresh(all: true)
        XCTAssertFalse(questions[2].contains("updated:")); XCTAssertEqual(second.issues.map(\.number), [3])

        second.signOut(); XCTAssertTrue(Board(store: file).issues.isEmpty, "signing out forgets the list")
    }

    func testAPasswordIsNeverSent() async {
        let f = SignInFlow(); f.paste(board(), "my password"); await settle(f)
        XCTAssertNotNil(f.wrong); XCTAssertFalse(f.busy); XCTAssertTrue(FakeGitHub.asked.isEmpty)
    }
    func testPasteSignsInAndIsKept() async {
        let b = board(), f = SignInFlow(); f.paste(b, " \(good)\n"); await settle(f)
        XCTAssertEqual(b.session, .signedIn); XCTAssertEqual(b.me?.login, "user1"); XCTAssertEqual(store.value, good); XCTAssertNil(f.wrong); XCTAssertNotNil(b.loadedAt)
    }
    func testARefusedPasteIsNotKept() async {
        let b = board(), f = SignInFlow(); f.paste(b, other); await settle(f)
        XCTAssertNil(store.value); XCTAssertNil(b.github); XCTAssertTrue(f.wrong!.contains("no longer accepts")); XCTAssertFalse(f.busy)
    }
    func testPressingTwiceAsksOnce() async {
        let b = board(), f = SignInFlow(); f.paste(b, good); f.paste(b, good); await settle(f)
        XCTAssertEqual(FakeGitHub.asked.filter { $0.path == "/user" }.count, 1)
    }
    func testAfterAMistakeItCanBeTriedAgain() async {
        let b = board(), f = SignInFlow(); f.paste(b, other); await settle(f); f.paste(b, good); await settle(f)
        XCTAssertNil(f.wrong); XCTAssertEqual(b.session, .signedIn)
    }
    func testKeychainFailureIsSaid() async {
        store.works = false
        let b = board(), f = SignInFlow(); f.paste(b, good); await settle(f)
        XCTAssertEqual(b.session, .signedIn); XCTAssertTrue(b.trouble?.contains("Keychain") == true)
    }

    // MARK: what the token may do

    func testTokenWithoutRepoIsRefused() async {
        for s in ["", "read:org", "public_repo, gist"] {
            github(scopes: s); let b = board()
            let e = await error { try await b.signIn(good) }
            XCTAssertTrue(e?.text.contains("repo box") == true, s); XCTAssertNil(b.github)
        }
    }
    func testFineGrainedTokensListNoScopes() async throws {
        let pat = "github_pat_" + String(repeating: "x", count: 60)
        for s in [nil, ""] { github(scopes: s, knows: [pat: 1]); let b = board(); try await b.signIn(pat); XCTAssertEqual(b.session, .signedIn) }
    }
    func testTokenOnlyGoesToTheAPI() async throws {
        let b = board(good); await b.refresh()
        XCTAssertFalse(FakeGitHub.asked.isEmpty)
        for a in FakeGitHub.asked { XCTAssertEqual(a.host, "api.github.com"); XCTAssertEqual(a.auth, "Bearer \(good)") }
    }

    // MARK: opening the app

    func testFirstLaunchAsks() async { let b = board(); await b.refresh(); XCTAssertEqual(b.session, .out); XCTAssertNil(b.signInNote); XCTAssertNil(b.trouble) }
    func testSavedSignInIsUsed() async { let b = board(good, cli: other); await b.refresh(); XCTAssertEqual(b.session, .signedIn); XCTAssertEqual(b.token, good) }
    func testCommandLineToolIsUsedButNotCopied() async { let b = board(cli: good); await b.refresh(); XCTAssertEqual(b.session, .signedIn); XCTAssertNil(store.value) }
    func testDeadSavedSignInFallsBackToTheTool() async { let b = board(other, cli: good); await b.refresh(); XCTAssertEqual(b.session, .signedIn); XCTAssertNil(store.value) }
    func testDeadSavedSignInAsksAgainAndSaysWhy() async {
        let b = board(other); await b.refresh()
        XCTAssertEqual(b.session, .out); XCTAssertNotNil(b.signInNote); XCTAssertNil(store.value)
    }
    func testOfflineKeepsTheSignIn() async {
        github(down: .notConnectedToInternet); let b = board(good); await b.refresh()
        XCTAssertEqual(b.session, .offline); XCTAssertEqual(store.value, good); XCTAssertTrue(b.trouble!.contains("internet"))
        github(); await b.refresh(); XCTAssertEqual(b.session, .signedIn)
    }
    func testGitHubBeingBrokenKeepsTheSignIn() async {
        for code in [403, 500, 503] {
            FakeGitHub.reply = { _, _ in Answer(code: code, body: ["message": "oops"]) }
            let b = board(good); await b.refresh(); XCTAssertEqual(b.session, .offline, "\(code)"); XCTAssertEqual(store.value, good)
        }
    }
    func testPreviewsNeverSignIn() async { let b = Board.sample(); await b.refresh(); XCTAssertEqual(b.session, .signedIn); XCTAssertTrue(FakeGitHub.asked.isEmpty) }

    // MARK: a slow start

    /// The look that comes round every minute, at the speed of a test, until it has come round `n` times.
    func rounds(_ b: Board, _ n: Int = 3) async {
        let c = Clock(), loop = Task { await b.keepFresh(every: 0.01) { c.waits.append(0) } }
        for _ in 0..<1000 where c.waits.count < n { try? await Task.sleep(nanoseconds: 10_000_000) }
        loop.cancel(); await loop.value
    }

    func testAToolThatWasSilentAtLaunchSignsInOnALaterLook() async {
        var tool: String?
        let b = board(); b.cli = { tool }; await b.refresh(); await rounds(b)
        XCTAssertEqual(b.session, .out); XCTAssertTrue(FakeGitHub.asked.isEmpty)
        tool = good; await rounds(b)
        XCTAssertEqual(b.session, .signedIn); XCTAssertEqual(b.me?.login, "user1"); XCTAssertNotNil(b.loadedAt); XCTAssertNil(store.value)
    }
    func testTheToolIsAskedTwiceAtLaunch() async {
        var asks = 0
        let b = board(); b.cli = { asks += 1; return asks > 1 ? self.good : nil }; await b.refresh()
        XCTAssertEqual(b.session, .signedIn); XCTAssertEqual(asks, 2); XCTAssertNil(store.value)
    }
    func testSigningOutOnPurposeStaysOutWhenTheToolAnswers() async {
        let b = board(good, cli: good); await b.refresh(); b.signOut(); let asked = FakeGitHub.asked.count
        await rounds(b); XCTAssertEqual(b.session, .out)
        let next = Board(store: nil); next.tokens = store; next.cli = { self.good }; await next.refresh(); await rounds(next)  // the next launch
        XCTAssertEqual(next.session, .out); XCTAssertEqual(FakeGitHub.asked.count, asked, "GitHub is not even asked")
        store.works = false  // a Keychain that would not keep the mark
        let third = board(cli: good); await third.refresh(); XCTAssertEqual(third.session, .signedIn)
        third.signOut(); await rounds(third); XCTAssertEqual(third.session, .out)
    }
    func testAskingAgainChangesNothingUntilItWorks() async {
        var tool: String?, seen: [Session] = []
        let b = board(); b.cli = { tool }; await b.refresh()
        b.issues = [issue()]; b.signInNote = "why"
        let watch = b.$session.dropFirst().sink { seen.append($0) }
        tool = other; await b.askAgain(); await b.askAgain()
        XCTAssertTrue(seen.isEmpty, "no flicker"); XCTAssertEqual(b.issues.count, 1); XCTAssertEqual(b.signInNote, "why"); XCTAssertNil(b.trouble)
        XCTAssertEqual(FakeGitHub.asked.count, 1, "a refused sign-in is not sent again every minute")
        tool = good; await b.askAgain(); watch.cancel()
        XCTAssertEqual(seen, [.signedIn]); XCTAssertEqual(b.issues.count, 1); XCTAssertNil(b.signInNote)
    }
    func testAskingAgainGivesWayToAPersonSigningIn() async {
        let (login, _) = device([no("authorization_pending")])
        var press = false
        let b = board(), f = SignInFlow(login: DeviceLogin(id: login.id)); await b.refresh()
        b.cli = { if press { f.device(b) { _ in } }; return self.good }
        func letGo() async { f.cancel(); for _ in 0..<500 where b.signing > 0 { try? await Task.sleep(nanoseconds: 10_000_000) } }
        f.device(b) { _ in }; await b.askAgain(); XCTAssertEqual(b.session, .out, "someone is typing their code")
        await letGo(); press = true  // Sign In is pressed while the tool is still answering
        await b.askAgain(); XCTAssertEqual(b.session, .out); XCTAssertTrue(f.busy)
        await letGo(); press = false
        await b.askAgain(); XCTAssertEqual(b.session, .signedIn)
    }
    func testWithoutAToolNothingAsksAgain() async {  // the iPhone has none, and the samples have no account
        let b = board(); b.cli = nil; await b.refresh(); await rounds(b)
        XCTAssertEqual(b.session, .out)
        let s = Board.sample(); await rounds(s)
        XCTAssertEqual(s.session, .signedIn); XCTAssertTrue(FakeGitHub.asked.isEmpty)
    }

    // MARK: leaving

    func testSignOutClearsEverythingAndSticks() async {
        let b = board(good, cli: good); await b.refresh()
        b.issues = [Issue(repo: "a/b", number: 1, title: "T", body: "")]; b.signOut()
        XCTAssertEqual(b.session, .out); XCTAssertNil(b.me); XCTAssertNil(b.github); XCTAssertEqual(b.token, ""); XCTAssertTrue(b.issues.isEmpty); XCTAssertNotEqual(store.value, good)
        let next = Board(store: nil); next.tokens = store; next.cli = { self.good }; await next.refresh()
        XCTAssertEqual(next.session, .out)
        let f = SignInFlow(); f.borrow(next, good); await settle(f)  // choosing the tool's sign-in undoes it
        XCTAssertEqual(next.session, .signedIn); XCTAssertNil(store.value)
    }
    func testRevokedWhileRunning() async {
        let b = board(good); await b.refresh(); b.issues = [Issue(repo: "a/b", number: 1, title: "T", body: "")]
        github(knows: [:]); await b.refresh()
        XCTAssertEqual(b.session, .out); XCTAssertNotNil(b.signInNote); XCTAssertTrue(b.issues.isEmpty)
    }
    func testAnotherAccountDoesNotInheritTheList() async throws {
        github(knows: [good: 1, other: 2]); let b = board(); try await b.signIn(good); b.issues = [Issue(repo: "a/b", number: 1, title: "T", body: "")]
        try await b.signIn(good); XCTAssertEqual(b.issues.count, 1)
        try await b.signIn(other); XCTAssertEqual(b.me?.id, 2); XCTAssertTrue(b.issues.isEmpty)
    }

    // MARK: the short code

    final class Clock: @unchecked Sendable { var waits: [Double] = [] }
    func device(_ answers: [Answer], expires: Int = 900, page: String = "https://github.com/login/device", id: String = "Ov23test") -> (DeviceLogin, Clock) {
        var left = answers; let token = good
        FakeGitHub.reply = { r, _ in
            switch r.url!.path {
            case "/login/device/code": return Answer(body: ["device_code": "dev", "user_code": "WDJB-MJHT", "verification_uri": page, "expires_in": expires, "interval": 5] as [String: Any])
            case "/login/oauth/access_token": return left.count > 1 ? left.removeFirst() : left[0]
            case "/user": return Answer(code: r.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)" ? 200 : 401, headers: ["X-OAuth-Scopes": "repo"], body: ["login": "you", "id": 1] as [String: Any])
            default: return Answer(body: ["items": [Any](), "total_count": 0] as [String: Any])
            }
        }
        let c = Clock(); return (DeviceLogin(id: id) { c.waits.append($0) }, c)
    }
    func no(_ e: String) -> Answer { Answer(body: ["error": e]) }
    var yes: Answer { Answer(body: ["access_token": good, "token_type": "bearer", "scope": "repo"]) }

    func testCodeSignsIn() async {
        let (login, clock) = device([no("authorization_pending"), no("authorization_pending"), yes])
        let b = board(), f = SignInFlow(login: login); var opened: URL?
        f.device(b) { opened = $0.verificationUri; XCTAssertEqual($0.userCode, "WDJB-MJHT") }; await settle(f)
        XCTAssertEqual(opened?.absoluteString, "https://github.com/login/device"); XCTAssertEqual(clock.waits, [5, 5, 5])
        XCTAssertEqual(b.session, .signedIn); XCTAssertEqual(store.value, good); XCTAssertNil(f.code)
        let first = FakeGitHub.asked[0].body
        XCTAssertEqual(first["client_id"] as? String, "Ov23test"); XCTAssertEqual(first["scope"] as? String, "repo workflow")
        XCTAssertEqual(FakeGitHub.asked[1].body["device_code"] as? String, "dev")
    }
    func testSlowsDownWhenAsked() async throws {
        let (login, clock) = device([no("slow_down"), Answer(body: ["error": "slow_down", "interval": 30] as [String: Any]), yes])
        _ = try await login.wait(for: try await login.start()); XCTAssertEqual(clock.waits, [5, 10, 30])
    }
    func testLosingTheNetworkMidwayIsFine() async throws {
        let (login, _) = device([Answer(down: .networkConnectionLost), Answer(code: 502), yes])
        let t = try await login.wait(for: try await login.start()); XCTAssertEqual(t, good)
    }
    func testSayingNo() async { let (l, _) = device([no("access_denied")]); let e = await error { _ = try await l.wait(for: try await l.start()) }; XCTAssertTrue(e!.text.contains("said no")) }
    func testCodeRunsOut() async {
        for (l, c) in [device([no("expired_token")]), device([no("authorization_pending")], expires: 12)] {
            let e = await error { _ = try await l.wait(for: try await l.start()) }
            XCTAssertEqual(e?.text, DeviceLogin.late); XCTAssertLessThanOrEqual(c.waits.count, 3)
            break  // each device() replaces the fake, so the second is checked below
        }
        let (l, c) = device([no("authorization_pending")], expires: 12)
        let e = await error { _ = try await l.wait(for: try await l.start()) }
        XCTAssertEqual(e?.text, DeviceLogin.late); XCTAssertEqual(c.waits.count, 3)
    }
    func testUnknownAnswerStops() async { let (l, c) = device([no("device_flow_disabled")]); let e = await error { _ = try await l.wait(for: try await l.start()) }; XCTAssertNotNil(e); XCTAssertEqual(c.waits.count, 1) }
    func testOnlyOpensGitHub() async {
        for page in ["https://github.com.evil.example/login", "http://github.com/login/device", "https://evil.example"] {
            let (l, _) = device([yes], page: page); let e = await error { _ = try await l.start() }; XCTAssertNotNil(e, page)
        }
    }
    func testCancelLeavesNobodySignedIn() async {
        let (login, _) = device([no("authorization_pending")])
        let slow = DeviceLogin(id: login.id); let b = board(), f = SignInFlow(login: slow)
        f.device(b) { _ in }; for _ in 0..<40 where f.code == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertNotNil(f.code); f.cancel(); await settle(f)
        XCTAssertNil(f.code); XCTAssertFalse(f.busy); XCTAssertNil(f.wrong); XCTAssertNil(b.github); XCTAssertNil(store.value)
    }
    func testNoButtonWithoutAnApp() { XCTAssertFalse(DeviceLogin(id: "").ready); XCTAssertTrue(DeviceLogin(id: "x").ready) }

    func testKeychain() throws {
        let k = KeychainStore("test-\(UUID().uuidString)"); defer { k.write("") }
        XCTAssertNil(k.read())
        guard k.write("one") else { throw XCTSkip("this machine has no unlocked keychain") }
        XCTAssertEqual(k.read(), "one"); k.write("two"); XCTAssertEqual(k.read(), "two"); k.write(""); XCTAssertNil(k.read())
    }
}
