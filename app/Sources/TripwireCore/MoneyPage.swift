import Charts
import SwiftUI

/// The numbers. The last ones read are shown at once, and read again behind them when they are a few minutes old.
@MainActor public final class MoneyBook: ObservableObject {
    public static let shared = MoneyBook()
    @Published var sales: Sales?
    @Published var stripe: StripeMoney?
    @Published var rates: [String: Double] = [:]
    @Published var reading = false
    @Published var connected = false
    @Published var noVendor = false
    @Published var trouble: String?
    @Published var done: String?
    @Published var asOf: Date?
    private let keys = KeychainStore("stripe")
    private var at = Date.distantPast, sample = false

    /// The kept numbers, put up before anything slow: no Keychain, no network. Called when Trippy opens, so the page never waits.
    public func show(_ c: MoneyCache? = MoneyCache.read()) {
        guard !sample, sales == nil, stripe == nil, let c else { return }
        sales = c.sales; stripe = c.stripe; rates = c.rates; asOf = c.at
        connected = c.stripe != nil
    }

    public func load(sample: Bool, force: Bool = false) async {
        self.sample = sample
        if sample { return fill() }
        show()
        guard !reading, force || Date().timeIntervalSince(at) > 300 else { return }
        reading = true; trouble = nil
        defer { reading = false; at = Date() }
        connected = !(keys.read() ?? "").isEmpty
        if !connected { stripe = nil }
        #if os(macOS)
        noVendor = SalesReports.vendor() == nil
        #endif
        async let web: Void = readStripe()
        async let world: Void = readRates()
#if os(macOS)
        if let v = SalesReports.vendor() { do { sales = try await SalesReports.read(vendor: v); keep(fresh: true) } catch { trouble = error.localizedDescription } }
        #endif
        _ = await (web, world)
        keep(fresh: trouble == nil)
    }

    /// Each part is kept as soon as it is read, so quitting halfway loses nothing. The time only moves when Apple or Stripe answered.
    private func keep(fresh: Bool) {
        guard !sample, sales != nil || stripe != nil else { return }
        if fresh { asOf = Date() }
        MoneyCache(sales: sales, stripe: stripe, rates: rates, at: asOf).write()
    }

    private func readRates() async {
        let r = await Cash.rates()
        if !r.isEmpty { rates = r; keep(fresh: false) }
    }

    private func readStripe() async {
        guard connected, let k = keys.read() else { return }
        do { stripe = try await Stripe(k).money(); keep(fresh: false) } catch { trouble = error.localizedDescription }
    }

    func connect(_ key: String) async {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !k.isEmpty, !k.hasPrefix("rk_"), !k.hasPrefix("sk_") { trouble = "A Stripe key starts with rk_ or sk_."; return }
        keys.write(k); connected = !k.isEmpty; stripe = nil
        await load(sample: false, force: true)
    }

    func price(_ a: AppMoney, _ usd: String) async {
        done = nil; trouble = nil
        if sample { done = "This is a sample, so nothing changed."; return }
        #if os(macOS)
        do { try await SalesReports.setPrice(app: a.appID, usd: usd); done = "\(a.name) is now \(Self.usd(usd)). The store can take a few hours to show it." }
        catch { trouble = error.localizedDescription }
        #endif
    }

    func price(_ p: StripePrice, cents: Int) async {
        done = nil; trouble = nil
        if sample { done = "This is a sample, so nothing changed."; return }
        guard let k = keys.read() else { return }
        do { try await Stripe(k).change(p, cents: cents); done = "\(p.name) has its new price."; await load(sample: false, force: true) }
        catch { trouble = error.localizedDescription }
    }

    static func usd(_ p: String) -> String { p == "0" ? "free" : "US$\(p)" }

    private func fill() {
        func app(_ name: String, _ all: Int, _ month: Int, _ got: Double, _ lately: Double) -> AppMoney {
            var a = AppMoney(id: name); a.name = name; a.appID = "1"; a.downloads = all; a.lately = month; a.income = ["CAD": got]; a.latelyIncome = ["CAD": lately]; return a
        }
        var s = Sales()
        s.apps = [app("Harbour", 1840, 212, 312.40, 41.80), app("Ferry", 920, 96, 128.10, 12.55), app("Lantern", 410, 38, 0, 0)]
        s.days = (0..<30).map { Sales.Day(date: String(format: "%02d", $0 + 1), downloads: 6 + ($0 * 7) % 11 + $0 / 4) }
        sales = s
        connected = true
        stripe = StripeMoney(income: ["CAD": 96], lately: ["CAD": 24], monthly: ["CAD": 17.94], subscribers: 6,
                             prices: [StripePrice(id: "a", product: "a", name: "Harbour Pro", cents: 299, currency: "cad", interval: "month", every: 1),
                                      StripePrice(id: "b", product: "b", name: "Ferry unlock", cents: 100, currency: "cad", interval: nil, every: 1)])
    }
}

