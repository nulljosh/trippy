import XCTest
@testable import TripwireCore

final class LaunchTests: XCTestCase {
    /// Both ways the words are written down: on the label's line, and under it.
    func testReadsLaunchWords() {
        let k = Kit(hunt: """
        # Product Hunt

        Name: Echo

        Tagline (52): Speech to text that never leaves your device

        Description (210): Whisper on your iPhone or Mac. No account, no cloud, no subscription. One payment.

        Topics: Productivity, Privacy, iOS

        Pricing: $0.99 one-time purchase.

        Links
        Web: https://echo.example.com

        ## First comment

        Hi, I built Echo.

        Posting this because I wanted dictation I could trust.

        Post: https://www.producthunt.com/products/voxprint?launch=voxprint
        """, reddit: nil, places: [], more: ["Post: https://x.com/you/status/1 (2026-10-11)", "Post: (thread 1/3 posted, replies pending)"])
        XCTAssertEqual(k.name, "Echo"); XCTAssertEqual(k.tagline, "Speech to text that never leaves your device"); XCTAssertEqual(k.topics, "Productivity, Privacy, iOS")
        XCTAssertTrue(k.about.hasPrefix("Whisper on your iPhone")); XCTAssertTrue(k.once, "it promises one payment")
        XCTAssertEqual(k.comment, "Hi, I built Echo.\n\nPosting this because I wanted dictation I could trust.", "a sentence that starts like a label stays in the comment")
        XCTAssertEqual(k.posted.map(\.place), [.hunt, .x]); XCTAssertEqual(k.links(.x).first?.note, "2026-10-11")
        XCTAssertTrue(k.written); XCTAssertFalse(k.empty)

        let under = Kit(hunt: "Name (<=40 chars):\nStormy\n\nTagline (<=60 chars):\nThe forecast, and nothing else.\n\nDescription (<=260 chars):\nType a city.\nGet the week.\n\nFirst comment (maker story):\nStormy does one job.\n\nPricing line:\nFree, with an optional Stormy Pro.\n", reddit: nil, places: [], more: [])
        XCTAssertEqual(under.name, "Stormy"); XCTAssertEqual(under.tagline, "The forecast, and nothing else."); XCTAssertEqual(under.about, "Type a city.\nGet the week.")
        XCTAssertEqual(under.comment, "Stormy does one job."); XCTAssertFalse(under.once)
        XCTAssertTrue(Kit(hunt: nil, reddit: nil, places: [], more: ["no links here"]).empty)
    }

    /// One file with a heading for each place, or a folder with a file for each.
    func testReadsRedditPlaces() throws {
        let one = Kit(hunt: nil, reddit: "# r/SideProject\n\nTitle: I built a tool\n\nBody: It keeps my case in one place.\nIt is free.\n\n# r/legaladvice (only if flair allows)\n\nTitle: A free app\n\nBody: Not legal advice.\n", places: [], more: [])
        XCTAssertEqual(one.threads.map(\.place), ["SideProject", "legaladvice"]); XCTAssertEqual(one.threads[0].body, "It keeps my case in one place.\nIt is free.")
        let folder = Kit(hunt: nil, reddit: nil, places: [(file: "macapps.md", text: "Note: check the pinned thread.\n\nTitle: Echo, speech to text for Mac\n\nBody:\nMost tools send audio away.\n\nhttps://echo.example.com\n"),
                                                          (file: "SideProject.md", text: "Post: https://www.reddit.com/r/SideProject/comments/1abc/x/ (2026-12-13)\nTitle: I built a terminal\nBody: Because.")], more: [])
        XCTAssertEqual(folder.threads.map(\.place), ["macapps", "SideProject"]); XCTAssertEqual(folder.threads[0].body, "Most tools send audio away.\n\nhttps://echo.example.com")
        XCTAssertEqual(folder.links(.reddit).count, 1)
        let link = try XCTUnwrap(folder.threads[0].link), q = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(link.path, "/r/macapps/submit"); XCTAssertEqual(q.first { $0.name == "title" }?.value, "Echo, speech to text for Mac")
    }

