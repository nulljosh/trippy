import Charts
import SwiftUI

/// The numbers. The last ones read are shown at once, and read again behind them when they are a few minutes old.
@MainActor public final class MoneyBook: ObservableObject {
    public static let shared = MoneyBook()
    @Published var sales: Sales?
    @Published var stripe: StripeMoney?
    @Published var cat: CatMoney?
    @Published var catConnected = false
    @Published var rates: [String: Double] = [:]
    @Published var reading = false
    @Published var connected = false
    @Published var pairing: String?      // what to look for on Stripe's page while the person is there
    @Published var allowing = false      // RevenueCat is open in the browser
    /// Disconnected here on purpose, so the tool on this Mac is left alone.
    @AppStorage("stripeOff") private var off = false
    @Published var noVendor = false
    @Published var trouble: String?
    @Published var done: String?
    @Published var asOf: Date?
    private let keys = KeychainStore("stripe"), catKeys = KeychainStore("revenuecat")
    private var at = Date.distantPast, sample = false

    /// The kept numbers, put up before anything slow: no Keychain, no network. Called when Trippy opens, so the page never waits.
    public func show(_ c: MoneyCache? = MoneyCache.read()) {
        guard !sample, sales == nil, stripe == nil, cat == nil, let c else { return }
        sales = c.sales; stripe = c.stripe; cat = c.cat; rates = c.rates; asOf = c.at
        connected = c.stripe != nil; catConnected = c.cat != nil
    }

    /// In a task of its own, so looking at another page does not stop it halfway.
    public func load(sample: Bool, force: Bool = false) async { await Task { await read(sample: sample, force: force) }.value }

    private func read(sample: Bool, force: Bool) async {
        self.sample = sample
        if sample { return fill() }
        show()
        guard !reading, force || Date().timeIntervalSince(at) > 300 else { return }
        reading = true; trouble = nil
        defer { reading = false; at = trouble == nil ? Date() : .distantPast }
        connected = await reach() != nil
        if !connected { stripe = nil }
        catConnected = !(catKeys.read() ?? "").isEmpty
        if !catConnected { cat = nil }
        #if os(macOS)
        let vendor = SalesReports.vendor()
        #endif
        async let web: Void = readStripe()
        async let subs: Void = readCat()
        async let world: Void = readRates()
#if os(macOS)
        // The reports are exact to the cent but need a key that may read sales. Apple's website does without one.
        do {
            do { guard let vendor else { throw Trouble("No vendor number") }; sales = try await SalesReports.read(vendor: vendor) } catch { sales = try await SalesReports.web() }
            noVendor = false; keep(fresh: true)
        } catch { noVendor = vendor == nil; trouble = SalesReports.plain(error.localizedDescription) }
        #endif
        _ = await (web, world, subs)
        keep(fresh: trouble == nil)
    }

    /// Each part is kept as soon as it is read, so quitting halfway loses nothing. The time only moves when Apple or Stripe answered.
    private func keep(fresh: Bool) {
        guard !sample, sales != nil || stripe != nil || cat != nil else { return }
        if fresh { asOf = Date() }
        MoneyCache(sales: sales, stripe: stripe, rates: rates, at: asOf, cat: cat).write()
    }

    private func readRates() async {
        let r = await Cash.rates()
        if !r.isEmpty { rates = r; keep(fresh: false) }
    }

    /// A pasted key, or Stripe's own tool when it is signed in on this Mac.
    private func reach() async -> Stripe? {
        if let k = keys.read(), !k.isEmpty { return Stripe(k) }
        #if os(macOS)
        if !off, await Stripe.onThisMac() { return Stripe() }
        #endif
        return nil
    }

    private func readStripe() async {
        guard connected, let s = await reach() else { return }
        do { stripe = try await s.money(); keep(fresh: false) } catch { trouble = error.localizedDescription }
    }

    private func readCat() async {
        guard catConnected else { return }
        do {
            guard let k = try await CatPass.current(catKeys) else { return }
            cat = try await RevenueCat(k).money(); keep(fresh: false)
        } catch {
            if (error as? Trouble)?.stops == true { catKeys.write(""); catConnected = false; cat = nil }
            trouble = error.localizedDescription
        }
    }

