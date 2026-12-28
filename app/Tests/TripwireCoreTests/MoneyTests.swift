import XCTest
@testable import TripwireCore

final class MoneyTests: XCTestCase {
    let head = "SKU\tTitle\tProduct Type Identifier\tUnits\tDeveloper Proceeds\tCurrency of Proceeds\tApple Identifier\tParent Identifier"
    func report(_ lines: [String]) -> [Sales.Row] { Sales.rows(([head] + lines).joined(separator: "\r\n")) }

    /// Updates and second downloads are not downloads, and what is bought inside an app belongs to it.
    func testAddsUpAnApp() {
        let all = report(["app.a\tHarbour\t1F\t10\t0\tUSD\t111\t ", "app.a\tHarbour\t7F\t50\t0\tUSD\t111\t ", "app.a\tHarbour\t3F\t4\t0\tUSD\t111\t ",
                          "app.a.pro\tHarbour Pro\tIAY\t2\t0.84\tCAD\t222\tapp.a", "app.a.pro\tHarbour Pro\tIAY\t-1\t0.84\tCAD\t222\tapp.a"])
        let s = Sales.add(all: all, days: [("2026-12-01", report(["app.a\tHarbour\t1\t3\t0.7\tUSD\t111\t "]))])
        XCTAssertEqual(s.apps.count, 1); let a = s.apps[0]
        XCTAssertEqual(a.name, "Harbour"); XCTAssertEqual(a.appID, "111"); XCTAssertEqual(a.downloads, 10); XCTAssertEqual(a.lately, 3)
        XCTAssertEqual(a.income["CAD"]!, 0.84, accuracy: 0.001); XCTAssertEqual(s.latelyIncome["USD"]!, 2.1, accuracy: 0.001)
        XCTAssertEqual(s.days, [Sales.Day(date: "2026-12-01", downloads: 3)])
    }

    /// No day is in two reports, and on the first of January the whole old year is covered.
    func testPlansReports() {
        let noon = ISO8601DateFormatter().date(from: "2026-03-03T20:00:00Z")!
        let p = Sales.plan(noon)
        XCTAssertEqual(p.years, ["2024", "2025"]); XCTAssertEqual(p.months, ["2026-01", "2026-02"]); XCTAssertEqual(p.thisMonth, ["2026-03-01", "2026-03-02"])
        XCTAssertEqual(p.last30.count, 30); XCTAssertEqual(p.last30.last, "2026-03-02"); XCTAssertEqual(p.last30.first, "2026-02-01")
        let new = Sales.plan(ISO8601DateFormatter().date(from: "2027-01-01T20:00:00Z")!)
        XCTAssertEqual(new.years, ["2024", "2025"]); XCTAssertEqual(new.months.count, 11); XCTAssertEqual(new.thisMonth.count, 31)
        XCTAssertEqual(Sales.days(in: "2026-02").count, 28)
    }

    func testMoneyInOneCurrency() {
        XCTAssertEqual(Cash.total(["CAD": 2, "USD": 3], rates: ["USD": 0.75], in: "CAD")!, 6, accuracy: 0.001)
        XCTAssertEqual(Cash.total(["CAD": 2, "USD": 3], rates: ["USD": 0.75], in: "USD")!, 4.5, accuracy: 0.001)
        XCTAssertEqual(Cash.total(["CAD": 2, "USD": 3], rates: ["USD": 0.75, "EUR": 0.6], in: "EUR")!, 3.6, accuracy: 0.001)
        XCTAssertEqual(Cash.total(["EUR": 5], rates: [:], in: "EUR"), 5, "no rates needed for your own money")
        XCTAssertNil(Cash.total(["CAD": 1], rates: ["USD": 0.75], in: "JPY"), "never a number in the wrong currency")
        XCTAssertEqual(Cash.total([:], rates: [:], in: "JPY"), 0)
        XCTAssertNil(Cash.total(["EUR": 1], rates: [:], in: "CAD"))
    }