    func testReadsProductHunt() throws {
        let d = Data(#"{"data":{"viewer":{"user":{"username":"you","madePosts":{"edges":[{"node":{"id":"7","name":"Echo: speech to text","slug":"voxprint","tagline":"On your device","url":"https://www.producthunt.com/posts/voxprint?utm_source=api","votesCount":41,"commentsCount":3,"createdAt":"2026-10-11T07:01:00Z","featuredAt":null}}],"pageInfo":{"hasNextPage":true,"endCursor":"abc"}}}}}}"#.utf8)
        let r = try ProductHunt.read(d)
        XCTAssertEqual(r.maker, "you"); XCTAssertEqual(r.next, "abc"); XCTAssertEqual(r.posts.count, 1)
        XCTAssertEqual(r.posts[0].votes, 41); XCTAssertEqual(r.posts[0].short, "Echo"); XCTAssertEqual(r.posts[0].url?.absoluteString, "https://www.producthunt.com/posts/voxprint")
        XCTAssertNotNil(r.posts[0].day); XCTAssertNotNil(ProductHunt.date("2026-10-11T07:01:00.123Z"))
        XCTAssertThrowsError(try ProductHunt.read(Data(#"{"errors":[{"message":"Field 'x' doesn't exist"}]}"#.utf8))) { XCTAssertTrue($0.localizedDescription.contains("doesn't exist")) }
        XCTAssertThrowsError(try ProductHunt.read(Data(#"{"data":{"viewer":null}}"#.utf8)), "a token that belongs to nobody has no pages")
        XCTAssertEqual(Hacker.karma(Data(#"{"created":1795519155,"id":"you","karma":14}"#.utf8)), 14); XCTAssertNil(Hacker.karma(Data("null".utf8)))
    }

    func testReadsPlans() {
        let d = Data(#"{"data":[{"type":"subscriptionGroups","id":"1","attributes":{"referenceName":"Pro"}}],"included":[{"type":"subscriptions","id":"2","attributes":{"name":"Pro Monthly","productId":"a.pro.monthly","state":"APPROVED","subscriptionPeriod":"ONE_MONTH"}},{"type":"other","id":"3"}]}"#.utf8)
        XCTAssertEqual(Plan.read(d), [Plan(name: "Pro Monthly", product: "a.pro.monthly", state: "APPROVED", period: "ONE_MONTH")])
        XCTAssertEqual(Plan.read(Data(#"{"data":[]}"#.utf8)), [])
        func s(_ states: String..., paid: Bool = false) -> Selling { Selling.of(states.map { Plan(name: "", product: "", state: $0) }, paidLately: paid) }
        XCTAssertEqual(s("APPROVED", "REJECTED"), .turnedDown, "one plan turned down needs someone, whatever the other says")
        XCTAssertEqual(s("APPROVED", "READY_TO_SUBMIT"), .onSale); XCTAssertEqual(s("WAITING_FOR_REVIEW", "MISSING_METADATA"), .withApple)
        XCTAssertEqual(s("READY_TO_SUBMIT", "MISSING_METADATA"), .notSent); XCTAssertEqual(s("MISSING_METADATA"), .unfinished)
        XCTAssertEqual(s("REMOVED_FROM_SALE"), .nothing); XCTAssertEqual(s(), .nothing); XCTAssertEqual(s(paid: true), .once)
    }

    func app(_ id: String, _ name: String, live: Bool = true) -> StoreApp {
        StoreApp(id: id, name: name, bundle: "com.you." + name.lowercased(), versions: [StoreVersion(id: id + "v", platform: "IOS", number: "1.0", state: live ? "READY_FOR_SALE" : "PREPARE_FOR_SUBMISSION", at: Date())])
    }
    func sold(_ id: String, _ lately: Int, _ income: Double = 0) -> AppMoney { var a = AppMoney(id: id); a.appID = id; a.lately = lately; a.downloads = lately * 2; if income > 0 { a.income = ["CAD": income]; a.latelyIncome = ["CAD": income] }; return a }

    /// A page is found by the link written down after posting, even under an old name, and by name when there is no link.
    func testPutsItTogether() {
        let apps = [app("1", "Notate"), app("2", "Pan Graphing"), app("3", "Airwell"), app("4", "Gone")].map { a -> StoreApp in var a = a; if a.id == "4" { a.pulled = true }; return a }
        let kits = ["you/echo": Kit(hunt: "Name: Echo\nTagline: On your device. No subscription.\nPost: https://www.producthunt.com/products/voxprint?launch=voxprint", reddit: nil, places: [], more: []),
                    "you/jmux": Kit(hunt: "Name: jmux\nTagline: A terminal", reddit: nil, places: [], more: [])]
        let hunts = [Hunt(id: "a", name: "Voxprint", slug: "voxprint", votes: 9), Hunt(id: "b", name: "Pan", slug: "curvely", votes: 4), Hunt(id: "c", name: "Joshua Tree", slug: "joshua-tree", votes: 2)]
        let all = Launch.pitches(apps: apps, homes: ["1": "you/echo", "2": "you/pan", "4": "you/gone"], sales: Sales(apps: [sold("1", 21, 3), sold("2", 60), sold("3", 161)]),
                                 plans: ["1": [Plan(name: "Pro", product: "p", state: "READY_TO_SUBMIT")]], kits: kits, hunts: hunts)
        XCTAssertEqual(all.map(\.name), ["Airwell", "Pan", "Echo", "jmux", "Joshua Tree"], "most downloads first, a project with no app after the apps, a page nobody claims last, and nothing that is off sale")
        let echo = all[2]
        XCTAssertEqual(echo.hunt?.slug, "voxprint"); XCTAssertEqual(echo.oldName, "Voxprint"); XCTAssertTrue(echo.oldWords); XCTAssertEqual(echo.selling, .notSent)
        XCTAssertEqual(all[1].hunt?.slug, "curvely"); XCTAssertNil(all[1].oldName, "Pan is Pan")
        XCTAssertEqual(all[0].selling, .nothing); XCTAssertFalse(all[0].onHunt); XCTAssertNil(all[3].app)
        XCTAssertNil(Launch.pitches(apps: [app("5", "Notate")], homes: [:], sales: nil, plans: [:], kits: [:], hunts: [Hunt(id: "n", name: "Notate", slug: "notate")])[0].oldName, "the store's own name is not an old one")

        let steps = Launch.steps(all, hunted: true)
        XCTAssertEqual(steps.map(\.kind), [.notSent, .oldWords, .oldName, .nothing, .noPage, .nothing], "nearest to money first, and one of each kind before a second of any")
        XCTAssertEqual(steps[0].title, "Send Echo's subscription to Apple"); XCTAssertTrue(steps[0].why.contains("21 people got it"))
        XCTAssertEqual(steps[3].pitch, "3", "of two apps with nothing to buy, the one more people get"); XCTAssertEqual(steps[4].title, "Put Airwell on Product Hunt")
        XCTAssertEqual(Launch.steps([Pitch(id: "9", name: "New", app: app("9", "New"), plans: [Plan(name: "", product: "", state: "READY_TO_SUBMIT")], selling: .notSent)], hunted: false).first?.why, "It is ready and not sent.", "nobody came yet, so no count")
        XCTAssertEqual(Launch.match([Hunt(id: "b", name: "Bookrank", slug: "bookrank", tagline: "Chapter summaries of your books")], names: ["Kernel"], links: [], tagline: "Chapter summaries of your books")?.slug, "bookrank", "renamed since, same words")
        XCTAssertEqual(Kit(hunt: "**Name:** Scrounger (9 chars)\n\n**Tagline (57 chars):** Craigslist, without the clutter\n\n## Description (260 max)\nFind it.\n", reddit: nil, places: [], more: []).name, "Scrounger")
        XCTAssertFalse(Launch.steps(all, hunted: false).contains { $0.kind == .noPage }, "without Product Hunt's answer a missing page is only a guess")
        let kept = Launch.pitches(apps: apps, homes: [:], sales: Sales(apps: [sold("3", 161)]), plans: ["1": [Plan(name: "Pro", product: "p", state: "APPROVED")]], kits: [:], hunts: [], free: ["1", "3"])
        XCTAssertEqual(kept.first { $0.id == "3" }?.selling, .free); XCTAssertEqual(kept.first { $0.id == "1" }?.selling, .onSale, "a subscription says more than the switch")
        XCTAssertFalse(Launch.steps(kept, hunted: false).contains { $0.pitch == "3" }, "an app that stays free is not told to sell")
        XCTAssertEqual(Set(steps.map(\.id)).count, steps.count)

        let says = Launch.says(all)
        XCTAssertEqual(says.count, 3); XCTAssertTrue(says[0].hasPrefix("242 people got an app")); XCTAssertTrue(says[0].contains("0 of them")); XCTAssertTrue(says[1].hasPrefix("Most people who come cannot pay"))
        XCTAssertTrue(says[2].contains("about 4 new subscribers")); XCTAssertEqual(Launch.says([all[3]]), [], "too few people to say anything")
        XCTAssertEqual(Launch.perHundred(Sales(apps: [sold("1", 100, 3)]), rates: [:], in: "CAD")!, 1.5, accuracy: 0.001); XCTAssertNil(Launch.perHundred(Sales(apps: [sold("1", 20, 3)]), rates: [:], in: "CAD"))
    }

    /// Post Everywhere opens only the places with no post written down.
    func testPostsEverywhere() {
        let kit = Kit(hunt: "Name: Echo\nTagline: On your device", reddit: "# r/a\nTitle: One\nBody: B\n# r/b\nTitle: Two\nBody: B", places: [],
                      more: ["Post: https://www.reddit.com/r/a/comments/1/x/", "Post: https://betalist.com/startups/echo"])
        var p = Pitch(id: "1", name: "Echo", app: app("1", "Echo"), live: true, kit: kit)
        XCTAssertEqual(p.doors.map(\.name), ["Product Hunt", "r/b", "Hacker News", "X", "AlternativeTo", "Uneed", "Indie Hackers"])
        XCTAssertEqual(p.doors.filter(\.filled).map(\.place), [.reddit, .x])
        XCTAssertEqual(p.launchDoors.map(\.name), ["Product Hunt", "r/b"])
        XCTAssertEqual(Pitch(id: "3", name: "Threads", kit: Kit(hunt: nil, reddit: "# r/a\nTitle: One\nBody: B", places: [], more: [])).launchDoors, [], "no words for Product Hunt")
        p.live = false
        XCTAssertEqual(p.doors, [], "not out yet")
        XCTAssertEqual(Pitch(id: "2", name: "Bare").doors, [], "no words to post")
        XCTAssertEqual(Place.of(URL(string: "https://news.ycombinator.com/item?id=1")!), .hacker)
        XCTAssertEqual(Place.of(URL(string: "https://twitter.com/you/status/1")!), .x)
        XCTAssertNil(Place.of(URL(string: "https://example.com")!))
    }

    /// RevenueCat counts Stripe when Stripe is one of its apps, and then Stripe's own number is not added again.
    func testRevenueCat() throws {
        let o = try JSONDecoder().decode(RevenueCat.Overview.self, from: Data(##"{"object":"overview_metrics","currency":"CAD","metrics":[{"object":"overview_metric","id":"active_trials","name":"Active Trials","unit":"#","period":"P0D","value":7,"last_updated_at":null},{"id":"active_subscriptions","value":29},{"id":"mrr","value":86.71},{"id":"revenue","value":104.2},{"id":"something_new","value":null}]}"##.utf8))
        var p = CatMoney.Project(id: "proj1", name: "Harbour"); RevenueCat.fill(&p, o)
        XCTAssertEqual(p.trials, 7); XCTAssertEqual(p.subscribers, 29); XCTAssertEqual(p.monthly, 86.71, accuracy: 0.001); XCTAssertEqual(p.revenue, 104.2, accuracy: 0.001)
        let list = try JSONDecoder().decode(RevenueCat.List<RevenueCat.Project>.self, from: Data(#"{"object":"list","items":[{"object":"project","id":"proj1","name":"Harbour","created_at":1658399423658,"icon_url":null}],"url":"/v2/projects"}"#.utf8))
        XCTAssertEqual(list.items.map(\.id), ["proj1"]); XCTAssertNil(list.next_page)

        let stripe = StripeMoney(monthly: ["CAD": 10], subscribers: 4, trials: 1), cat = CatMoney(projects: [p], currency: "CAD")
        let both = Monthly(stripe: stripe, cat: cat)
        XCTAssertEqual(both.money["CAD"]!, 96.71, accuracy: 0.001); XCTAssertEqual(both.subscribers, 33); XCTAssertEqual(both.note, "33 subscribers, 8 in a trial")
        var web = p; web.web = true
        let once = Monthly(stripe: stripe, cat: CatMoney(projects: [web], currency: "CAD"))
        XCTAssertEqual(once.money["CAD"]!, 86.71, accuracy: 0.001); XCTAssertEqual(once.subscribers, 29)
        XCTAssertEqual(Monthly(stripe: StripeMoney(monthly: ["USD": 2], subscribers: 1), cat: nil).note, "1 subscriber")
        XCTAssertEqual(Monthly(stripe: nil, cat: CatMoney()).money, [:])
    }

    /// What was kept before this version still opens, and what is kept now comes back the same.
    func testKeepsWhatItRead() throws {
        let old = try JSONDecoder().decode(MoneyCache.self, from: Data(#"{"rates":{"USD":0.7},"stripe":{"income":{},"lately":{},"monthly":{"CAD":5},"subscribers":2,"prices":[]}}"#.utf8))
        XCTAssertNil(old.cat); XCTAssertNil(old.stripe?.trials); XCTAssertEqual(old.stripe?.subscribers, 2)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("launch-\(UUID().uuidString)/launch.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        XCTAssertNil(LaunchCache.read(file))
        var c = LaunchCache()
        c.plans = ["1": [Plan(name: "Pro", product: "p", state: "APPROVED")]]; c.kits = ["you/a": Kit(hunt: "Tagline: Hello", reddit: "# r/a\nTitle: T\nBody: B", places: [], more: [])]
        c.hunts = [Hunt(id: "1", name: "A", slug: "a", votes: 3, day: Date(timeIntervalSince1970: 1_800_000_000))]; c.maker = "you"; c.karma = 3; c.hunted = true; c.at = Date(timeIntervalSince1970: 1_800_000_100)
        c.write(file)
        XCTAssertEqual(LaunchCache.read(file), c)
    }
}
