import Foundation

/// Where words about an app can be posted.
public enum Place: String, Codable, Sendable, CaseIterable {
    case hunt, reddit, hacker, x, alternativeTo, betaList, uneed, indieHackers
    public var words: String {
        switch self {
        case .hunt: "Product Hunt"; case .reddit: "Reddit"; case .hacker: "Hacker News"; case .x: "X"
        case .alternativeTo: "AlternativeTo"; case .betaList: "BetaList"; case .uneed: "Uneed"; case .indieHackers: "Indie Hackers"
        }
    }
    /// Where a new post starts there.
    public var start: URL {
        let s = switch self {
        case .hunt: "https://www.producthunt.com/posts/new"; case .reddit: "https://www.reddit.com/submit"
        case .hacker: "https://news.ycombinator.com/submit"; case .x: "https://x.com/intent/post"
        case .alternativeTo: "https://alternativeto.net/"; case .betaList: "https://betalist.com/submit"
        case .uneed: "https://www.uneed.best/"; case .indieHackers: "https://www.indiehackers.com/"
        }
        return URL(string: s)!
    }
    public static func of(_ u: URL) -> Place? {
        let h = (u.host ?? "").lowercased()
        func at(_ d: String) -> Bool { h == d || h.hasSuffix("." + d) }
        if at("twitter.com") { return .x }
        return allCases.first { at(($0.start.host ?? "").replacingOccurrences(of: "www.", with: "").replacingOccurrences(of: "news.", with: "")) }
    }
}

/// One page to open for a post. `filled` says the words are already in it.
public struct Door: Equatable, Sendable {
    public let place: Place, name: String, url: URL, filled: Bool
}

/// A link someone wrote down after posting.
public struct Posted: Equatable, Hashable, Codable, Sendable {
    public let place: Place, url: URL, note: String
}

/// What a project's `launch` folder holds: the words for Product Hunt and for Reddit, and where they went.
/// `producthunt.md` has a line for each field ("Tagline: ...") and "## First comment". `reddit.md` has a "# r/Place" heading for each
/// place with "Title:" and "Body:" under it, or there is a `reddit` folder with a file for each place. "Post: <link>" says it is up.
public struct Kit: Equatable, Codable, Sendable {
    public struct Thread: Identifiable, Equatable, Codable, Sendable {
        public let place, title, body: String
        public var id: String { place }
        /// Reddit's own page for a new post, with the words already in it. Nothing is posted until its button is pressed there.
        public var link: URL? {
            var c = URLComponents(string: "https://www.reddit.com/r/\(place)/submit")
            c?.queryItems = [.init(name: "type", value: "TEXT"), .init(name: "selftext", value: "true"), .init(name: "title", value: title), .init(name: "text", value: body)]
            return c?.url
        }
    }
    public var name = "", tagline = "", about = "", topics = "", comment = ""
    public var threads: [Thread] = []
    public var posted: [Posted] = []
    /// The words promise one payment or no subscription.
    public var once = false
    public init() {}

    public var written: Bool { !tagline.isEmpty || !about.isEmpty || !comment.isEmpty }
    public var empty: Bool { !written && threads.isEmpty && posted.isEmpty }
    public func links(_ p: Place) -> [Posted] { posted.filter { $0.place == p } }

    static let labels = ["first comment", "description", "tagline", "pricing", "topics", "title", "links", "name", "body", "note", "post"]

    /// "Tagline (52): words", "Tagline (<=60 chars):" with the words under it, and "## First comment".
    static func label(_ line: String) -> (String, String)? {
        let bare = line.drop { $0 == "#" || $0 == " " || $0 == "*" }, low = bare.lowercased()
        guard let l = labels.first(where: { low.hasPrefix($0) }) else { return nil }
        let after = bare.dropFirst(l.count)
        if after.first?.isLetter == true { return nil }   // "Posting this because"
        if let colon = after.firstIndex(of: ":") {
            let between = after[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            guard between.isEmpty || between.hasPrefix("(") || between == "line" else { return nil }
            return (l, after[after.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " *\t")))
        }
        return line.hasPrefix("#") || after.allSatisfy({ $0 == " " || $0 == "*" }) ? (l, "") : nil
    }

