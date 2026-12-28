import Foundation

/// What one app has sold, added up from Apple's sales reports. Amounts are what Apple owes you, by currency.
public struct AppMoney: Identifiable, Equatable, Codable, Sendable {
    public var id: String             // the SKU, which in-app purchases point back to
    public var name = "", appID = ""  // Apple's number, for changing the price
    public var downloads = 0, lately = 0
    public var income: [String: Double] = [:], latelyIncome: [String: Double] = [:]
    public init(id: String) { self.id = id }
}

public struct Sales: Equatable, Codable, Sendable {
    public init(apps: [AppMoney] = [], days: [Day] = []) { self.apps = apps; self.days = days }
    public struct Day: Identifiable, Equatable, Codable, Sendable {
        public let date: String; public let downloads: Int; public var id: String { date }
        public init(date: String, downloads: Int) { self.date = date; self.downloads = downloads }
    }
    public var apps: [AppMoney] = [], days: [Day] = []
    /// Read from Apple's website, which rounds each day to a whole dollar: an 84 cent sale says $1. Optional, as older saved numbers lack it.
    public var rounded: Bool?
    public var downloads: Int { apps.reduce(0) { $0 + $1.downloads } }
    public var lately: Int { apps.reduce(0) { $0 + $1.lately } }
    public var income: [String: Double] { apps.reduce(into: [:]) { $0.merge($1.income, uniquingKeysWith: +) } }
    public var latelyIncome: [String: Double] { apps.reduce(into: [:]) { $0.merge($1.latelyIncome, uniquingKeysWith: +) } }

    public struct Row: Equatable, Sendable {
        let sku, parent, title, type, appID, currency: String
        let units: Int, each: Double
        var bought: Bool { type.hasPrefix("IA") || type.hasPrefix("FI") }              // inside an app
        var first: Bool { ["1", "1F", "1T", "F1", "1E", "1EP", "1EU"].contains(type) } // not an update and not a second download
    }