/// What the apps have made and how many people got them, with the prices one press away.
public struct MoneyPage: View {
    @ObservedObject var book = MoneyBook.shared
    @ObservedObject var stripe = StripeSession.shared
    let sample: Bool
    var under = false
    public init(sample: Bool, under: Bool = false) { self.sample = sample; self.under = under }
    @State private var key = ""
    @State private var vendor = ""
    @State private var editing: String?
    @State private var amount = ""
    @State private var asked: Change?
    @State private var inStripe = false   // Stripe's own pages fill the page: its sign-in, then the dashboard
    @State private var withKey = false

    struct Change: Identifiable { let id = UUID(); let title, note: String; let go: () async -> Void }
    /// Apple hands its sales reports to the asc tool, which only runs on a Mac.
    #if os(macOS)
    static let elsewhere: String? = nil
    #else
    static let elsewhere: String? = "In Trippy on your Mac"
    #endif
    static let prices = ["0", "0.99", "1.99", "2.99", "4.99", "9.99"]

    public var body: some View {
        // A narrow window, or a phone's picture of it: two tiles a row, and only what was made.
        Group {
            if inStripe { StripeDashboard(under: under) { inStripe = false } }
            else { GeometryReader { g in page(narrow: g.size.width < 620) } }
        }
        .foregroundColor(Look.text)
        .task { await book.load(sample: sample) }
        .refreshable { await book.load(sample: sample, force: true) }
        .alert(asked?.title ?? "", isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked) { c in
            Button("Change the Price") { Task { await c.go() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.note) }
    }

    func page(narrow: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        #if os(macOS)
                        Text("Money").font(.title.weight(.bold))   // the iPhone has it in the bar
                        #endif
                        Text(book.rates.isEmpty ? "What your apps have made, as of yesterday." : "What your apps have made, roughly, in \(Locale.current.localizedString(forCurrencyCode: Cash.home) ?? Cash.home).").font(.callout).foregroundColor(Look.sub)
                        if let t = book.asOf { Text("Read \(t.formatted(date: Calendar.current.isDateInToday(t) ? .omitted : .abbreviated, time: .shortened))").font(.caption).foregroundColor(Look.sub) }
                    }
                    Spacer(minLength: 16)
                    if book.reading { ProgressView().controlSize(.small).accessibilityLabel("Reading the reports") }
                    #if os(macOS)
                    Button("Refresh") { Task { await book.load(sample: sample, force: true) } }.buttonStyle(QuietButton(height: 28)).disabled(book.reading)
                    #endif
                }
                if let t = book.trouble { Text(t).foregroundColor(Look.wait).textSelection(.enabled) }
                if let d = book.done { Text(d).foregroundColor(Look.live) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: narrow ? 2 : 4), spacing: 12) {
                    tile("App Store, ever", book.sales.map { words($0.income) }, book.sales.map { "\($0.downloads.formatted()) downloads" } ?? Self.elsewhere)
                    tile("Last 30 days", book.sales.map { words($0.latelyIncome) }, book.sales.map { "\($0.lately.formatted()) downloads" } ?? Self.elsewhere)
                    tile("On the web", book.stripe.map { words($0.income) }, book.stripe.map { "\(words($0.lately)) in 30 days" } ?? (stripe.known ? "In your Stripe dashboard" : "Sign in to Stripe below"))
                    tile("Every month", book.stripe.map { words($0.monthly) }, book.stripe.map { "\($0.subscribers) subscribers" })
                }
                if let s = book.sales, !s.days.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Downloads, last 30 days").font(.headline)
                        Chart(s.days) { BarMark(x: .value("Day", $0.date), y: .value("Downloads", $0.downloads)).foregroundStyle(Look.accent).cornerRadius(3) }
                            .chartXAxis { AxisMarks { v in AxisValueLabel { if let d = v.as(String.self), !narrow || (Int(d.suffix(2)) ?? 0) % 5 == 1 { Text(d.suffix(2)) } } } }
                            .chartYAxis { AxisMarks(position: .leading) { _ in AxisGridLine().foregroundStyle(Look.line.opacity(0.6)); AxisValueLabel().foregroundStyle(Look.sub) } }
                            .frame(height: 160)
                    }
                }
                if book.noVendor { vendorField }
                if let s = book.sales { apps(s, narrow) } else if book.reading, Self.elsewhere == nil { Text("Reading Apple's reports. The first time takes a minute or two.").foregroundColor(Look.sub) }
                web
            }.padding(24).padding(.top, under ? 20 : 0).frame(maxWidth: 1100, alignment: .leading).frame(maxWidth: .infinity)
        }
    }

    func words(_ m: [String: Double]) -> String { Cash.words(m, rates: book.rates) }

    func tile(_ name: String, _ value: String?, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.callout).foregroundColor(Look.sub)
            Text(value ?? "–").font(.system(size: 24, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            Text(note ?? " ").font(.callout).foregroundColor(Look.sub).lineLimit(1)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Look.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).accessibilityElement(children: .combine)
    }

    func apps(_ s: Sales, _ narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text("Apps").font(.headline); Spacer(); Group { if !narrow { Text("30 days").frame(width: 70, alignment: .trailing); Text("Downloads").frame(width: 80, alignment: .trailing) }; Text("Made").frame(width: 110, alignment: .trailing) }.font(.callout).foregroundColor(Look.sub)
                #if os(macOS)
                Color.clear.frame(width: 90, height: 1)
                #endif
            }
                .padding(.bottom, 8)
            ForEach(s.apps) { a in
                Divider()
                HStack {
                    Text(a.name).lineLimit(1)
                    Spacer()
                    Group { if !narrow { Text(a.lately.formatted()).frame(width: 70, alignment: .trailing); Text(a.downloads.formatted()).frame(width: 80, alignment: .trailing) }; Text(words(a.income)).frame(width: 110, alignment: .trailing) }.monospacedDigit()
                    #if os(macOS)   // the price is set through asc, which only runs on a Mac
                    Menu("Price") {
                        ForEach(Self.prices, id: \.self) { p in
                            Button(p == "0" ? "Free" : "US$\(p)") {
                                asked = Change(title: "Make \(a.name) \(MoneyBook.usd(p))?", note: "It starts today, in every country. Apple works the other prices out from the US one.") { await book.price(a, p) }
                            }
                        }
                    }.frame(width: 90).disabled(a.appID.isEmpty)
                    #endif
                }.frame(minHeight: 32)
            }
        }
    }

    var web: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(book.connected ? "Web prices" : "Stripe").font(.headline); Spacer(); if book.connected && !sample { Button("Disconnect Stripe") { Task { await book.connect("") } } } }
            if !book.connected {
                Text(stripe.known ? "Your Stripe dashboard opens here, in Trippy." : "Sign in on Stripe's own page and your dashboard opens here, in Trippy. No key to copy, and Trippy never sees your password.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
                Button(stripe.known ? "Open Stripe" : "Sign In to Stripe") { inStripe = true }.buttonStyle(QuietButton())
                // The totals above and the price buttons need Stripe's API, which a sign-in does not give. A key is the only way to those, so it stays, out of the way.
                Button(withKey ? "Hide the key field" : "Change prices from here with a key") { withKey.toggle() }.buttonStyle(.plain).font(.callout).foregroundColor(Look.sub).underline()
                if withKey {
                    Text("A restricted key from Stripe: read for balance and subscriptions, write for products and prices. It stays in the Keychain here and only goes to Stripe.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
                    HStack { SecureField("rk_live_…", text: $key).textFieldStyle(.roundedBorder).frame(maxWidth: 360); Button("Connect") { let k = key; key = ""; Task { await book.connect(k) } }.buttonStyle(QuietButton(height: 28)).disabled(key.isEmpty) }
                }
            } else if !sample {
                Button("Open Stripe") { inStripe = true }.buttonStyle(QuietButton(height: 28))
            }
            ForEach(book.stripe?.prices ?? []) { p in
                Divider()
                HStack {
                    Text(p.name)
                    Spacer()
                    if editing == p.id {
                        TextField("New price", text: $amount).textFieldStyle(.roundedBorder).frame(width: 90).onSubmit { ask(p) }
                        Button("Set") { ask(p) }.buttonStyle(QuietButton(height: 28)).disabled(cents(p) == nil)
                        Button("Cancel") { editing = nil }
                    } else {
                        Text(p.words).monospacedDigit()
                        Button("Change") { editing = p.id; amount = "" }.buttonStyle(QuietButton(height: 28)).frame(width: 90)
                    }
                }.frame(minHeight: 32)
            }
            if book.stripe?.prices.isEmpty == false { Text("A new price is for new buyers. Checkout links and people who already subscribe keep the old one.").font(.callout).foregroundColor(Look.sub) }
        }
    }

    var vendorField: some View {
        HStack {
            Text("Your vendor number, from Payments and Financial Reports:").font(.callout)
            TextField("Vendor number", text: $vendor).textFieldStyle(.roundedBorder).frame(width: 140)
            Button("Save") { UserDefaults.standard.set(vendor, forKey: "vendor"); Task { await book.load(sample: sample, force: true) } }.buttonStyle(QuietButton(height: 28)).disabled(vendor.isEmpty)
        }
    }

    func cents(_ p: StripePrice) -> Int? {
        guard let v = Double(amount.replacingOccurrences(of: ",", with: ".")), v > 0, v < 10_000 else { return nil }
        let zero = ["jpy", "krw", "vnd", "clp"].contains(p.currency)
        return Int((v * (zero ? 1 : 100)).rounded())
    }
    func ask(_ p: StripePrice) {
        guard let c = cents(p) else { return }
        let new = StripePrice(id: p.id, product: p.product, name: p.name, cents: c, currency: p.currency, interval: p.interval, every: p.every)
        editing = nil
        asked = Change(title: "Change \(p.name) to \(new.words)?", note: "It was \(p.words). New buyers pay the new price.") { await book.price(p, cents: c) }
    }
}