    /// Each labelled part of a file, in order. Any other heading ends the part above it.
    static func fields(_ md: String) -> [(label: String, words: String)] {
        var out: [(String, [String])] = []
        for raw in md.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let (l, rest) = label(line) { out.append((l, rest.isEmpty ? [] : [rest])) }
            else if line.hasPrefix("#") { out.append(("", [])) }
            else if !out.isEmpty { out[out.count - 1].1.append(raw) }
        }
        return out.map { ($0.0, $0.1.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    static func links(_ fields: [(label: String, words: String)]) -> [Posted] {
        fields.filter { $0.label == "post" }.compactMap { f in
            guard let at = f.words.range(of: #"https?://[^\s)>\]]+"#, options: .regularExpression), let u = URL(string: String(f.words[at])), let p = Place.of(u) else { return nil }
            let note = f.words[at.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " ()\n"))
            return Posted(place: p, url: u, note: String(note.prefix(80)))
        }
    }

    /// `reddit.md` cut at its "# r/Place" headings. A file named after its place has none.
    static func threads(_ md: String, file: String?) -> [(String, String)] {
        if let file { return [(file.replacingOccurrences(of: ".md", with: ""), md)] }
        var out: [(String, [String])] = []
        for line in md.components(separatedBy: "\n") {
            let bare = line.drop { $0 == "#" || $0 == " " }
            if line.hasPrefix("#"), bare.lowercased().hasPrefix("r/") { out.append((String(bare.dropFirst(2).prefix { $0.isLetter || $0.isNumber || $0 == "_" }), [])) }
            else if !out.isEmpty { out[out.count - 1].1.append(line) }
        }
        return out.map { ($0.0, $0.1.joined(separator: "\n")) }
    }

    static let onceWords = #"no subscriptions?\b|one[- ]time (purchase|payment)|one payment|pay once|no in-app purchases"#

    public init(hunt: String?, reddit: String?, places: [(file: String, text: String)], more: [String]) {
        var all = ""
        if let hunt {
            let f = Self.fields(hunt)
            func get(_ l: String) -> String { f.first { $0.label == l && !$0.words.isEmpty }?.words ?? "" }
            /// One line, without a count someone wrote after it: "Scrounger (9 chars)".
            func line(_ l: String) -> String { (get(l).components(separatedBy: "\n").first ?? "").replacingOccurrences(of: #"\s*\(\d+\s*(chars?|characters?)?\)\s*$"#, with: "", options: .regularExpression) }
            name = line("name"); tagline = line("tagline"); about = get("description"); topics = get("topics"); comment = get("first comment")
            posted += Self.links(f); all += [tagline, about, comment, get("pricing")].joined(separator: "\n")
        }
        for (place, text) in (reddit.map { Self.threads($0, file: nil) } ?? []) + places.flatMap({ Self.threads($0.text, file: $0.file) }) where !place.isEmpty {
            let f = Self.fields(text)
            posted += Self.links(f)
            guard let title = f.first(where: { $0.label == "title" })?.words, !title.isEmpty else { continue }
            let body = f.first { $0.label == "body" }?.words ?? ""
            threads.append(Thread(place: place, title: title, body: body)); all += "\n" + title + "\n" + body
        }
        for m in more { posted += Self.links(Self.fields(m)) }
        var seen = Set<Posted>(); posted = posted.filter { seen.insert($0).inserted }
        once = all.range(of: Self.onceWords, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// One page on Product Hunt.
public struct Hunt: Identifiable, Equatable, Codable, Sendable {
    public let id, name, slug, tagline: String
    public let url: URL?
    public let votes, comments: Int
    public let day: Date?
    public init(id: String, name: String, slug: String, tagline: String = "", url: URL? = nil, votes: Int = 0, comments: Int = 0, day: Date? = nil) {
        self.id = id; self.name = name; self.slug = slug; self.tagline = tagline; self.url = url; self.votes = votes; self.comments = comments; self.day = day
    }
    /// The name without what some put after it: "Echo: speech to text" is Echo.
    public var short: String { name.components(separatedBy: CharacterSet(charactersIn: ":|–—")).first?.trimmingCharacters(in: .whitespaces) ?? name }
}

/// Product Hunt as its maker. Its API reads and never posts, so a token that only reads is enough.
public struct ProductHunt: Sendable {
    let token: String
    public init(_ token: String) { self.token = token }
    static let query = "query($after: String) { viewer { user { username madePosts(first: 50, after: $after) { edges { node { id name slug tagline url votesCount commentsCount createdAt featuredAt } } pageInfo { hasNextPage endCursor } } } } }"

    struct Doc: Decodable {
        struct Node: Decodable { let id, name, slug: String; let tagline, url, createdAt, featuredAt: String?; let votesCount, commentsCount: Int? }
        struct Edge: Decodable { let node: Node }
        struct Info: Decodable { let hasNextPage: Bool; let endCursor: String? }
        struct Made: Decodable { let edges: [Edge]; let pageInfo: Info }
        struct User: Decodable { let username: String?; let madePosts: Made }
        struct Viewer: Decodable { let user: User? }
        struct D: Decodable { let viewer: Viewer? }
        struct E: Decodable { let message: String?; let error_description: String? }
        let data: D?; let errors: [E]?
    }
    static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
    static func read(_ d: Data) throws -> (maker: String, posts: [Hunt], next: String?) {
        guard let doc = try? JSONDecoder().decode(Doc.self, from: d) else { throw Trouble("Product Hunt gave an answer Trippy could not read.") }
        if let e = doc.errors?.first { throw Trouble("Product Hunt: " + (e.message ?? e.error_description ?? "no answer")) }
        guard let u = doc.data?.viewer?.user else { throw Trouble("Product Hunt did not say whose token this is. It needs a developer token, made while signed in.") }
        let posts = u.madePosts.edges.map(\.node).map { n in
            Hunt(id: n.id, name: n.name, slug: n.slug, tagline: n.tagline ?? "", url: n.url.flatMap { URL(string: $0.components(separatedBy: "?")[0]) },
                 votes: n.votesCount ?? 0, comments: n.commentsCount ?? 0, day: date(n.featuredAt) ?? date(n.createdAt))
        }
        return (u.username ?? "", posts, u.madePosts.pageInfo.hasNextPage ? u.madePosts.pageInfo.endCursor : nil)
    }

    /// Every launch this person made, newest first.
    public func posts() async throws -> (maker: String, posts: [Hunt]) {
        var all: [Hunt] = [], maker = "", after: String?
        for _ in 0..<10 {
            var r = URLRequest(url: URL(string: "https://api.producthunt.com/v2/api/graphql")!, timeoutInterval: 30)
            r.httpMethod = "POST"
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: ["query": Self.query, "variables": ["after": after as Any? ?? NSNull()]])
            let (d, res) = try await URLSession.shared.data(for: r)
            if (res as? HTTPURLResponse)?.statusCode == 401 { throw Trouble("Product Hunt did not take that token.") }
            let page = try Self.read(d)
            all += page.posts; maker = page.maker; after = page.next
            if after == nil { break }
        }
        return (maker, all.sorted { ($0.day ?? .distantPast) > ($1.day ?? .distantPast) })
    }
}

/// Hacker News tells anyone how much karma a name has.
public enum Hacker {
    static func karma(_ d: Data) -> Int? { struct U: Decodable { let karma: Int }; return (try? JSONDecoder().decode(U.self, from: d))?.karma }
    public static func karma(of name: String) async -> Int? {
        let safe = name.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        guard !safe.isEmpty, let u = URL(string: "https://hacker-news.firebaseio.com/v0/user/\(safe).json"), let (d, _) = try? await URLSession.shared.data(from: u) else { return nil }
        return karma(d)
    }
}

/// One thing inside an app that Apple sells again every month or year.
public struct Plan: Equatable, Hashable, Codable, Sendable {
    public let name, product, state, period: String
    public init(name: String, product: String, state: String, period: String = "") { self.name = name; self.product = product; self.state = state; self.period = period }

    static func read(_ d: Data) -> [Plan] {
        struct R: Decodable { struct I: Decodable { struct A: Decodable { let name, productId, state, subscriptionPeriod: String? }; let type: String; let attributes: A? }; let included: [I]? }
        return ((try? JSONDecoder().decode(R.self, from: d))?.included ?? []).filter { $0.type == "subscriptions" }.compactMap { i in
            i.attributes.map { Plan(name: $0.name ?? "", product: $0.productId ?? "", state: $0.state ?? "", period: $0.subscriptionPeriod ?? "") }
        }
    }
}

/// Whether there is anything to pay for, the most pressing answer first.
public enum Selling: String, Codable, Sendable, CaseIterable {
    case turnedDown, onSale, withApple, notSent, unfinished, once, nothing, free, unread
    public var words: String {
        switch self {
        case .turnedDown: "Turned down"; case .onSale: "Subscription"; case .withApple: "With Apple"; case .notSent: "Not sent"
        case .unfinished: "Unfinished"; case .once: "Paid for"; case .nothing: "Nothing to buy"; case .free: "Free on purpose"; case .unread: "Not read yet"
        }
    }
    /// From what App Store Connect says about each plan. An app that took money lately with no plan is paid for once.
    public static func of(_ plans: [Plan], paidLately: Bool) -> Selling {
        func any(_ s: String...) -> Bool { plans.contains { s.contains($0.state) } }
        if any("REJECTED", "DEVELOPER_ACTION_NEEDED") { return .turnedDown }
        if any("APPROVED") { return .onSale }
        if any("WAITING_FOR_REVIEW", "IN_REVIEW", "PENDING_BINARY_APPROVAL") { return .withApple }
        if any("READY_TO_SUBMIT") { return .notSent }
        if any("MISSING_METADATA") { return .unfinished }
        return paidLately ? .once : .nothing
    }
}

/// An app, or a project with something to launch, and where it stands.
public struct Pitch: Identifiable, Equatable, Sendable {
    public let id: String        // Apple's number, the project, or a Product Hunt page nothing else claims
    public var name: String
    public var repo: String?
    public var app: StoreApp?
    public var live = false
    public var downloads = 0, lately = 0
    public var made: [String: Double] = [:]
    public var plans: [Plan] = []
    public var selling = Selling.nothing
    public var kit = Kit()
    public var hunt: Hunt?
    /// On Product Hunt under a name the app no longer has.
    public var oldName: String? {
        guard let hunt, Launch.plain(hunt.short) != Launch.plain(name), app.map({ Launch.plain($0.name) != Launch.plain(hunt.short) }) ?? true else { return nil }
        return hunt.short
    }
    /// The words still promise one payment, and there is a subscription now.
    public var oldWords: Bool { kit.once && !plans.isEmpty }
    public var onHunt: Bool { hunt != nil || !kit.links(.hunt).isEmpty }

    /// Every place with no post written down yet. Reddit gets one of its places, since two posts in a day tend to be taken down.
    /// Hacker News is opened empty: its rules ban words written by AI. None for an app that is not out, or with no words.
    public var doors: [Door] {
        guard app == nil || live, kit.written || !kit.threads.isEmpty else { return [] }
        return Place.allCases.compactMap { place in
            if place == .reddit {
                let used = kit.links(.reddit).map { $0.url.path.lowercased() }
                guard let t = kit.threads.first(where: { t in !used.contains { $0.hasPrefix("/r/\(t.place.lowercased())/") } }), let u = t.link else { return nil }
                return Door(place: place, name: "r/\(t.place)", url: u, filled: true)
            }
            guard kit.written, kit.links(place).isEmpty, place != .hunt || hunt == nil else { return nil }
            if place == .x, !kit.tagline.isEmpty, var c = URLComponents(url: place.start, resolvingAgainstBaseURL: false) {
                let store = app.map { " https://apps.apple.com/app/id\($0.id)" } ?? ""
                c.queryItems = [.init(name: "text", value: "\(name): \(kit.tagline)\(store)")]
                if let u = c.url { return Door(place: place, name: place.words, url: u, filled: true) }
            }
            return Door(place: place, name: place.words, url: place.start, filled: false)
        }
    }

    /// Product Hunt's form and Reddit's, for an app with no page there yet. None without words for Product Hunt.
    public var launchDoors: [Door] {
        let d = doors.filter { $0.place == .hunt || $0.place == .reddit }
        return d.contains { $0.place == .hunt } ? d : []
    }
}

/// One thing worth doing, with the reason in numbers.
public struct Step: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case turnedDown, notSent, unfinished, oldWords, oldName, nothing, noPage }
    public let kind: Kind, pitch: String, title: String, why: String, weight: Double
    public var id: String { kind.rawValue + pitch }
}

public enum Launch {
    static func plain(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }

    /// The page for these names: by the link written down after posting, and failing that by name.
    static func match(_ posts: [Hunt], names: [String], links: [URL], tagline: String = "") -> Hunt? {
        let slugs = Set(links.flatMap { u in [u.lastPathComponent] + (URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "launch" }.compactMap(\.value) ?? []) })
        if let p = posts.first(where: { slugs.contains($0.slug) }) { return p }
        let want = Set(names.map(plain).filter { !$0.isEmpty }), line = plain(tagline)
        return posts.first { want.contains(plain($0.short)) || want.contains(plain($0.name)) } ?? (line.count < 12 ? nil : posts.first { plain($0.tagline) == line })   // renamed, same words
    }

    /// Every app that is for sale and every project with launch words, the ones people get most first. Pages on Product Hunt that match nothing come last.
    /// `free` holds the apps the person said stay free, so nobody is told to sell something in them.
    public static func pitches(apps: [StoreApp], homes: [String: String], sales: Sales?, plans: [String: [Plan]], kits: [String: Kit], hunts: [Hunt], free: Set<String> = []) -> [Pitch] {
        var out: [Pitch] = [], left = hunts, used = Set<String>()
        func take(_ p: inout Pitch, _ names: [String]) {
            guard let h = match(left, names: names, links: p.kit.links(.hunt).map(\.url), tagline: p.kit.tagline) else { return }
            p.hunt = h; left.removeAll { $0.id == h.id }
        }
        for a in apps where a.pulled != true {
            let home = homes[a.id].flatMap { $0.isEmpty ? nil : $0 }
            var p = Pitch(id: a.id, name: Board.short(a.name, home: home))
            p.repo = home; p.app = a; p.live = a.versions.contains { $0.stage == .live }
            if let m = sales?.apps.first(where: { $0.appID == a.id }) { p.downloads = m.downloads; p.lately = m.lately; p.made = m.income; p.selling = Selling.of(plans[a.id] ?? [], paidLately: m.latelyIncome.values.contains { $0 > 0 }) }
            else { p.selling = Selling.of(plans[a.id] ?? [], paidLately: false) }
            p.plans = plans[a.id] ?? []
            if p.selling == .nothing, free.contains(a.id) { p.selling = .free }
            // The store's name lags behind a rename. The launch words carry the name the app goes by now.
            if let home, let k = kits[home], used.insert(home).inserted { p.kit = k; if !k.name.isEmpty, k.name.count <= 40 { p.name = k.name } }
            take(&p, [p.name, a.name, home?.components(separatedBy: "/").last ?? "", p.kit.name])
            out.append(p)
        }
        for (repo, k) in kits.sorted(by: { $0.key < $1.key }) where !used.contains(repo) && !k.empty {
            let last = repo.components(separatedBy: "/").last ?? repo
            var p = Pitch(id: repo, name: k.name.isEmpty ? last : k.name); p.repo = repo; p.kit = k
            take(&p, [p.name, last])
            out.append(p)
        }
        out.sort { ($0.lately, $0.downloads, $1.name.lowercased()) > ($1.lately, $1.downloads, $0.name.lowercased()) }
        return out + left.map { h in var p = Pitch(id: "hunt:" + h.slug, name: h.short); p.hunt = h; return p }
    }

    /// What to do, the step that is nearest to money first. `hunted` says Product Hunt was read: without its answer a missing page is only a guess.
    public static func steps(_ all: [Pitch], hunted: Bool) -> [Step] {
        var out: [Step] = []
        for p in all {
            let n = Double(p.lately), got = p.lately == 1 ? "1 person got it" : "\(p.lately.formatted()) people got it"
            let came = p.lately > 0 ? " \(got.prefix(1).uppercased() + got.dropFirst()) in 30 days with nothing to buy." : ""
            func add(_ k: Step.Kind, _ w: Double, _ title: String, _ why: String) { out.append(Step(kind: k, pitch: p.id, title: title, why: why, weight: w + n)) }
            switch p.selling {
            case .turnedDown: add(.turnedDown, 10_000, "Fix \(p.name)'s subscription", "Apple turned it down. Until it is through, nobody can pay.")
            case .notSent: add(.notSent, 3000, "Send \(p.name)'s subscription to Apple", "It is ready and not sent." + came)
            case .unfinished: add(.unfinished, 2000, "Finish \(p.name)'s subscription", "App Store Connect says something is missing. It is often the picture for review.")
            case .nothing where p.live && p.lately >= 30: add(.nothing, 300, "Give \(p.name) something to buy", "\(got.prefix(1).uppercased() + got.dropFirst()) in 30 days, and there is nothing to pay for.")
            default: break
            }
            if p.oldWords { add(.oldWords, 1000, "Rewrite \(p.name)'s launch words", "They still promise one payment or no subscription, and the app has one set up.") }
            if let old = p.oldName { add(.oldName, 600, "Rename \(old) on Product Hunt", "The app is called \(p.name) now.") }
            if p.live, !p.onHunt, hunted {
                add(.noPage, 100, "Put \(p.name) on Product Hunt", p.kit.written ? "The words are written and it has no page there yet." : "It has no page there, and no words yet.")
            }
        }
        // The best step of each kind, then the second of each, so one kind with twenty apps does not bury the rest.
        let ranked = out.sorted { ($0.weight, $1.title) > ($1.weight, $0.title) }
        var turn: [Step.Kind: Int] = [:]
        return ranked.map { s -> (Int, Step) in turn[s.kind, default: 0] += 1; return (turn[s.kind]!, s) }.sorted { ($0.0, $1.1.weight, $1.1.title) < ($1.0, $0.1.weight, $0.1.title) }.map(\.1)
    }

    /// What the numbers add up to, in a few lines. Nothing until some people have come.
    public static func says(_ all: [Pitch]) -> [String] {
        let live = all.filter { $0.app != nil }, lately = live.reduce(0) { $0 + $1.lately }
        guard lately >= 50 else { return [] }
        let can = live.filter { $0.selling == .onSale || $0.selling == .once }.reduce(0) { $0 + $1.lately }, few = lately / 50
        // Only people who got an app with a subscription on sale can become subscribers today.
        let now = live.filter { $0.selling == .onSale }.reduce(0) { $0 + $1.lately } / 50
        func subscribers(_ n: Int) -> String { "about \(n) new \(n == 1 ? "subscriber" : "subscribers") a month" }
        // Until Apple has said what each app sells, nothing here about buying would be true.
        if all.contains(where: { $0.selling == .unread }) { return [] }
        return ["\(lately.formatted()) people got an app in the last 30 days, and \(can.formatted()) of them got one with something to buy.",
                can * 2 < lately ? "Most people who come cannot pay yet. Something to buy in the apps they already get comes before finding more people."
                                 : "Most people who come can pay. More people finding the apps is what moves the number now.",
                "Around 2 in 100 downloads of a free app with a subscription end up paying. With the subscriptions on sale today that is \(now == 0 ? "less than 1 new subscriber a month" : subscribers(now)). If every one of these apps had one, it would be \(subscribers(few))."]
    }

    /// What every hundred downloads has made. Nil until there are enough to say.
    public static func perHundred(_ s: Sales, rates: [String: Double], in home: String = Cash.home) -> Double? {
        guard s.downloads >= 100, let t = Cash.total(s.income, rates: rates, in: home) else { return nil }
        return t / Double(s.downloads) * 100
    }
}

/// The last answers, kept so the page has them at once.
public struct LaunchCache: Equatable, Codable, Sendable {
    public var plans: [String: [Plan]] = [:], kits: [String: Kit] = [:], hunts: [Hunt] = []
    public var maker = "", karma: Int?
    public var hunted = false
    public var at: Date?, plansAt: Date?
    public init() {}
    public static var file: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tripwire/launch.json") }
    public static func read(_ from: URL = file) -> LaunchCache? { (try? Data(contentsOf: from)).flatMap { try? JSONDecoder().decode(LaunchCache.self, from: $0) } }
    public func write(_ to: URL = file) {
        try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: to, options: .atomic)
    }
}

public extension GitHub {
    /// The launch words of many projects in one question. A project with no `launch` folder is left out.
    func kits(_ repos: [String]) async throws -> [String: Kit] {
        struct R: Decodable {
            struct Blob: Decodable { let text: String? }
            struct Entry: Decodable { let name: String; let object: Blob? }
            struct Tree: Decodable { let entries: [Entry]? }
            struct Repo: Decodable { let hunt, reddit, x, hn: Blob?; let places: Tree? }
            let data: [String: Repo?]?
        }
        var out: [String: Kit] = [:]
        let all = repos.filter { $0.split(separator: "/").count == 2 && !$0.contains("\"") && !$0.contains("\\") }
        for start in stride(from: 0, to: all.count, by: 25) {
            let part = Array(all[start..<min(start + 25, all.count)])
            let asks = part.enumerated().map { n, r -> String in
                let p = r.split(separator: "/")
                return "r\(n): repository(owner: \"\(p[0])\", name: \"\(p[1])\") { ...K }"
            }.joined(separator: " ")
            func blob(_ name: String, _ path: String) -> String { "\(name): object(expression: \"HEAD:launch/\(path)\") { ... on Blob { text } }" }
            let q = "query { \(asks) } fragment K on Repository { \(blob("hunt", "producthunt.md")) \(blob("reddit", "reddit.md")) \(blob("x", "x.md")) \(blob("hn", "hn.md")) places: object(expression: \"HEAD:launch/reddit\") { ... on Tree { entries { name object { ... on Blob { text } } } } } }"
            let got = try JSONDecoder().decode(R.self, from: await data("POST", "/graphql", ["query": q])).data ?? [:]
            for (n, r) in part.enumerated() {
                guard let found = got["r\(n)"], let f = found else { continue }
                let places = (f.places?.entries ?? []).compactMap { e in e.name.hasSuffix(".md") ? e.object?.text.map { (file: e.name, text: $0) } : nil }
                let k = Kit(hunt: f.hunt?.text, reddit: f.reddit?.text, places: places, more: [f.x?.text, f.hn?.text].compactMap { $0 })
                if !k.empty { out[r] = k }
            }
        }
        return out
    }
}

public extension AppleLine {
    /// The subscriptions App Store Connect has for one app, in whatever state.
    func plans(_ app: String) async throws -> [Plan] {
        Plan.read(try await send("GET", "/v1/apps/\(app)/subscriptionGroups", [("include", "subscriptions"), ("limit", "50"), ("limit[subscriptions]", "50"),
            ("fields[subscriptionGroups]", "referenceName,subscriptions"), ("fields[subscriptions]", "name,productId,state,subscriptionPeriod")], nil))
    }
    /// Four at a time. An app Apple would not answer for keeps what was known.
    func plans(for apps: [String], known: [String: [Plan]] = [:]) async -> [String: [Plan]] {
        var out = known.filter { apps.contains($0.key) }
        await withTaskGroup(of: (String, [Plan]?).self) { g in
            var next = apps.makeIterator()
            func more() { if let a = next.next() { g.addTask { (a, try? await plans(a)) } } }
            for _ in 0..<4 { more() }
            while let (a, p) = await g.next() { if let p { out[a] = p }; more() }
        }
        return out
    }
}