    /// Apple's report: a line of names, then one line for each thing sold, parted by tabs.
    public static func rows(_ tsv: String) -> [Row] {
        let lines = tsv.split(whereSeparator: \.isNewline).map { $0.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) } }
        guard let head = lines.first else { return [] }
        let at = ["SKU", "Parent Identifier", "Title", "Product Type Identifier", "Apple Identifier", "Currency of Proceeds", "Units", "Developer Proceeds"].compactMap { head.firstIndex(of: $0) }
        guard at.count == 8 else { return [] }
        return lines.dropFirst().compactMap { l in
            guard l.count > at.max()! else { return nil }
            return Row(sku: l[at[0]], parent: l[at[1]], title: l[at[2]], type: l[at[3]], appID: l[at[4]], currency: l[at[5]], units: Int(Double(l[at[6]]) ?? 0), each: Double(l[at[7]]) ?? 0)
        }
    }

    /// `all` is every report that adds up to everything, `days` the last thirty one by one.
    public static func add(all: [Row], days: [(String, [Row])]) -> Sales {
        var apps: [String: AppMoney] = [:]
        func put(_ r: Row, lately: Bool) {
            let key = r.bought && !r.parent.isEmpty ? r.parent : r.sku
            var a = apps[key] ?? AppMoney(id: key)
            if !r.bought { a.name = r.title; a.appID = r.appID }
            let got = Double(r.units) * r.each
            if lately {
                if r.first { a.lately += r.units }
                if got != 0 { a.latelyIncome[r.currency, default: 0] += got }
            } else {
                if r.first { a.downloads += r.units }
                if got != 0 { a.income[r.currency, default: 0] += got }
            }
            apps[key] = a
        }
        all.forEach { put($0, lately: false) }
        days.forEach { $0.1.forEach { put($0, lately: true) } }
        for (k, a) in apps where a.name.isEmpty { apps[k]?.name = k }
        return Sales(apps: apps.values.sorted { ($0.lately, $0.downloads, $1.name) > ($1.lately, $1.downloads, $0.name) },
                     days: days.map { d in Day(date: d.0, downloads: d.1.filter(\.first).reduce(0) { $0 + $1.units }) })
    }

    /// Apple's website answers for one app at a time, day by day.
    static func web(_ all: [(id: String, name: String, said: Data)]) throws -> Sales {
        struct Doc: Decodable {
            struct Day: Decodable { let date: String; let value: Double? }
            struct Measure: Decodable { let measure: String; let total: Double?; let data: [Day]? }
            struct Result: Decodable { let results: [Measure] }
            let result: Result
        }
        var days: [String: Int] = [:]
        let apps = try all.map { a -> AppMoney in
            let m = try JSONDecoder().decode(Doc.self, from: a.said).result.results
            func of(_ n: String) -> (all: Double, last: [Doc.Day]) { let x = m.first { $0.measure == n }; return (x?.total ?? 0, (x?.data ?? []).suffix(30)) }
            let units = of("units"), money = of("proceeds"), lately = money.last.reduce(0) { $0 + ($1.value ?? 0) }
            for d in units.last { days[String(d.date.prefix(10)), default: 0] += Int(d.value ?? 0) }
            var one = AppMoney(id: a.id); one.name = a.name; one.appID = a.id
            one.downloads = Int(units.all); one.lately = Int(units.last.reduce(0) { $0 + ($1.value ?? 0) })
            if money.all != 0 { one.income = ["USD": money.all] }; if lately != 0 { one.latelyIncome = ["USD": lately] }
            return one
        }
        var s = Sales(apps: apps.filter { $0.downloads > 0 || !$0.income.isEmpty }.sorted { ($0.lately, $0.downloads, $1.name) > ($1.lately, $1.downloads, $0.name) },
                     days: days.sorted { $0.key < $1.key }.suffix(30).map { Day(date: $0.key, downloads: $0.value) })
        s.rounded = true
        return s
    }

    /// Which reports make up everything without counting a day twice, and which days are the last thirty. Apple's days are Californian.
    public static func plan(_ now: Date = Date()) -> (years: [String], months: [String], thisMonth: [String], last30: [String]) {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func day(_ d: Date) -> String { let c = cal.dateComponents([.year, .month, .day], from: d); return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!) }
        let last = cal.date(byAdding: .day, value: -1, to: now)!
        let c = cal.dateComponents([.year, .month, .day], from: last)
        return (years: [c.year! - 2, c.year! - 1].map(String.init),
                months: (1..<c.month!).map { String(format: "%04d-%02d", c.year!, $0) },
                thisMonth: (1...c.day!).map { String(format: "%04d-%02d-%02d", c.year!, c.month!, $0) },
                last30: (0..<30).reversed().map { day(cal.date(byAdding: .day, value: -$0, to: last)!) })
    }

    /// One month day by day, for a month Apple has not put together yet.
    public static func days(in month: String) -> [String] {
        let p = month.split(separator: "-").compactMap { Int($0) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        guard p.count == 2, let first = cal.date(from: DateComponents(year: p[0], month: p[1])), let r = cal.range(of: .day, in: .month, for: first) else { return [] }
        return r.map { String(format: "%@-%02d", month, $0) }
    }
}

/// The last numbers read, kept on disk so the page has them at once while it reads new ones.
public struct MoneyCache: Equatable, Codable, Sendable {
    public var sales: Sales?, stripe: StripeMoney?, rates: [String: Double]
    public var at: Date?   // when they were read; a copy from before 2.7.3 has none
    public var cat: CatMoney?   // RevenueCat, since 2.11
    public init(sales: Sales?, stripe: StripeMoney?, rates: [String: Double], at: Date? = nil, cat: CatMoney? = nil) { self.sales = sales; self.stripe = stripe; self.rates = rates; self.at = at; self.cat = cat }
    public static var file: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tripwire/money.json") }
    public static func read(_ from: URL = file) -> MoneyCache? { (try? Data(contentsOf: from)).flatMap { try? JSONDecoder().decode(MoneyCache.self, from: $0) } }
    public func write(_ to: URL = file) {
        try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: to, options: .atomic)
    }
}

