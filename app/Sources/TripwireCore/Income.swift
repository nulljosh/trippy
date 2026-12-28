import Foundation

/// What the numbers say about the money, and what would bring in more. Only from what was read: nothing here is a guess unless it says "if".
public enum Income {
    public struct Idea: Identifiable, Equatable, Sendable {
        public enum Kind: String, Sendable { case sell, sooner, yearly, first, spike }
        public let kind: Kind, app: String?, title: String, why: String, weight: Double
        public var id: String { kind.rawValue + (app ?? "") }
    }

    /// How an app makes money, in the order the page lists them.
    public enum Way: CaseIterable, Sendable {
        case subscription, onTheWay, once, nothing, free, unread
        public var words: String {
            switch self {
            case .subscription: "Subscription"; case .onTheWay: "Subscription not on sale yet"; case .once: "Paid once"
            case .nothing: "Nothing yet"; case .free: "Free on purpose"; case .unread: "Not read yet"
            }
        }
        /// An app that was paid for once, and not in the last 30 days, still makes money that way.
        public static func of(_ p: Pitch) -> Way {
            switch p.selling {
            case .onSale: .subscription
            case .turnedDown, .withApple, .notSent, .unfinished: .onTheWay
            case .once: .once
            case .nothing: p.made.values.contains { $0 > 0 } ? .once : .nothing
            case .free: .free
            case .unread: .unread
            }
        }
    }

    /// The usual price, and how many in a hundred pay for a free app with a subscription. Both are said out loud wherever they are used.
    static let price = 1.99, share = 0.02

    static func worth(_ people: Int) -> String { (Double(people) * share * price).formatted(.currency(code: "USD").precision(.fractionLength(0))) }
    static func people(_ n: Int) -> String { n == 1 ? "1 person" : "\(n.formatted()) people" }

    /// The last seven days beside the seven before.
    public static func weeks(_ days: [Sales.Day]) -> (now: Int, before: Int)? {
        guard days.count >= 14 else { return nil }
        let d = days.map(\.downloads)
        return (d.suffix(7).reduce(0, +), d.dropLast(7).suffix(7).reduce(0, +))
    }
    /// A day far above the usual one: at least five times the middle day, and 50 people.
    static func spike(_ days: [Sales.Day]) -> Sales.Day? {
        guard days.count >= 14, let top = days.max(by: { $0.downloads < $1.downloads }) else { return nil }
        let middle = days.map(\.downloads).sorted()[days.count / 2]
        return top.downloads >= 50 && top.downloads >= middle * 5 ? top : nil
    }

    /// The month in a few lines: who came, who could pay, and which way it is going.
    public static func says(_ s: Sales, _ all: [Pitch]) -> [String] {
        var out: [String] = []
        if let w = weeks(s.days), w.now + w.before >= 20 {
            let times = w.before > 0 ? Double(w.now) / Double(w.before) : 0
            out.append("\(w.now.formatted()) downloads in the last 7 days, \(w.before.formatted()) in the 7 before" + (times >= 1.5 ? ", \(times.formatted(.number.precision(.fractionLength(times < 10 ? 1 : 0)))) times as many." : times > 0 && times <= 0.67 ? ", so it is slowing down." : "."))
        }
        let apps = all.filter { $0.app != nil }, lately = s.lately
        if lately >= 20, !apps.isEmpty, !apps.contains(where: { $0.selling == .unread }) {
            let could = apps.filter { $0.selling == .onSale || $0.selling == .once }.reduce(0) { $0 + $1.lately }
            out.append("Of \(lately.formatted()) downloads in 30 days, \(could.formatted()) were of an app with something to buy.")
        }
        if let top = s.apps.max(by: { $0.lately < $1.lately }), s.lately >= 20, top.lately * 4 >= s.lately { out.append("\(top.name) brought \(Int((Double(top.lately) / Double(s.lately) * 100).rounded()))% of them.") }
        return out
    }

    public static func ideas(_ s: Sales, _ all: [Pitch], rates: [String: Double]) -> [Idea] {
        var out: [Idea] = []
        for p in all where p.app != nil && p.live {
            let n = Double(p.lately), got = "\(people(p.lately)) got it in 30 days"
            let could = "If 2 in 100 paid US$1.99 a month, that is about \(worth(p.lately)) more a month, every month."
            switch p.selling {
            case .turnedDown, .notSent, .unfinished:
                if p.lately >= 10 { out.append(.init(kind: .sell, app: p.id, title: "Get \(p.name)'s subscription on sale", why: "\(got) and could not pay. \(could)", weight: 1000 + n)) }
            case .nothing:
                if p.lately >= 30 { out.append(.init(kind: .sell, app: p.id, title: "Give \(p.name) something to buy", why: "\(got). \(could) If it should stay free, mark it so on Launch.", weight: n)) }
            case .onSale:
                let paid = s.apps.first { $0.appID == p.app?.id }?.latelyIncome.values.contains { $0 > 0 } ?? false
                if p.lately >= 50, !paid { out.append(.init(kind: .sooner, app: p.id, title: "Show \(p.name)'s offer sooner", why: "\(got) and nobody paid. The best moment is right after the app has helped once, not on the first screen and not deep in Settings.", weight: 900 + n)) }
                let sold = p.plans.filter { $0.state == "APPROVED" }
                if !sold.isEmpty, !sold.contains(where: { $0.period == "ONE_YEAR" }) { out.append(.init(kind: .yearly, app: p.id, title: "Add a yearly plan to \(p.name)", why: "It only sells by the month. A year paid at once is money now, and fewer chances to cancel.", weight: 400 + n)) }
            default: break
            }
        }
        // Where a download is worth most is where the next visitor should go.
        // Spelled out step by step: as one chain the iPhone build could not type-check it in time.
        var earns: [(AppMoney, Double)] = []
        for a in s.apps where a.downloads >= 30 {
            guard let sum: Double = Cash.total(a.income, rates: rates) else { continue }
            let each: Double = sum / Double(a.downloads) * 100
            if each > 0 { earns.append((a, each)) }
        }
        earns.sort { $0.1 > $1.1 }
        if earns.count >= 2 {
            let a: AppMoney = earns[0].0, each: Double = earns[0].1
            let upTo: String = s.rounded == true ? "up to " : ""
            let price: String = each.formatted(.currency(code: Cash.home))
            let why: String = "It makes \(upTo)\(price) for every 100 downloads, the most of your apps. Next is \(earns[1].0.name)."
            out.append(.init(kind: .first, app: all.first { $0.app?.id == a.appID }?.id, title: "Send people to \(a.name) first", why: why, weight: 700))
        }
        if let d = spike(s.days) { out.append(.init(kind: .spike, app: nil, title: "Find out what happened on \(day(d.date))", why: "\(d.downloads.formatted()) downloads that day, far above the usual. App Store Connect shows where they came from under Analytics, Sources. Whatever it was, do it again.", weight: 800)) }
        // The best idea of each kind, then the second of each, so eighteen of one kind do not bury the rest.
        var turn: [Idea.Kind: Int] = [:]
        return out.sorted { ($0.weight, $1.title) > ($1.weight, $0.title) }.map { i -> (Int, Idea) in turn[i.kind, default: 0] += 1; return (turn[i.kind]!, i) }
            .sorted { ($0.0, $1.1.weight, $0.1.title) < ($1.0, $0.1.weight, $1.1.title) }.map(\.1)
    }

    static func day(_ iso: String) -> String {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, let d = Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return iso }
        return d.formatted(.dateTime.month(.wide).day())
    }
}