    func connectCat(_ key: String) async {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !k.isEmpty, !k.hasPrefix("sk_") { trouble = "A RevenueCat secret key starts with sk_."; return }
        catKeys.write(k); catConnected = !k.isEmpty; cat = nil
        if k.isEmpty { MoneyCache(sales: sales, stripe: stripe, rates: rates, at: asOf).write() }
        await again()
    }

    /// Reads everything after a change, once a reading that was already going has ended.
    private func again() async {
        while reading { try? await Task.sleep(nanoseconds: 200_000_000) }
        await load(sample: false, force: true)
    }

    #if os(macOS)
    /// Both open the person's own browser, where they are signed in already. They press Allow there.
    public func connect() async {
        if !catConnected { await openCat() }
        say("RevenueCat", catConnected && cat != nil, trouble)
    }
    func openCat() async {
        guard !allowing else { return }
        allowing = true; trouble = nil; defer { allowing = false }
        do {
            let p = try await CatSignIn.go()
            guard catKeys.write(p.text) else { throw Trouble("The Keychain would not keep RevenueCat's answer, so it is not connected.") }
            catConnected = true; NSApp.activate(ignoringOtherApps: true)
            await again()
        } catch { trouble = error.localizedDescription }
    }
    func openStripe() async {
        guard pairing == nil else { return }
        trouble = nil; off = false
        if await Stripe.onThisMac() { return await again() }
        pairing = ""; defer { pairing = nil }
        do {
            let p = try await Stripe.pair()
            pairing = p.verification_code ?? ""; NSWorkspace.shared.open(p.browser_url)
            try await Stripe.finish(p); pairing = nil; NSApp.activate(ignoringOtherApps: true)
            await again()
        } catch { trouble = error.localizedDescription }
    }
    #endif

    func connect(_ key: String) async {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !k.isEmpty, !k.hasPrefix("rk_"), !k.hasPrefix("sk_") { trouble = "A Stripe key starts with rk_ or sk_."; return }
        keys.write(k); connected = !k.isEmpty; stripe = nil; off = k.isEmpty
        await again()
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
        guard let s = await reach() else { return }
        do { try await s.change(p, cents: cents); done = "\(p.name) has its new price."; await load(sample: false, force: true) }
        catch { trouble = error.localizedDescription }
    }

    static func usd(_ p: String) -> String { p == "0" ? "free" : "US$\(p)" }

    private func fill() {
        func app(_ name: String, _ all: Int, _ month: Int, _ got: Double, _ lately: Double) -> AppMoney {
            var a = AppMoney(id: name); a.name = name; a.appID = ["Harbour": "1", "Ferry": "2", "Lantern": "3"][name] ?? "1"; a.downloads = all; a.lately = month; a.income = ["CAD": got]; a.latelyIncome = ["CAD": lately]; return a
        }
        var s = Sales()
        s.apps = [app("Harbour", 1840, 212, 312.40, 41.80), app("Ferry", 920, 96, 128.10, 12.55), app("Lantern", 410, 38, 0, 0)]
        s.days = (0..<30).map { Sales.Day(date: String(format: "%02d", $0 + 1), downloads: 6 + ($0 * 7) % 11 + $0 / 4) }
        sales = s
        connected = true
        stripe = StripeMoney(income: ["CAD": 96], lately: ["CAD": 24], monthly: ["CAD": 17.94], subscribers: 6,
                             prices: [StripePrice(id: "a", product: "a", name: "Harbour Pro", cents: 299, currency: "cad", interval: "month", every: 1),
                                      StripePrice(id: "b", product: "b", name: "Ferry unlock", cents: 100, currency: "cad", interval: nil, every: 1)], trials: 1)
        catConnected = true
        cat = CatMoney(projects: [.init(id: "a", name: "Harbour", monthly: 86.71, revenue: 104.2, subscribers: 29, trials: 7), .init(id: "b", name: "Ferry", monthly: 23.92, revenue: 31.1, subscribers: 8, trials: 2)], currency: "CAD")
    }
}