/// Money in words. With rates it is one number in the currency of where this Mac is, without them each currency by itself.
public enum Cash {
    /// The currency of the region in System Settings.
    public static var home: String { Locale.current.currency?.identifier ?? "USD" }
    /// The rates say what one Canadian dollar buys, so money goes through that on its way. All in the home currency needs no rates.
    public static func total(_ m: [String: Double], rates: [String: Double], in home: String = home) -> Double? {
        var sum = 0.0
        for (c, v) in m where v != 0 {
            if c == home { sum += v; continue }
            guard let from = c == "CAD" ? 1 : rates[c], let to = home == "CAD" ? 1 : rates[home], from > 0, to > 0 else { return nil }
            sum += v / from * to
        }
        return sum
    }
    public static func words(_ m: [String: Double], rates: [String: Double] = [:], in home: String = home) -> String {
        if let t = total(m, rates: rates, in: home) { return t.formatted(.currency(code: home)) }
        return m.filter { abs($0.value) >= 0.005 }.sorted { $0.value > $1.value }.map { $0.value.formatted(.currency(code: $0.key)) }.joined(separator: " + ")
    }
    /// How much of each currency one Canadian dollar buys. The address carries nothing about you.
    public static func rates() async -> [String: Double] {
        struct Doc: Decodable { let rates: [String: Double] }
        guard let (d, _) = try? await URLSession.shared.data(from: URL(string: "https://open.er-api.com/v6/latest/CAD")!) else { return [:] }
        return (try? JSONDecoder().decode(Doc.self, from: d))?.rates ?? [:]
    }
}

#if os(macOS)
/// Apple's reports through the asc tool. A report never changes once it is there, so each one is fetched once and kept.
public enum SalesReports {
    static var folder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tripwire/sales") }

    /// The number Apple's reports are filed under: typed in, or the one the asc tool is already set up with.
    public static func vendor(_ typed: String = UserDefaults.standard.string(forKey: "vendor") ?? "",
                              env: String = (try? String(contentsOfFile: NSHomeDirectory() + "/.config/asc.env", encoding: .utf8)) ?? "",
                              config: Data = (try? Data(contentsOf: URL(fileURLWithPath: NSHomeDirectory() + "/.asc/config.json"))) ?? Data()) -> String? {
        struct Config: Decodable { let vendor_number: String? }
        let found = env.split(whereSeparator: \.isNewline).first { $0.contains("ASC_VENDOR_NUMBER=") }?.split(separator: "=").last.map(String.init)
            ?? (try? JSONDecoder().decode(Config.self, from: config))?.vendor_number
        let v = (typed.isEmpty ? found ?? "" : typed).filter(\.isNumber)
        return v.isEmpty ? nil : v
    }

