import XCTest
@testable import TripwireCore

final class IncomeTests: XCTestCase {
    private func pitch(_ id: String, _ name: String, _ lately: Int, _ s: Selling, plans: [Plan] = []) -> Pitch {
        var p = Pitch(id: id, name: name); p.app = StoreApp(id: id, name: name, bundle: "b", versions: []); p.live = true; p.lately = lately; p.selling = s; p.plans = plans; return p
    }
    private func sales(_ days: [Int], _ apps: [(String, String, Int, Int, Double, Double)] = []) -> Sales {
        Sales(apps: apps.map { var a = AppMoney(id: $0.0); a.appID = $0.0; a.name = $0.1; a.downloads = $0.2; a.lately = $0.3; a.income = ["CAD": $0.4]; a.latelyIncome = ["CAD": $0.5]; return a },
              days: days.enumerated().map { Sales.Day(date: String(format: "2026-12-%02d", $0.offset + 1), downloads: $0.element) })
    }

    func testWeeksAndSpike() {
        let s = sales([5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 300, 5, 5])
        XCTAssertEqual(Income.weeks(s.days)?.before, 35); XCTAssertEqual(Income.weeks(s.days)?.now, 330)
        XCTAssertEqual(Income.spike(s.days)?.date, "2026-12-12")
        XCTAssertNil(Income.spike(sales(Array(repeating: 60, count: 14)).days))
        XCTAssertNil(Income.weeks(sales([1, 2]).days))
    }
    func testAnUnsentSubscriptionComesFirstAndFreeAppsAreLeftAlone() {
        let all = [pitch("1", "Airwell", 381, .notSent), pitch("2", "Plain", 48, .free), pitch("3", "Toroid", 35, .nothing), pitch("4", "Tiny", 3, .notSent)]
        let i = Income.ideas(sales([]), all, rates: [:])
        XCTAssertEqual(i.map(\.title), ["Get Airwell's subscription on sale", "Give Toroid something to buy"])
        XCTAssertTrue(i[0].why.contains("$15"), i[0].why)   // 381 people, 2 in 100, US$1.99
    }
    func testAnAppThatSells() {
        let month = [Plan(name: "Pro", product: "p", state: "APPROVED", period: "ONE_MONTH")]
        XCTAssertEqual(Income.ideas(sales([], [("1", "Kernel", 90, 80, 0, 0)]), [pitch("1", "Kernel", 80, .onSale, plans: month)], rates: [:]).map(\.kind), [.sooner, .yearly])
        XCTAssertEqual(Income.ideas(sales([], [("1", "Kernel", 90, 80, 4, 4)]), [pitch("1", "Kernel", 80, .onSale, plans: month)], rates: [:]).map(\.kind), [.yearly])
    }
    func testOneKindDoesNotBuryTheRest() {
        let s = sales([5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 300, 5, 5])
        XCTAssertEqual(Income.ideas(s, [pitch("1", "A", 90, .notSent), pitch("2", "B", 80, .notSent)], rates: [:]).map(\.kind), [.sell, .spike, .sell])
    }
    func testHowAnAppMakesMoney() {
        XCTAssertEqual(Income.Way.of(pitch("1", "A", 0, .onSale)), .subscription)
        XCTAssertEqual(Income.Way.of(pitch("1", "A", 0, .notSent)), .onTheWay)
        XCTAssertEqual(Income.Way.of(pitch("1", "A", 0, .nothing)), .nothing)
        XCTAssertEqual(Income.Way.of(pitch("1", "A", 0, .unread)), .unread)
        var old = pitch("1", "A", 0, .nothing); old.made = ["CAD": 3]
        XCTAssertEqual(Income.Way.of(old), .once, "paid for before the last 30 days")
    }
    func testWhatIsNotReadIsNotSaid() {
        let s = sales([], [("1", "A", 60, 60, 0, 0), ("2", "B", 40, 40, 0, 0)])
        XCTAssertFalse(Income.says(s, [pitch("1", "A", 100, .unread)]).contains { $0.contains("something to buy") })
        XCTAssertEqual(Income.says(s, [pitch("1", "A", 60, .notSent), pitch("2", "B", 40, .onSale)]), ["Of 100 downloads in 30 days, 40 were of an app with something to buy.", "A brought 60% of them."])
    }
}