/// What the apps have made and how many people got them, with the prices one press away.
public struct MoneyPage: View {
    @ObservedObject var book = MoneyBook.shared
    @ObservedObject var stripe = StripeSession.shared
    @ObservedObject var launch = LaunchBook.shared   // what each app sells
    let sample: Bool
    var under = false
    var board: Board?
    var show: ((StoreApp) -> Void)?
    /// Files the issue that gives an app something to buy, and starts on it. False when it could not be filed.
    var sell: ((Pitch) async -> Bool)?
    public init(sample: Bool, under: Bool = false, board: Board? = nil, show: ((StoreApp) -> Void)? = nil, sell: ((Pitch) async -> Bool)? = nil) { self.sample = sample; self.under = under; self.board = board; self.show = show; self.sell = sell }
    @State private var filing: Set<String> = []
    @State private var every = false      // all the ideas, not the first few
    @State private var key = ""
    @State private var catKey = ""
    @State private var vendor = ""
    @State private var editing: String?
    @State private var amount = ""
    @State private var asked: Change?
    @State private var inStripe = false   // Stripe's own pages fill the page: its sign-in, then the dashboard
    @State private var withKey = false
    @State private var withCatKey = false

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
        .task { await book.load(sample: sample); if let board { await launch.load(board) } }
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
                if book.sales?.rounded == true { Text("Apple's website rounds each day's sales to a whole dollar, so a 99 cent sale reads high. Exact cents need an App Store Connect key with the Sales role.").font(.callout).foregroundColor(Look.sub) }
                if let t = book.trouble { Text(t).foregroundColor(Look.wait).textSelection(.enabled) }
                if let d = book.done { Text(d).foregroundColor(Look.live) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: narrow ? 2 : 4), spacing: 12) {
                    tile("App Store, ever", book.sales.map { upTo($0) + words($0.income) }, book.sales.map { "\($0.downloads.formatted()) downloads" } ?? Self.elsewhere)
                    tile("Last 30 days", book.sales.map { upTo($0) + words($0.latelyIncome) }, book.sales.map { "\($0.lately.formatted()) downloads" } ?? Self.elsewhere)
                    tile("On the web", book.stripe.map { words($0.income) }, book.stripe.map { "\(words($0.lately)) in 30 days" } ?? (stripe.known ? "In your Stripe dashboard" : "Connect Stripe below"))
                    let m = book.stripe == nil && book.cat == nil ? nil : Monthly(stripe: book.stripe, cat: book.cat)
                    tile("Every month", m.map { words($0.money) }, m?.note ?? "Subscriptions, once one is connected")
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
                if let s = book.sales { more(s, narrow) }
                ways
                if book.noVendor { vendorField }
                if let s = book.sales { apps(s, narrow) } else if book.reading, Self.elsewhere == nil { Text("Reading Apple's reports. The first time takes a minute or two.").foregroundColor(Look.sub) }
                // Who pays comes before the prices. Until RevenueCat is connected its offer waits at the bottom.
                if book.catConnected { subscriptions(narrow) }
                web
                if !book.catConnected { subscriptions(narrow) }
            }.padding(24).padding(.top, under ? 20 : 0).frame(maxWidth: 1100, alignment: .leading).frame(maxWidth: .infinity)
        }
    }

    func words(_ m: [String: Double]) -> String { Cash.words(m, rates: book.rates) }
    func upTo(_ s: Sales) -> String { s.rounded == true && !s.income.isEmpty ? "Up to " : "" }

    func tile(_ name: String, _ value: String?, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.callout).foregroundColor(Look.sub)
            Text(value ?? "–").font(.system(size: 24, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            Text(note ?? " ").font(.callout).foregroundColor(Look.sub).lineLimit(1)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Look.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).accessibilityElement(children: .combine)
    }

    static let marks: [Income.Idea.Kind: String] = [.sell: "cart.badge.plus", .sooner: "hand.tap", .yearly: "calendar", .first: "star", .spike: "chart.line.uptrend.xyaxis"]

    /// What the numbers say, then what would bring in more, the most people first.
    @ViewBuilder func more(_ s: Sales, _ narrow: Bool) -> some View {
        let says = Income.says(s, launch.pitches), ideas = Income.ideas(s, launch.pitches, rates: book.rates)
        if !says.isEmpty { VStack(alignment: .leading, spacing: 4) { ForEach(says, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) } } }
        if !ideas.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("How to make more").font(.headline).padding(.bottom, 8)
                ForEach(every ? ideas : Array(ideas.prefix(5))) { i in
                    let a = launch.pitches.first { $0.id == i.app }?.app
                    Divider()
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: Self.marks[i.kind]!).foregroundColor(Look.accent).frame(width: 18).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(i.title).fontWeight(.medium)
                            Text(i.why).font(.callout).foregroundColor(Look.sub)
                        }.fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 12)
                        if let a, let show, !narrow { Button("Show the App") { show(a) }.buttonStyle(QuietButton(height: 28)).fixedSize() }
                    }.padding(.vertical, 8)
                }
                if ideas.count > 5 {
                    Divider()
                    Button(every ? "Show fewer" : "Show all \(ideas.count)") { withAnimation(.easeOut(duration: 0.15)) { every.toggle() } }.buttonStyle(.plain).font(.callout).foregroundColor(Look.sub).frame(minHeight: 32)
                }
            }
        }
    }

    /// Every app that is out, under the way it makes money.
    @ViewBuilder var ways: some View {
        let live = launch.pitches.filter { $0.app != nil && $0.live }
        if !live.isEmpty {
            let by = Dictionary(grouping: live) { Income.Way.of($0) }
            VStack(alignment: .leading, spacing: 0) {
                Text("How each app makes money").font(.headline)
                ForEach(Income.Way.allCases.filter { by[$0] != nil }, id: \.self) { w in
                    Text("\(w.words), \(by[w]!.count)").font(.callout).foregroundColor(Look.sub).padding(.top, 12).padding(.bottom, 4)
                    ForEach(by[w]!) { p in
                        Divider()
                        HStack(spacing: 12) {
                            Text(p.name).lineLimit(1)
                            Spacer(minLength: 8)
                            way(p, w)
                        }.frame(minHeight: 36)
                    }
                }
            }
        }
    }

    /// The switch and the button one app has.
    @ViewBuilder func way(_ p: Pitch, _ w: Income.Way) -> some View {
        if let a = p.app {
            if w == .nothing || w == .free {
                Toggle("Free on purpose", isOn: Binding(get: { launch.free.contains(a.id) }, set: { if let board { launch.keepFree(a.id, $0, board) } })).toggleStyle(.switch).controlSize(.small).fixedSize()
            }
            if w == .nothing, let sell, let home = p.repo {
                if board?.issues.contains(where: { $0.repo == home && $0.title == Board.sellTitle(p.name) }) == true { Text("Issue filed").font(.callout).foregroundColor(Look.sub) }
                else {
                    Button(filing.contains(p.id) ? "Filing" : "Add a Subscription") {
                        filing.insert(p.id)
                        Task { if await !sell(p) { book.trouble = board?.trouble ?? "The issue for \(p.name) could not be filed." }; filing.remove(p.id) }
                    }.buttonStyle(QuietButton(height: 28)).disabled(filing.contains(p.id) || sample).fixedSize()
                }
            } else if w == .onTheWay, let show {
                Button("Show the App") { show(a) }.buttonStyle(QuietButton(height: 28)).fixedSize()
            }
        }
    }

    /// What a hundred downloads of this app has made. A dash until there are enough to say.
    func each(_ a: AppMoney) -> String { a.downloads < 30 ? "–" : Cash.total(a.income, rates: book.rates).map { ($0 / Double(a.downloads) * 100).formatted(.currency(code: Cash.home)) } ?? "–" }

    func apps(_ s: Sales, _ narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text("Apps").font(.headline); Spacer(); Group { if !narrow { Text("30 days").frame(width: 70, alignment: .trailing); Text("Downloads").frame(width: 80, alignment: .trailing); Text("Per 100").frame(width: 80, alignment: .trailing) }; Text("Made").frame(width: 110, alignment: .trailing) }.font(.callout).foregroundColor(Look.sub)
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
                    Group { if !narrow { Text(a.lately.formatted()).frame(width: 70, alignment: .trailing); Text(a.downloads.formatted()).frame(width: 80, alignment: .trailing); Text(each(a)).frame(width: 80, alignment: .trailing) }; Text(words(a.income)).frame(width: 110, alignment: .trailing) }.monospacedDigit()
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
                #if os(macOS)
                if Shell.find("stripe") != nil {
                    Text(book.pairing.map { $0.isEmpty ? "Opening Stripe in your browser." : "Stripe is open in your browser. Check that it shows \($0), then press Allow." } ?? "Stripe opens in your browser, where you are signed in. Press Allow there and your sales and prices show here.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
                    Button("Connect Stripe") { Task { await book.openStripe() } }.buttonStyle(QuietButton()).disabled(book.pairing != nil)
                } else { inside }
                #else
                inside
                #endif
            } else if !sample {
                #if os(macOS)
                Link("Open Stripe", destination: StripeSession.home).foregroundColor(Look.accent)
                #else
                Button("Open Stripe") { inStripe = true }.buttonStyle(QuietButton(height: 28))
                #endif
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

    /// Without Stripe's tool: its own pages in here, or a key for the totals and the prices, which a sign-in does not give.
    @ViewBuilder var inside: some View {
        Text(stripe.known ? "Your Stripe dashboard opens here, in Trippy." : "Sign in on Stripe's own page and your dashboard opens here, in Trippy. Trippy never sees your password.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
        Button(stripe.known ? "Open Stripe" : "Sign In to Stripe") { inStripe = true }.buttonStyle(QuietButton())
        Button(withKey ? "Hide the key field" : "Change prices from here with a key") { withKey.toggle() }.buttonStyle(.plain).font(.callout).foregroundColor(Look.sub).underline()
        if withKey {
            Text("A restricted key from Stripe: read for balance and subscriptions, write for products and prices. It stays in the Keychain here and only goes to Stripe.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
            HStack { SecureField("rk_live_…", text: $key).textFieldStyle(.roundedBorder).frame(maxWidth: 360); Button("Connect") { let k = key; key = ""; Task { await book.connect(k) } }.buttonStyle(QuietButton(height: 28)).disabled(key.isEmpty) }
        }
    }

    /// A version 2 secret key that may read projects and charts.
    var catField: some View {
        HStack { SecureField("sk_…", text: $catKey).textFieldStyle(.roundedBorder).frame(maxWidth: 360); Button("Connect") { let k = catKey; catKey = ""; Task { await book.connectCat(k) } }.buttonStyle(QuietButton(height: 28)).disabled(catKey.isEmpty) }
    }

    /// RevenueCat: who pays again and who is still trying, for the App Store and the web in one count.
    func subscriptions(_ narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(book.catConnected ? "Subscriptions" : "RevenueCat").font(.headline); Spacer(); if book.catConnected && !sample { Button("Disconnect RevenueCat") { Task { await book.connectCat("") } } } }
            if !book.catConnected {
                Text("Apple's reports say what was paid and are a day late. RevenueCat says how many people pay every month and how many are in a free trial, for the App Store and the web together.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
                #if os(macOS)
                Text(book.allowing ? "RevenueCat is open in your browser. Press Allow there." : "It opens in your browser, where you are signed in. Trippy asks to read your projects and their numbers, nothing else.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
                Button("Connect RevenueCat") { Task { await book.openCat() } }.buttonStyle(QuietButton()).disabled(book.allowing)
                Button(withCatKey ? "Hide the key field" : "Use a secret key instead") { withCatKey.toggle() }.buttonStyle(.plain).font(.callout).foregroundColor(Look.sub).underline()
                if withCatKey { catField }
                #else
                catField
                #endif
            } else if let c = book.cat {
                HStack { Text("From RevenueCat" + (c.web ? ", the web included" : "")).font(.callout).foregroundColor(Look.sub); Spacer()
                    Group { if !narrow { Text("In a trial").frame(width: 80, alignment: .trailing); Text("28 days").frame(width: 100, alignment: .trailing) }; Text("Subscribers").frame(width: 90, alignment: .trailing); Text("Every month").frame(width: 110, alignment: .trailing) }.font(.callout).foregroundColor(Look.sub)
                }
                ForEach(c.projects) { p in
                    Divider()
                    HStack {
                        Text(p.name).lineLimit(1)
                        Spacer()
                        Group { if !narrow { Text(p.trials.formatted()).frame(width: 80, alignment: .trailing); Text(words([c.currency: p.revenue])).frame(width: 100, alignment: .trailing) }; Text(p.subscribers.formatted()).frame(width: 90, alignment: .trailing); Text(words([c.currency: p.monthly])).frame(width: 110, alignment: .trailing) }.monospacedDigit()
                    }.frame(minHeight: 32).accessibilityElement(children: .combine)
                }
                if c.projects.isEmpty { Text("This key sees no projects.").font(.callout).foregroundColor(Look.sub) }
            }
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