    /// Apple has no report for a time with no sales, and never will once it is well past. A day, month or year
    /// that ended this long ago is remembered as empty instead of being asked for every time.
    static func settled(_ date: String, now: Date = Date()) -> Bool {
        let p = date.split(separator: "-").compactMap { Int($0) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        guard let y = p.first else { return false }
        let start = DateComponents(year: y, month: p.count > 1 ? p[1] : 1, day: p.count > 2 ? p[2] : 1)
        let (unit, wait): (Calendar.Component, Int) = p.count > 2 ? (.day, 5) : p.count > 1 ? (.month, 20) : (.year, 40)
        guard let first = cal.date(from: start), let end = cal.date(byAdding: unit, value: 1, to: first),
              let done = cal.date(byAdding: .day, value: wait, to: end) else { return false }
        return now >= done
    }

    /// Apple makes yesterday's report around 5 am. Asked before that, the asc tool fails, even with --allow-missing.
    /// That is a day with no numbers yet, not a reason to show none of the others.
    static func notYet(_ said: String) -> Bool { said.contains("Report is not available yet") }

    /// Nil when Apple has no report for that day, month or year.
    static func report(_ vendor: String, _ how: String, _ date: String) async throws -> String? {
        let file = folder.appendingPathComponent("\(how)-\(date).tsv")
        if let s = try? String(contentsOf: file, encoding: .utf8) { return s }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let packed = file.appendingPathExtension("gz")
        defer { try? FileManager.default.removeItem(at: packed) }
        do {
            _ = try await Shell.must("asc", ["analytics", "sales", "--vendor", vendor, "--type", "SALES", "--subtype", "SUMMARY",
                                             "--frequency", how, "--date", date, "--output", packed.path, "--decompress", "--allow-missing"])
        } catch { guard notYet(error.localizedDescription) else { throw error }; return nil }
        if let s = try? String(contentsOf: file, encoding: .utf8) { return s }
        if settled(date) { try? "".write(to: file, atomically: true, encoding: .utf8); return "" }
        return nil
    }

    /// Several at a time, in the order asked for.
    static func many(_ vendor: String, _ how: String, _ dates: [String]) async throws -> [(String, String?)] {
        var out = [String: String?]()
        try await withThrowingTaskGroup(of: (String, String?).self) { g in
            var next = dates.makeIterator()
            func more() { if let d = next.next() { g.addTask { (d, try await report(vendor, how, d)) } } }
            for _ in 0..<5 { more() }
            while let r = try await g.next() { out[r.0] = r.1; more() }
        }
        return dates.map { ($0, out[$0] ?? nil) }
    }

    public static func read(vendor: String, now: Date = Date()) async throws -> Sales {
        let p = Sales.plan(now)
        var all: [Sales.Row] = []
        for (_, t) in try await many(vendor, "YEARLY", p.years) { all += Sales.rows(t ?? "") }
        var short: [String] = []
        for (m, t) in try await many(vendor, "MONTHLY", p.months) {
            if let t { all += Sales.rows(t) } else if m == p.months.last { short = Sales.days(in: m) }   // just ended
        }
        let daily = Dictionary(uniqueKeysWithValues: try await many(vendor, "DAILY", Array(Set(p.thisMonth + p.last30 + short)).sorted()))
        for d in p.thisMonth + short { all += Sales.rows(daily[d].flatMap { $0 } ?? "") }
        return Sales.add(all: all, days: p.last30.map { ($0, Sales.rows(daily[$0].flatMap { $0 } ?? "")) })
    }

    /// The same from Apple's own website, through the asc tool's sign-in, for a key that may not read sales.
    /// Apple rounds each day to whole US dollars there.
    static func web(now: Date = Date()) async throws -> Sales {
        guard let asc = AscLine() else { throw Trouble("Install the asc tool to read what your apps have sold.") }
        let end = Sales.plan(now).last30.last!
        var out: [(StoreApp, Data)] = []
        @Sendable func one(_ a: StoreApp) async throws -> (StoreApp, Data) {
            (a, Data(try await Shell.must("asc", ["web", "analytics", "metrics", "--app", a.id, "--start", "2025-01-01", "--end", end, "--measures", "units,proceeds", "--output", "json"], timeout: 60).utf8))
        }
        var next = try await asc.apps().makeIterator()
        // The first by itself: it may have to sign in, and the rest then share that. Five at once were five sign-ins, which Apple turns away.
        if let first = next.next() { out.append(try await one(first)) }
        try await withThrowingTaskGroup(of: (StoreApp, Data).self) { g in
            func more() { if let a = next.next() { g.addTask { try await one(a) } } }
            for _ in 0..<5 { more() }
            while let r = try await g.next() { out.append(r); more() }
        }
        return try Sales.web(out.map { ($0.0.id, $0.0.name, $0.1) })
    }

    /// What to say when the numbers could not be read. The asc tool's own words for a sign-in Apple turned away are a paragraph with your address in it.
    static func plain(_ said: String) -> String {
        guard said.contains("sign-in is paused") || said.contains("not sign in automatically") || said.contains("HTTP 503") else { return said }
        let until = said.range(of: #"(?<=until )\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z"#, options: .regularExpression).flatMap { ISO8601DateFormatter().date(from: String(said[$0])) }
        return "Apple is turning sign-ins away for now, so its numbers here are the last ones it gave. Press Refresh " + (until.map { "after \($0.formatted(date: .omitted, time: .shortened))." } ?? "in 15 minutes.")
    }

    /// Changes what an app costs, starting today. Apple works out the other countries from the US price.
    public static func setPrice(app: String, usd: String, now: Date = Date()) async throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let c = cal.dateComponents([.year, .month, .day], from: now)
        _ = try await Shell.must("asc", ["pricing", "schedule", "create", "--app", app] + (usd == "0" ? ["--free"] : ["--price", usd])
                                 + ["--base-territory", "USA", "--start-date", String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)], timeout: 150)
    }
}
#endif

