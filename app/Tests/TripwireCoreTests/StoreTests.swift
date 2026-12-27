import XCTest
@testable import TripwireCore

final class StoreTests: XCTestCase {
    func v(_ p: String, _ n: String, _ s: String, _ ago: Double = 0) -> StoreVersion { StoreVersion(id: p + n, platform: p, number: n, state: s, at: Date().addingTimeInterval(-ago)) }

    func testAppsAndVersionsComeFromOneAnswer() throws {
        let d = Data(#"""
        {"data":[{"type":"apps","id":"2","attributes":{"name":"Zed","bundleId":"com.me.zed"},"relationships":{"appStoreVersions":{"data":[{"type":"appStoreVersions","id":"a"},{"type":"appStoreVersions","id":"b"}]}}},
                 {"type":"apps","id":"1","attributes":{"name":"Air","bundleId":"com.me.air","removed":false}},
                 {"type":"apps","id":"3","attributes":{"name":"Gone","bundleId":"com.me.gone","removed":true}}],
         "included":[{"type":"appStoreVersions","id":"a","attributes":{"platform":"IOS","versionString":"1.2","appVersionState":"READY_FOR_DISTRIBUTION","createdDate":"2026-12-07T07:19:57-08:00"}},
                     {"type":"appStoreVersions","id":"b","attributes":{"platform":"IOS","versionString":"1.6","appVersionState":"REJECTED","createdDate":"2026-12-18T07:19:57-08:00"}}]}
        """#.utf8)
        let apps = try StoreApp.read(d)
        XCTAssertEqual(apps.map(\.name), ["Air", "Zed"])
        XCTAssertEqual(apps[1].latest.map(\.number), ["1.6"]); XCTAssertEqual(apps[1].stage, .rejected)
        XCTAssertEqual(apps[1].facts, "Zed on iPhone: 1.6 is rejected, and 1.2 is live.")
    }

    func testAnAppFindsItsProjectByName() {
        let all: Set = ["me/bugle", "me/costanza", "me/pan", "me/pancake", "me/tocks", "me/me.github.io"]
        for (a, r) in [("Bugles", "me/bugle"), ("Co-Stanza", "me/costanza"), ("Pan Graphing", "me/pan"), ("Tocks", "me/tocks")] { XCTAssertEqual(Board.named(a, in: all), r) }
        XCTAssertNil(Board.named("Doorstock", in: all)); XCTAssertNil(Board.named("", in: all))
    }

    func testStages() {
        for (s, w) in [("REJECTED", StoreVersion.Stage.rejected), ("METADATA_REJECTED", .rejected), ("INVALID_BINARY", .rejected), ("DEVELOPER_REJECTED", .draft), ("PREPARE_FOR_SUBMISSION", .draft),
                       ("WAITING_FOR_REVIEW", .review), ("IN_REVIEW", .review), ("PENDING_DEVELOPER_RELEASE", .review), ("READY_FOR_DISTRIBUTION", .live)] { XCTAssertEqual(v("IOS", "1", s).stage, w, s) }
        let a = StoreApp(id: "1", name: "A", bundle: "", versions: [v("MAC_OS", "2", "READY_FOR_DISTRIBUTION"), v("IOS", "2", "REJECTED", 5), v("IOS", "1", "READY_FOR_DISTRIBUTION", 9)])
        XCTAssertEqual(a.stage, .rejected); XCTAssertEqual(a.latest.map(\.platform), ["IOS", "MAC_OS"])
    }

    func show(_ state: String, _ from: String) -> Data {
        Data(#"""
        {"submission":{"state":"\#(state)","platform":"IOS","appStoreVersionForReview":{"version":"1.6"}},"threads":[{"thread":{"id":"t"},"messages":[
          {"createdDate":"2026-12-22T05:21:49.152Z","messageBody":"Hello, <br><br>We noticed some issues.<br><h3>Review Environment</h3>Submission ID: 5edefa45<br>Review Device: iPad<br><br><h3>Guideline 5.1.1(ii) - Legal - Privacy</h3><b>Issue Description</b><br>The purpose string isn&#39;t clear.<br><h3>Support</h3>- Reply to this message","fromActor":{"actorType":"APPLE"}},
          {"createdDate":"2026-12-2\#(from == "us" ? 3 : 1)T05:21:49.152Z","messageBody":"Thanks","fromActor":{"actorType":"USER"}}],
          "rejections":[{"reasons":[{"reasonSection":"5.1.1","reasonDescription":"Legal: Privacy","reasonCode":"5.1.1"}]}]}]}
        """#.utf8)
    }
    func testRejectionKeepsWhatApplesAsksAndDropsTheRest() throws {
        let r = try XCTUnwrap(Rejection.read(show("UNRESOLVED_ISSUES", "apple")))
        XCTAssertEqual(r.rules, ["5.1.1 Legal: Privacy"]); XCTAssertEqual(r.version, "1.6"); XCTAssertFalse(r.answered)
        XCTAssertTrue(r.asks.hasPrefix("Guideline 5.1.1(ii)")); XCTAssertTrue(r.asks.contains("The purpose string isn't clear."))
        for no in ["Submission ID", "iPad", "Reply to this", "Hello", "<"] { XCTAssertFalse(r.asks.contains(no), no) }
        XCTAssertTrue(try XCTUnwrap(Rejection.read(show("UNRESOLVED_ISSUES", "us"))).answered)
        XCTAssertNil(r.reply)
        let ours = try XCTUnwrap(Rejection.read(show("UNRESOLVED_ISSUES", "us")))
        XCTAssertEqual(ours.reply, "Thanks"); XCTAssertEqual(ours.repliedAt, Rejection.dates.date(from: "2026-12-23T05:21:49.152Z"))
        XCTAssertNil(try Rejection.read(show("COMPLETE", "apple")))
    }

    func testSearchWords() {
        var w = SearchWords(id: "1", locale: "en-US", name: "Cyllene", subtitle: "App Store Connect on iPhone", about: "", field: "app store connect,testflight, review,review")
        XCTAssertEqual(w.problems.count, 4)   // in the subtitle, twice, a space, room left
        w.field = Array(repeating: "abcdefgh", count: 11).enumerated().map { "\($1)\($0 % 10)" }.joined(separator: ","); XCTAssertGreaterThan(w.field.count, 100)
        XCTAssertTrue(w.problems[0].contains("too long"))
        XCTAssertEqual(SearchWords.answer("Here.\nWORDS: Beta, builds,beta , sales"), "beta,builds,sales")
        XCTAssertNil(SearchWords.answer("I would pick builds"))
        XCTAssertLessThanOrEqual(SearchWords.answer("WORDS: " + (0..<40).map { "word\($0)" }.joined(separator: ","))!.count, 100)
    }

    @MainActor func testARejectionBecomesOneIssueInItsOwnProject() {
        let b = Board(store: nil), a = StoreApp(id: "1", name: "Air", bundle: "com.me.air", versions: [v("IOS", "1.6", "REJECTED")])
        b.apps = [a]; b.homes = ["1": "me/air"]
        XCTAssertNil(b.issue(for: a))
        b.issues = [Issue(repo: "me/air", number: 4, title: Board.title(a, a.versions[0]), body: "", labels: [], author: "me", association: "OWNER", updated: Date())]
        XCTAssertEqual(b.issue(for: a)?.number, 4); XCTAssertEqual(b.facts("me/air"), "Air on iPhone: 1.6 is rejected."); XCTAssertNil(b.facts("me/other"))
    }

    @MainActor func testAFixedRejectionIsNotFiledAgainUntilAppleSaysNoAgain() {
        let was = UserDefaults.standard.stringArray(forKey: "filedRejections"); defer { UserDefaults.standard.set(was, forKey: "filedRejections") }
        let b = Board(store: nil), a = StoreApp(id: "1", name: "Air", bundle: "", versions: [v("IOS", "1.6", "REJECTED")])
        func no(_ at: Double) -> Rejection { Rejection(thread: "", version: "1.6", platform: "IOS", rules: [], said: "No", at: Date(timeIntervalSince1970: at), answered: false) }
        b.apps = [a]; b.rejections["1"] = no(100); XCTAssertFalse(b.waitsForBuild(a))
        UserDefaults.standard.set([Board.mark(a.versions[0], no(100))], forKey: "filedRejections"); XCTAssertTrue(b.waitsForBuild(a))
        b.rejections["1"] = no(200); XCTAssertFalse(b.waitsForBuild(a))
    }

    func testTheVendorNumberAlsoComesFromAscsOwnSettings() {
        let own = Data(#"{"key_id":"x","vendor_number":"8712"}"#.utf8)
        XCTAssertEqual(SalesReports.vendor("", env: "", config: own), "8712"); XCTAssertEqual(SalesReports.vendor("55", env: "", config: own), "55")
        XCTAssertEqual(SalesReports.vendor("", env: "export ASC_VENDOR_NUMBER=99", config: own), "99"); XCTAssertNil(SalesReports.vendor("", env: "", config: Data()))
    }

    func testSalesFromApplesWebsiteAddUp() throws {
        func said(_ units: [Int], _ money: [Int]) -> Data {
            func one(_ n: String, _ v: [Int]) -> String { "{\"measure\":\"\(n)\",\"total\":\(v.reduce(0, +)),\"data\":[" + v.enumerated().map { String(format: "{\"date\":\"2026-%02d-%02dT00:00:00Z\",\"value\":%d}", 11 + $0.offset / 28, $0.offset % 28 + 1, $0.element) }.joined(separator: ",") + "]}" }
            return Data("{\"result\":{\"results\":[\(one("units", units)),\(one("proceeds", money))]}}".utf8)
        }
        let s = try Sales.web([("1", "Air", said([5] + Array(repeating: 1, count: 30), [2] + Array(repeating: 0, count: 30))), ("2", "Bay", said([0] + Array(repeating: 2, count: 30), [1] + Array(repeating: 1, count: 30))), ("3", "None", said([0], [0]))])
        XCTAssertEqual(s.apps.map(\.name), ["Bay", "Air"]); XCTAssertEqual(s.downloads, 95); XCTAssertEqual(s.lately, 90)
        XCTAssertEqual(s.income, ["USD": 33]); XCTAssertEqual(s.latelyIncome, ["USD": 30]); XCTAssertEqual(s.days.count, 30); XCTAssertEqual(s.days.last?.downloads, 3)
        XCTAssertEqual(s.rounded, true)   // whole dollars from the website: the page says "Up to"
        XCTAssertThrowsError(try Sales.web([("1", "Air", Data("no".utf8))]))
    }

    func testFactsReachTheFixerOnlyWhenThereAreSome() {
        let i = Issue(repo: "me/air", number: 4, title: "Why not on iOS?", body: "", labels: [], author: "me", association: "OWNER", updated: Date())
        XCTAssertTrue(Brief.fix(i, comments: [], log: nil, facts: "Air on iPhone: 1 is live.").contains("Air on iPhone: 1 is live."))
        XCTAssertFalse(Brief.fix(i, comments: [], log: nil).contains("app_store")); XCTAssertTrue(Brief.done(i, why: "x", facts: "Air is live.").contains("Air is live."))
        XCTAssertTrue(Board.aboutStore("Its iPhone app is in review since Monday")); XCTAssertFalse(Board.aboutStore("Fix the map colours"))
    }

    func testOnlyApplesCookiesAreKeptAndOldOnesAreDropped() {
        func c(_ n: String, _ d: String, _ e: TimeInterval?) -> HTTPCookie { var p: [HTTPCookiePropertyKey: Any] = [.name: n, .value: "1", .domain: d, .path: "/"]; if let e { p[.expires] = Date().addingTimeInterval(e) }; return HTTPCookie(properties: p)! }
        let back = AppleSession.cookies(AppleSession.text([c("a", ".apple.com", nil), c("b", "idmsa.apple.com", 3600), c("old", ".apple.com", -5), c("evil", "notapple.com", 3600)]))
        XCTAssertEqual(back.map(\.name).sorted(), ["a", "b"])
        XCTAssertFalse(AppleSession.apple("apple.com.evil.io")); XCTAssertEqual(AppleSession.cookies("junk").count, 0)
        XCTAssertEqual(AppleSignedIn.path("/v1/apps", [("filter[app]", "1 2")]), "/iris/v1/apps?filter%5Bapp%5D=1%202")
    }

    // MARK: icons

    static let dot = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
    actor Asked { var n = 0; func one() -> Int { n += 1; return n } }

    @MainActor func testAnIconIsDownloadedOnceAndIsThereAtTheNextLaunch() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), u = URL(string: "https://example.com/a.png")!, asked = Asked()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = Pictures(folder: dir) { _ in _ = await asked.one(); return Self.dot }
        XCTAssertNil(first.have(u))
        async let a = first.get(u); async let b = first.get(u)
        let (x, y) = await (a, b); XCTAssertNotNil(x); XCTAssertNotNil(y)
        let n = await asked.n; XCTAssertEqual(n, 1, "two rows share one download")
        let next = Pictures(folder: dir) { _ in XCTFail("it was on disk"); return Data() }
        XCTAssertNotNil(next.have(u), "at once, without waiting")
    }

    @MainActor func testAnIconThatFailsIsTriedAgainAndJunkIsNotKept() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), u = URL(string: "https://example.com/b.png")!, asked = Asked()
        defer { try? FileManager.default.removeItem(at: dir) }
        let p = Pictures(folder: dir, wait: 1) { _ in switch await asked.one() { case 1: throw Trouble("offline"); case 2: return Data("<html>".utf8); default: return Self.dot } }
        let got = await p.get(u); XCTAssertNotNil(got)
        let never = Pictures(folder: dir.appendingPathComponent("x"), wait: 1) { _ in Data("<html>".utf8) }
        let none = await never.get(u); XCTAssertNil(none); XCTAssertNil(never.have(u))
    }

    func testAnAppThatIsNotOnSaleTakesItsIconFromItsBuild() {
        let d = Data(#"{"data":[{"type":"builds","id":"1","attributes":{"iconAssetToken":{"templateUrl":"https://is1-ssl.mzstatic.com/image/thumb/x/AppIcon.png/{w}x{h}bb.{f}","width":120,"height":120}}}]}"#.utf8)
        XCTAssertEqual(Board.icon(build: d)?.absoluteString, "https://is1-ssl.mzstatic.com/image/thumb/x/AppIcon.png/512x512bb.png")
        XCTAssertNil(Board.icon(build: Data(#"{"data":[]}"#.utf8)))
    }

    @MainActor func testTheAppStoreListIsThereAtLaunch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let b = Board(store: dir.appendingPathComponent("state.json")), u = URL(string: "https://example.com/a.png")!
        b.apps = [StoreApp(id: "1", name: "Air", bundle: "com.me.air", versions: [v("IOS", "1.6", "REJECTED")])]; b.icons = ["1": u]; b.appsAt = Date(); b.saveApps()
        let next = Board(store: dir.appendingPathComponent("state.json"))
        XCTAssertEqual(next.apps.map(\.name), ["Air"]); XCTAssertEqual(next.icons["1"], u); XCTAssertEqual(next.turned.count, 1); XCTAssertNotNil(next.appsAt)
    }

    func testRemovedAppsGoOnlyWhenTheKeyIsForTheSameAccount() {
        func a(_ id: String) -> StoreApp { StoreApp(id: id, name: id, bundle: "", versions: []) }
        XCTAssertEqual(Board.current([a("1"), a("2"), a("old")], mine: [a("1"), a("2")]).map(\.id), ["1", "2"])
        XCTAssertEqual(Board.current([a("1"), a("2")], mine: [a("1"), a("other")]).count, 2); XCTAssertEqual(Board.current([a("1")], mine: []).count, 1)
    }

    // MARK: a short list

    func testTheListSaysEachThingOnce() {
        func a(_ v: [StoreVersion]) -> String { StoreApp(id: "1", name: "Air", bundle: "", versions: v).standing }
        XCTAssertEqual(a([v("IOS", "1.0.1", "READY_FOR_DISTRIBUTION"), v("MAC_OS", "1.0.1", "READY_FOR_DISTRIBUTION")]), "iPhone and Mac 1.0.1")
        XCTAssertEqual(a([v("IOS", "1.6", "WAITING_FOR_REVIEW"), v("MAC_OS", "1.6", "READY_FOR_DISTRIBUTION")]), "iPhone 1.6, Mac 1.6 live")
        XCTAssertEqual(a([v("IOS", "2.0", "REJECTED")]), "iPhone 2.0")
        XCTAssertEqual(Board.short("Pan Graphing", home: "me/pan"), "Pan"); XCTAssertEqual(Board.short("Trippy Issues", home: "me/trippy"), "Trippy")
        XCTAssertEqual(Board.short("Pan Graphing", home: nil), "Pan Graphing"); XCTAssertEqual(Board.short("Garage Doors", home: "me/shop"), "Garage Doors")
    }

    @MainActor func testAppsTakenOffSaleHaveTheirOwnPile() {
        func d(_ all: [Bool]) -> Data { try! JSONSerialization.data(withJSONObject: ["data": all.map { ["attributes": ["available": $0]] }]) }
        XCTAssertEqual(Board.pulled(d([false, false])), true); XCTAssertEqual(Board.pulled(d([false, true])), false); XCTAssertNil(Board.pulled(d([]))); XCTAssertNil(Board.pulled(Data()))
        let b = Board(store: nil); var gone = StoreApp(id: "2", name: "Old", bundle: "", versions: [v("IOS", "1.0", "READY_FOR_DISTRIBUTION")]); gone.pulled = true
        b.apps = [gone, StoreApp(id: "1", name: "Air", bundle: "", versions: [v("IOS", "1.0", "READY_FOR_DISTRIBUTION")]), StoreApp(id: "3", name: "Bad", bundle: "", versions: [v("IOS", "1.0", "REJECTED")])]
        XCTAssertEqual(b.shelves.map(\.name), ["Rejected", "Live", "Off sale"]); XCTAssertEqual(b.shelves.last?.apps.map(\.name), ["Old"])
    }
}