    /// Stripe's tool: who is signed in, what is asked, and where to wait for the browser.
    func testStripeTool() throws {
        XCTAssertTrue(Stripe.signedIn("    account_id = \"acct_1\"\n")); XCTAssertFalse(Stripe.signedIn("color = \"\"")); XCTAssertFalse(Stripe.signedIn("account_id = \"\""))
        XCTAssertTrue(Stripe.signedIn("account_id = 'acct_1'\n"), "newer versions of the tool write single quotes")
        XCTAssertEqual(Stripe.words("balance", post: nil, once: nil), ["get", "/v1/balance", "--live"])
        XCTAssertEqual(Stripe.words("prices", post: ["b": "2", "a": "1"], once: "k"), ["post", "/v1/prices", "--live", "-d", "a=1", "-d", "b=2", "--confirm", "-i", "k"])
        let p = try JSONDecoder().decode(Stripe.Pairing.self, from: Data(##"{"browser_url":"https://dashboard.stripe.com/x","verification_code":"a-b","next_step":"stripe login --complete 'https://dashboard.stripe.com/poll?t=1'"}"##.utf8))
        XCTAssertEqual(p.wait, "https://dashboard.stripe.com/poll?t=1")
    }

    /// RevenueCat's answer counts only on its own address and only with the word Trippy sent.
    func testCatSignIn() async throws {
        XCTAssertEqual(try CatSignIn.code("GET /revenuecat?code=abc&state=s HTTP/1.1\r\nHost: x", state: "s"), "abc")
        XCTAssertNil(try CatSignIn.code("GET /revenuecat?code=abc&state=other HTTP/1.1", state: "s"))
        XCTAssertNil(try CatSignIn.code("GET /favicon.ico HTTP/1.1", state: "s")); XCTAssertNil(try CatSignIn.code("", state: "s"))
        XCTAssertThrowsError(try CatSignIn.code("GET /revenuecat?error=access_denied&state=s HTTP/1.1", state: "s"))
        let u = CatSignIn.page(client: "c", state: "s", proof: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk").absoluteString   // the example in RFC 7636
        XCTAssertTrue(u.contains("code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&"), u)
        XCTAssertEqual(try CatSignIn.code("GET /producthunt?code=abc&state=s HTTP/1.1", state: "s", from: "Product Hunt"), "abc")
        XCTAssertNil(try CatSignIn.code("GET /revenuecat?code=abc&state=s HTTP/1.1", state: "s", from: "Product Hunt"))
        XCTAssertFalse(HuntSignIn.client.contains("_ID"))
        // Through the real door, the way a browser comes in.
        let door = try CatSignIn.Door(state: "s"); defer { door.close() }
        async let code = door.wait(10)
        for _ in 0..<20 { if let (_, r) = try? await URLSession.shared.data(from: URL(string: CatSignIn.back + "?code=xyz&state=s")!), (r as? HTTPURLResponse)?.statusCode == 200 { break }; try await Task.sleep(nanoseconds: 100_000_000) }
        let got = try await code; XCTAssertEqual(got, "xyz")
    }

    /// A pass that still works is used as it is, and a pasted key stays a key.
    func testCatPass() async throws {
        final class Jar: TokenStore, @unchecked Sendable { var s: String?; init(_ s: String?) { self.s = s }; func read() -> String? { s }; func write(_ v: String) -> Bool { s = v; return true } }
        let p = CatPass(access: "atk", refresh: "rtk", client: "c", until: Date().addingTimeInterval(3600))
        let a = try await CatPass.current(Jar(p.text)), b = try await CatPass.current(Jar("sk_1")), c = try await CatPass.current(Jar(""))
        XCTAssertEqual(CatPass(p.text), p); XCTAssertEqual(a, "atk"); XCTAssertEqual(b, "sk_1"); XCTAssertNil(c)
    }

    func testStripe() {
        let e = [Stripe.Entry(id: "1", net: 970, currency: "cad", type: "charge", created: 100), Stripe.Entry(id: "2", net: -970, currency: "cad", type: "payout", created: 100),
                 Stripe.Entry(id: "3", net: -200, currency: "cad", type: "refund", created: 10), Stripe.Entry(id: "4", net: 500, currency: "jpy", type: "charge", created: 100)]
        XCTAssertEqual(Stripe.income(e)["CAD"]!, 7.7, accuracy: 0.001); XCTAssertEqual(Stripe.income(e)["JPY"], 500); XCTAssertEqual(Stripe.income(e, since: Date(timeIntervalSince1970: 50))["CAD"], 9.7)
        let year = Stripe.Sub(id: "s", items: .init(data: [.init(price: .init(unit_amount: 2400, currency: "cad", recurring: .init(interval: "year", interval_count: 1)), quantity: 2)], has_more: false))
        XCTAssertEqual(Stripe.monthly([year])["CAD"]!, 4, accuracy: 0.001)
        XCTAssertEqual(Stripe.form(["recurring[interval]": "month"]), "recurring%5Binterval%5D=month")
        XCTAssertEqual(StripePrice(id: "a", product: "p", name: "Pro", cents: 299, currency: "usd", interval: "month", every: 1).words.hasSuffix("a month"), true)
    }

    func testKeepsTheLastNumbers() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("money-\(UUID().uuidString)/money.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        XCTAssertNil(MoneyCache.read(file))
        var app = AppMoney(id: "a"); app.downloads = 3; app.income = ["CAD": 2.5]
        let kept = MoneyCache(sales: Sales(apps: [app], days: [.init(date: "2026-01-01", downloads: 1)]),
                              stripe: StripeMoney(monthly: ["CAD": 5], subscribers: 2), rates: ["USD": 0.7])
        kept.write(file)
        XCTAssertEqual(MoneyCache.read(file), kept)
        XCTAssertNil(kept.at)   // a copy from before the time was kept still opens
        let timed = MoneyCache(sales: kept.sales, stripe: nil, rates: [:], at: Date(timeIntervalSince1970: 1_800_000_000))
        timed.write(file)
        XCTAssertEqual(MoneyCache.read(file)?.at, timed.at)
    }

    #if os(macOS)
    func testRemembersAReportAppleWillNeverMake() {
        let now = ISO8601DateFormatter().date(from: "2026-12-23T20:00:00Z")!
        XCTAssertTrue(SalesReports.settled("2026-12-10", now: now))
        XCTAssertFalse(SalesReports.settled("2026-12-20", now: now))   // Apple may still be putting it together
        XCTAssertTrue(SalesReports.settled("2026-11", now: now))
        XCTAssertFalse(SalesReports.settled("2026-12", now: now))
        XCTAssertTrue(SalesReports.settled("2025", now: now))
        // Apple's own words at 2 am for yesterday's report (2026-12-28): a day with no numbers yet. Anything else is still an error.
        XCTAssertTrue(SalesReports.notYet("asc analytics failed: Error: analytics sales: failed to download report: The request expected results but none were found: Report is not available yet. Daily reports for the Americas are available by 5 am Pacific Time"))
        XCTAssertFalse(SalesReports.notYet("asc analytics failed: Error: analytics sales: forbidden: this key may not read sales"))
        XCTAssertFalse(SalesReports.settled("2026", now: now))
    }
    #endif

    /// Only Stripe's own addresses count as Stripe, and its sign-in pages are not the dashboard.
    func testAppleTurningSignInsAwayIsSaidPlainly() {
        let raw = "asc web failed: Error: automatic web sign-in is paused after an Apple sign-in failure: Apple's sign-in service answered HTTP 503 for a@b.c at 2026-12-28T06:44:44Z, so asc will not sign in automatically again until 2026-12-28T06:59:44Z (in 9m10s)"
        let s = SalesReports.plain(raw)
        XCTAssertFalse(s.contains("a@b.c")); XCTAssertFalse(s.contains("asc")); XCTAssertTrue(s.contains("Press Refresh after "), s)
        XCTAssertEqual(SalesReports.plain("No vendor number"), "No vendor number")
    }

    func testStripeDoor() {
        for h in ["stripe.com", "dashboard.stripe.com", ".stripe.com", "Dashboard.Stripe.com"] { XCTAssertTrue(StripeSession.stripe(h), h) }
        for h in ["stripe.com.evil.io", "notstripe.com", "dashboard-stripe.com", ""] { XCTAssertFalse(StripeSession.stripe(h), h) }
        for u in ["https://dashboard.stripe.com/dashboard", "https://dashboard.stripe.com/test/payments", "https://dashboard.stripe.com/acct_1/balance"] {
            XCTAssertTrue(StripeSession.inside(URL(string: u)!), u)
        }
        for u in ["https://dashboard.stripe.com/", "https://dashboard.stripe.com", "https://dashboard.stripe.com/login", "https://dashboard.stripe.com/login?redirect=%2Fpayments", "https://dashboard.stripe.com/register", "https://dashboard.stripe.com/reset",
                  "https://stripe.com/", "http://dashboard.stripe.com/", "https://dashboard.stripe.com.evil.io/", "about:blank"] {
            XCTAssertFalse(StripeSession.inside(URL(string: u)!), u)
        }
    }

    /// What is kept in the Keychain comes back as Stripe's cookies only, and never one that has run out.
    func testStripeCookiesComeBack() {
        func c(_ n: String, _ d: String, _ life: Double?) -> HTTPCookie {
            var p: [HTTPCookiePropertyKey: Any] = [.name: n, .value: "v", .domain: d, .path: "/", .secure: "TRUE"]
            if let life { p[.expires] = Date().addingTimeInterval(life) }
            return HTTPCookie(properties: p)!
        }
        let back = StripeSession.cookies(StripeSession.text([c("a", ".stripe.com", 3600), c("b", "dashboard.stripe.com", nil), c("old", ".stripe.com", -60), c("x", ".apple.com", 3600), c("y", "stripe.com.evil.io", 3600)]))
        XCTAssertEqual(back.map(\.name).sorted(), ["a", "b"])
        XCTAssertTrue(back.allSatisfy(\.isSecure))
        XCTAssertEqual(StripeSession.cookies("junk").count, 0)
        XCTAssertEqual(AppleSession.cookies(StripeSession.text([c("a", ".stripe.com", 3600)])).count, 0)   // Apple's side takes none of them
    }
}