/// One Stripe price: what something costs on the web, once or every month or year.
public struct StripePrice: Identifiable, Equatable, Codable, Sendable {
    public let id, product, name: String
    public let cents: Int
    public let currency: String
    public let interval: String?
    public let every: Int
    public init(id: String, product: String, name: String, cents: Int, currency: String, interval: String?, every: Int) {
        self.id = id; self.product = product; self.name = name; self.cents = cents; self.currency = currency; self.interval = interval; self.every = every
    }
    public var words: String {
        let v = (Double(cents) / Stripe.parts(currency)).formatted(.currency(code: currency.uppercased()))
        guard let interval else { return v + " once" }
        return every == 1 ? "\(v) a \(interval)" : "\(v) every \(every) \(interval)s"
    }
}

public struct StripeMoney: Equatable, Codable, Sendable {
    public var income: [String: Double] = [:], lately: [String: Double] = [:], monthly: [String: Double] = [:]
    public var subscribers = 0
    public var prices: [StripePrice] = []
    public var trials: Int?   // people in a free trial, who pay nothing yet; a copy from before 2.11 has none
    public init(income: [String: Double] = [:], lately: [String: Double] = [:], monthly: [String: Double] = [:], subscribers: Int = 0, prices: [StripePrice] = [], trials: Int? = nil) {
        self.income = income; self.lately = lately; self.monthly = monthly; self.subscribers = subscribers; self.prices = prices; self.trials = trials
    }
}

protocol StripeItem { var id: String { get } }

/// Stripe's own API with the key you give it. A restricted key is enough.
public struct Stripe: Sendable {
    let key: String?
    /// With no key it asks through Stripe's own tool, which is signed in on this Mac and keeps its key to itself.
    public init(_ key: String? = nil) { self.key = key }

    static func parts(_ currency: String) -> Double {
        ["bif", "clp", "djf", "gnf", "jpy", "kmf", "krw", "mga", "pyg", "rwf", "ugx", "vnd", "vuv", "xaf", "xof", "xpf"].contains(currency.lowercased()) ? 1 : 100
    }
    static func form(_ f: [String: String]) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return f.sorted { $0.key < $1.key }.map { "\($0.key.addingPercentEncoding(withAllowedCharacters: safe)!)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe)!)" }.joined(separator: "&")
    }

    struct Refusal: Decodable { struct E: Decodable { let message: String? }; let error: E }

    #if os(macOS)
    /// The tool is here and someone signed in to it. It says so without touching its key.
    static func onThisMac() async -> Bool {
        guard Shell.find("stripe") != nil, let r = try? await Shell.run("stripe", ["config", "--list"], timeout: 20) else { return false }
        return signedIn(r.out)
    }
    static func signedIn(_ list: String) -> Bool { list.range(of: #"account_id\s*=\s*["']acct_"#, options: .regularExpression) != nil }

    static func words(_ path: String, post: [String: String]?, once: String?) -> [String] {
        [post == nil ? "get" : "post", "/v1/" + path, "--live"] + (post.map { $0.sorted { $0.key < $1.key }.flatMap { ["-d", "\($0.key)=\($0.value)"] } + ["--confirm"] } ?? []) + (once.map { ["-i", $0] } ?? [])
    }
    static func ask<T: Decodable>(_ path: String, post: [String: String]?, once: String?) async throws -> T {
        let r = try await Shell.run("stripe", words(path, post: post, once: once), timeout: 60)
        let d = Data(r.out.drop { $0 != "{" }.utf8)
        if let no = try? JSONDecoder().decode(Refusal.self, from: d) { throw Trouble("Stripe: " + (no.error.message ?? "no answer")) }
        guard !d.isEmpty else { throw Trouble("Stripe's tool gave no answer. If this keeps up, disconnect Stripe below and connect it again.") }
        return try JSONDecoder().decode(T.self, from: d)
    }

    /// Stripe's page in the browser, the words to compare there, and where to wait for the answer.
    struct Pairing: Decodable { let browser_url: URL; let verification_code: String?; let next_step: String
        var wait: String? { next_step.split { " '\"".contains($0) }.map(String.init).first { $0.hasPrefix("https://") } }
    }
    static func pair() async throws -> Pairing {
        let r = try await Shell.run("stripe", ["login", "--non-interactive"], timeout: 60)
        guard let p = try? JSONDecoder().decode(Pairing.self, from: Data(r.out.drop { $0 != "{" }.utf8)), p.browser_url.scheme == "https", p.browser_url.host == "dashboard.stripe.com", p.wait != nil else { throw Trouble("Stripe did not start its sign-in. Try again.") }
        return p
    }
    static func finish(_ p: Pairing) async throws { try await Shell.must("stripe", ["login", "--complete", p.wait ?? ""], timeout: 600) }
    #endif

    func send<T: Decodable>(_ path: String, post: [String: String]? = nil, once: String? = nil) async throws -> T {
        guard let key else {
            #if os(macOS)
            return try await Self.ask(path, post: post, once: once)
            #else
            throw Trouble("Stripe is not connected.")
            #endif
        }
        var r = URLRequest(url: URL(string: "https://api.stripe.com/v1/" + path)!)
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let post { r.httpMethod = "POST"; r.httpBody = Data(Self.form(post).utf8); r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type") }
        if let once { r.setValue(once, forHTTPHeaderField: "Idempotency-Key") }
        let (d, res) = try await URLSession.shared.data(for: r)
        guard (res as? HTTPURLResponse)?.statusCode == 200 else {
            throw Trouble("Stripe: " + ((try? JSONDecoder().decode(Refusal.self, from: d))?.error.message ?? "no answer"))
        }
        return try JSONDecoder().decode(T.self, from: d)
    }

    struct Page<Item: Decodable & Sendable>: Decodable { let data: [Item]; let has_more: Bool }
    /// Every page of a list, up to twenty.
    func all<T: Decodable & Sendable & StripeItem>(_ path: String) async throws -> [T] {
        var out: [T] = []
        for _ in 0..<20 {
            let p: Page<T> = try await send(path + "&limit=100" + (out.last.map { "&starting_after=\($0.id)" } ?? ""))
            out += p.data
            if !p.has_more { break }
        }
        return out
    }

    struct Entry: Decodable, Sendable, StripeItem { let id: String; let net: Int; let currency: String; let type: String; let created: Double }
    struct Recurring: Decodable, Sendable { let interval: String; let interval_count: Int }
    struct Sub: Decodable, Sendable, StripeItem {
        struct Item: Decodable, Sendable { struct P: Decodable, Sendable { let unit_amount: Int?; let currency: String; let recurring: Recurring? }; let price: P; let quantity: Int? }
        let id: String; let items: Page<Item>
    }
    struct Price: Decodable, Sendable, StripeItem {
        struct Product: Decodable, Sendable { let id: String; let name: String; let active: Bool }
        let id: String; let unit_amount: Int?; let currency: String; let recurring: Recurring?; let product: Product
    }

    /// Money moved to your bank is not income, so payouts and transfers are left out.
    static func income(_ e: [Entry], since: Date = .distantPast) -> [String: Double] {
        e.reduce(into: [:]) { m, x in
            guard !x.type.hasPrefix("payout"), !x.type.hasPrefix("transfer"), x.type != "topup", x.created >= since.timeIntervalSince1970 else { return }
            m[x.currency.uppercased(), default: 0] += Double(x.net) / parts(x.currency)
        }
    }
    /// How many months one payment covers.
    static func months(_ r: Recurring) -> Double {
        let n = Double(r.interval_count)
        switch r.interval {
        case "day": return n * 12.0 / 365.0
        case "week": return n * 12.0 / 52.0
        case "year": return n * 12.0
        default: return n
        }
    }
    static func monthly(_ subs: [Sub]) -> [String: Double] {
        var m: [String: Double] = [:]
        for sub in subs {
            for i in sub.items.data {
                guard let r = i.price.recurring, let cents = i.price.unit_amount, r.interval_count > 0 else { continue }
                let paid: Double = Double(cents * (i.quantity ?? 1)) / parts(i.price.currency)
                m[i.price.currency.uppercased(), default: 0] += paid / months(r)
            }
        }
        return m
    }

    /// The prices of products that are still sold, by name.
    static func shown(_ all: [Price]) -> [StripePrice] {
        var out: [StripePrice] = []
        for p in all {
            guard p.product.active, let cents = p.unit_amount else { continue }
            out.append(StripePrice(id: p.id, product: p.product.id, name: p.product.name, cents: cents, currency: p.currency, interval: p.recurring?.interval, every: p.recurring?.interval_count ?? 1))
        }
        return out.sorted { $0.name == $1.name ? $0.cents < $1.cents : $0.name < $1.name }
    }

    public func money(now: Date = Date()) async throws -> StripeMoney {
        let entries: [Entry] = try await all("balance_transactions?")
        let subs: [Sub] = try await all("subscriptions?status=active")
        let prices: [Price] = try await all("prices?active=true&expand[]=data.product")
        let trying: [Sub] = try await all("subscriptions?status=trialing")
        var m = StripeMoney()
        m.trials = trying.count
        m.income = Self.income(entries)
        m.lately = Self.income(entries, since: now.addingTimeInterval(-30 * 86_400))
        m.monthly = Self.monthly(subs)
        m.subscribers = subs.count
        m.prices = Self.shown(prices)
        return m
    }

    /// Stripe prices cannot be edited, so this makes a new one and makes it the product's own. The old one stays, so links that use it go on working.
    public func change(_ p: StripePrice, cents: Int) async throws {
        var f = ["product": p.product, "unit_amount": "\(cents)", "currency": p.currency]
        if let i = p.interval { f["recurring[interval]"] = i; f["recurring[interval_count]"] = "\(p.every)" }
        struct Made: Decodable { let id: String }
        let new: Made = try await send("prices", post: f, once: "trippy-\(p.id)-\(cents)")
        let _: Made = try await send("products/\(p.product)", post: ["default_price": new.id])
    }
}

/// What RevenueCat counts: people who pay again every month or year, wherever they bought, and people still in a free trial.
public struct CatMoney: Equatable, Codable, Sendable {
    public struct Project: Identifiable, Equatable, Codable, Sendable {
        public let id, name: String
        public var monthly = 0.0, revenue = 0.0   // every month, and the last 28 days
        public var subscribers = 0, trials = 0
        public var web = false                    // it counts Stripe as well, so Stripe's own number must not be added again
        public init(id: String, name: String, monthly: Double = 0, revenue: Double = 0, subscribers: Int = 0, trials: Int = 0, web: Bool = false) {
            self.id = id; self.name = name; self.monthly = monthly; self.revenue = revenue; self.subscribers = subscribers; self.trials = trials; self.web = web
        }
    }
    public var projects: [Project] = []
    public var currency = "USD"
    public init(projects: [Project] = [], currency: String = "USD") { self.projects = projects; self.currency = currency }
    public var monthly: [String: Double] { [currency: projects.reduce(0) { $0 + $1.monthly }] }
    public var revenue: [String: Double] { [currency: projects.reduce(0) { $0 + $1.revenue }] }
    public var subscribers: Int { projects.reduce(0) { $0 + $1.subscribers } }
    public var trials: Int { projects.reduce(0) { $0 + $1.trials } }
    public var web: Bool { projects.contains(where: \.web) }
}

/// Every month, from everywhere. RevenueCat counts Stripe too when Stripe is one of its apps, and then Stripe is not added again.
public struct Monthly: Equatable, Sendable {
    public let money: [String: Double], subscribers: Int, trials: Int
    public init(stripe: StripeMoney?, cat: CatMoney?) {
        let both = cat?.web != true
        var m = cat?.monthly.filter { $0.value != 0 } ?? [:]
        if both { m.merge(stripe?.monthly ?? [:], uniquingKeysWith: +) }
        money = m
        subscribers = (cat?.subscribers ?? 0) + (both ? stripe?.subscribers ?? 0 : 0)
        trials = (cat?.trials ?? 0) + (both ? stripe?.trials ?? 0 : 0)
    }
    public var note: String { "\(subscribers.formatted()) \(subscribers == 1 ? "subscriber" : "subscribers")" + (trials > 0 ? ", \(trials.formatted()) in a trial" : "") }
}

/// RevenueCat's own API, version 2, with a secret key that may read projects and charts.
public struct RevenueCat: Sendable {
    let key: String
    public init(_ key: String) { self.key = key }
    /// The currencies it will answer in. Anything else comes back in US dollars.
    static let currencies: Set<String> = ["USD", "EUR", "GBP", "AUD", "CAD", "JPY", "BRL", "KRW", "CNY", "MXN", "SEK", "PLN", "NZD", "CHF", "DKK", "HKD", "IDR", "INR", "KES", "MYR", "NOK", "PKR", "SGD", "TRY", "TWD", "ZAR"]

    struct Refusal: Decodable { let message: String? }
    struct List<Item: Decodable & Sendable>: Decodable, Sendable { let items: [Item]; let next_page: String? }
    struct Project: Decodable, Sendable { let id, name: String }
    struct App: Decodable, Sendable { let id: String; let type: String? }
    struct Overview: Decodable, Sendable { struct Metric: Decodable, Sendable { let id: String; let value: Double? }; let metrics: [Metric]; let currency: String? }

    func send<T: Decodable>(_ path: String) async throws -> T {
        var r = URLRequest(url: URL(string: "https://api.revenuecat.com/v2/" + path)!, timeoutInterval: 30)
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        for again in [true, false] {
            let (d, res) = try await URLSession.shared.data(for: r)
            let h = res as? HTTPURLResponse
            // Charts answer 25 times a minute. One wait, as long as it asks for, then the answer or the reason.
            if h?.statusCode == 429, again { try await Task.sleep(nanoseconds: UInt64(min(Double(h?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 5, 30) * 1e9)); continue }
            guard h?.statusCode == 200 else { throw Trouble("RevenueCat: " + ((try? JSONDecoder().decode(Refusal.self, from: d))?.message ?? "no answer")) }
            return try JSONDecoder().decode(T.self, from: d)
        }
        throw Trouble("RevenueCat: no answer")
    }
    /// Every page of a list, up to five hundred things.
    func all<T: Decodable & Sendable>(_ path: String, id: (T) -> String) async throws -> [T] {
        var out: [T] = []
        for _ in 0..<5 {
            let p: List<T> = try await send(path + "?limit=100" + (out.last.map { "&starting_after=\(id($0))" } ?? ""))
            out += p.items
            if p.next_page == nil || p.items.isEmpty { break }
        }
        return out
    }

    static func fill(_ p: inout CatMoney.Project, _ o: Overview) {
        func v(_ id: String) -> Double { o.metrics.first { $0.id == id }?.value ?? 0 }
        p.monthly = v("mrr"); p.revenue = v("revenue"); p.subscribers = Int(v("active_subscriptions")); p.trials = Int(v("active_trials"))
    }

    public func money(in home: String = Cash.home) async throws -> CatMoney {
        let currency = Self.currencies.contains(home) ? home : "USD"
        var out = CatMoney(currency: currency)
        let projects: [Project] = try await all("projects") { $0.id }
        for p in projects {
            var one = CatMoney.Project(id: p.id, name: p.name)
            let o: Overview = try await send("projects/\(p.id)/metrics/overview?currency=\(currency)")
            Self.fill(&one, o)
            // Not being allowed to list the apps only means Stripe may be counted twice, so it is not a reason to show nothing.
            if let apps: [App] = try? await all("projects/\(p.id)/apps", id: { $0.id }) { one.web = apps.contains { ["stripe", "rc_billing", "paddle"].contains($0.type ?? "") } }
            out.projects.append(one)
        }
        return out
    }
}
