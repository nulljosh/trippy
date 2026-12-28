import AppKit
import Foundation
import TripwireCore

/// A store page's words in one language.
struct ListingWords: Equatable {
    var name = "", subtitle = "", promo = "", about = "", news = "", keywords = "", support = "", marketing = "", privacy = ""

    struct Field: Identifiable {
        let title: String, path: WritableKeyPath<ListingWords, String>, flag: String, room: Int?
        var info = false            // belongs to the app, not to one version
        var clear: String? = nil    // the flag that empties it. Apple's tool cannot empty the others
        var always = false          // Apple takes it on a live version too
        var id: String { flag }
    }
    static let fields: [Field] = [
        Field(title: "Name", path: \.name, flag: "--name", room: 30, info: true),
        Field(title: "Subtitle", path: \.subtitle, flag: "--subtitle", room: 30, info: true, clear: "--clear-subtitle"),
        Field(title: "What's New", path: \.news, flag: "--whats-new", room: 4000),
        Field(title: "Promotional Text", path: \.promo, flag: "--promotional-text", room: 170, clear: "--clear-promotional-text", always: true),
        Field(title: "Description", path: \.about, flag: "--description", room: 4000),
        Field(title: "Search Words", path: \.keywords, flag: "--keywords", room: 100),
        Field(title: "Support Page", path: \.support, flag: "--support-url", room: nil),
        Field(title: "Website", path: \.marketing, flag: "--marketing-url", room: nil),
        Field(title: "Privacy Policy", path: \.privacy, flag: "--privacy-policy-url", room: nil, info: true, clear: "--clear-privacy-policy-url"),
    ]

    init() {}
    init(version v: Item?, info i: Item?) {
        name = i?.text("name") ?? ""; subtitle = i?.text("subtitle") ?? ""; privacy = i?.text("privacyPolicyUrl") ?? ""
        promo = v?.text("promotionalText") ?? ""; about = v?.text("description") ?? ""; news = v?.text("whatsNew") ?? ""
        keywords = v?.text("keywords") ?? ""; support = v?.text("supportUrl") ?? ""; marketing = v?.text("marketingUrl") ?? ""
    }

    func changed(from old: ListingWords) -> [Field] { Self.fields.filter { self[keyPath: $0.path] != old[keyPath: $0.path] } }

    /// Why Apple would refuse these words, one line each.
    func problems(from old: ListingWords) -> [String] {
        changed(from: old).compactMap { f in
            let s = self[keyPath: f.path]
            if let r = f.room, s.count > r { return "\(f.title) is \(s.count - r) too long." }
            if s.isEmpty, f.clear == nil { return "\(f.title) can't be left empty." }
            if f.room == nil, !s.isEmpty, URL(string: s)?.scheme?.hasPrefix("http") != true { return "\(f.title) needs a full web address." }
            return nil
        }
    }

    /// The calls that save what changed: one for the app's own words, one for the version's.
    func saves(from old: ListingWords, version: String?, info: String?) -> [[String]] {
        [(true, info), (false, version)].compactMap { own, id in
            let mine = changed(from: old).filter { $0.info == own }
            guard let id, !mine.isEmpty else { return nil }
            let empties = mine.contains { self[keyPath: $0.path].isEmpty }
            return ["localizations", "update"] + (own ? ["--type", "app-info"] : []) + ["--id", id]
                + mine.flatMap { f -> [String] in let s = self[keyPath: f.path]; return s.isEmpty ? [f.clear].compactMap { $0 } : [f.flag, s] } + (empties ? ["--confirm"] : [])
        }
    }
}

/// Which place on the store a picture belongs in, told from its size alone.
enum Shelf {
    static let sizes: [(type: String, name: String, platform: String, fits: [(Int, Int)])] = [
        ("IPHONE_67", "iPhone 6.9-inch", "IOS", [(1320, 2868), (1290, 2796), (1260, 2736)]), ("IPHONE_65", "iPhone 6.5-inch", "IOS", [(1242, 2688), (1284, 2778)]),
        ("IPHONE_61", "iPhone 6.3-inch", "IOS", [(1206, 2622), (1179, 2556)]), ("IPHONE_58", "iPhone 6.1-inch", "IOS", [(1170, 2532), (1125, 2436), (1080, 2340)]),
        ("IPHONE_55", "iPhone 5.5-inch", "IOS", [(1242, 2208)]), ("IPHONE_47", "iPhone 4.7-inch", "IOS", [(750, 1334)]), ("IPHONE_DUO", "iPhone Duo", "IOS", [(1398, 2034), (2007, 2853)]),
        ("IPAD_PRO_3GEN_129", "iPad 13-inch", "IOS", [(2064, 2752), (2048, 2732)]), ("IPAD_PRO_3GEN_11", "iPad 11-inch", "IOS", [(1668, 2420), (1668, 2388), (1640, 2360), (1488, 2266)]),
        ("IPAD_105", "iPad 10.5-inch", "IOS", [(1668, 2224)]), ("IPAD_97", "iPad 9.7-inch", "IOS", [(1536, 2048)]),
        ("WATCH_ULTRA", "Apple Watch Ultra", "IOS", [(422, 514), (410, 502)]), ("WATCH_SERIES_10", "Apple Watch", "IOS", [(416, 496)]), ("WATCH_SERIES_7", "Apple Watch 45 mm", "IOS", [(396, 484)]),
        ("DESKTOP", "Mac", "MAC_OS", [(1280, 800), (1440, 900), (2560, 1600), (2880, 1800)]),
        ("APPLE_TV", "Apple TV", "TV_OS", [(1920, 1080), (3840, 2160)]), ("APPLE_VISION_PRO", "Vision Pro", "VISION_OS", [(3840, 2160)]),
    ]
    static func type(_ w: Int, _ h: Int, on platform: String) -> String? {
        sizes.first { $0.platform == platform && $0.fits.contains { ($0 == w && $1 == h) || (platform == "IOS" && $0 == h && $1 == w) } }?.type
    }
    static func bare(_ type: String) -> String { type.replacingOccurrences(of: "APP_", with: "", options: .anchored) }
    static func name(_ type: String) -> String {
        let t = bare(type)
        return sizes.first { $0.type == t }?.name ?? t.replacingOccurrences(of: "_", with: " ").capitalized.replacingOccurrences(of: "Iphone", with: "iPhone").replacingOccurrences(of: "Ipad", with: "iPad")
    }
}

/// One picture on the page: already with Apple, or dropped in and waiting for Save.
struct Shot: Identifiable, Equatable {
    let id: String, name: String
    var asset: Asset? = nil, file: URL? = nil
    static func == (a: Shot, b: Shot) -> Bool { a.id == b.id }
}

/// The pictures of one screen size, in the order the store shows them.
struct ShotRow: Identifiable, Equatable {
    let type: String, set: String?
    var shots: [Shot]
    var id: String { type }
    static let room = 10
}

enum Shots {
    static func gone(_ now: [ShotRow], _ was: [ShotRow]) -> [Shot] { let kept = Set(now.flatMap(\.shots).map(\.id)); return was.flatMap(\.shots).filter { !kept.contains($0.id) } }
    static func new(_ now: [ShotRow]) -> [Shot] { now.flatMap(\.shots).filter { $0.file != nil } }
    /// Whether a row must be put in order once its new pictures are up. New ones land at the end by themselves.
    static func moved(_ row: ShotRow, _ was: ShotRow?) -> Bool {
        let old = (was?.shots ?? []).map(\.id).filter { i in row.shots.contains { $0.id == i } }
        return row.shots.map(\.id) != old + row.shots.filter { $0.file != nil }.map(\.id)
    }
    /// What Save would do, in words.
    static func words(_ now: [ShotRow], _ was: [ShotRow]) -> [String] {
        let added = new(now).count, gone = gone(now, was).count, moved = now.contains { r in Self.moved(r, was.first { $0.type == r.type }) }
        return [added > 0 ? "\(added) new picture\(added == 1 ? "" : "s")" : nil, gone > 0 ? "\(gone) picture\(gone == 1 ? "" : "s") removed" : nil, moved ? "pictures in a new order" : nil].compactMap { $0 }
    }

    /// Reads a dropped file and leaves out the see-through layer Apple refuses. Throws in words when it fits no screen.
    static func take(_ file: URL, on platform: String) throws -> (type: String, shot: Shot) {
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw Trouble("\(file.lastPathComponent) is not a picture.") }
        guard let type = Shelf.type(img.width, img.height, on: platform) else { throw Trouble("\(file.lastPathComponent) is \(img.width) by \(img.height), which fits no screen Apple lists for this version.") }
        guard let c = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Trouble("\(file.lastPathComponent) could not be read.") }
        let all = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        c.setFillColor(.white); c.fill(all); c.draw(img, in: all)
        let id = UUID().uuidString, dir = FileManager.default.temporaryDirectory.appendingPathComponent("trippy-shots/\(id)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent(file.deletingPathExtension().lastPathComponent + ".png")
        guard let made = c.makeImage(), let png = NSBitmapImageRep(cgImage: made).representation(using: .png, properties: [:]) else { throw Trouble("\(file.lastPathComponent) could not be read.") }
        try png.write(to: out)
        return (type, Shot(id: id, name: out.lastPathComponent, file: out))
    }
}

/// One app's store page: every language of the version on screen, what Apple has, and what is typed but not saved.
@MainActor final class ListingBook: ObservableObject {
    @Published var version: StoreVersion?
    @Published var language = ""
    @Published var words: [String: ListingWords] = [:]
    @Published var rows: [String: [ShotRow]] = [:]
    @Published private(set) var saved: [String: ListingWords] = [:]
    @Published private(set) var had: [String: [ShotRow]] = [:]
    @Published private(set) var doing: String?
    @Published var trouble: String?
    private(set) var ids: [String: (version: String, info: String?)] = [:]
    private(set) var infoOpen = false
    private var turn = 0

    var languages: [String] { saved.keys.sorted { Self.title($0) < Self.title($1) } }
    static func title(_ l: String) -> String { Locale.current.localizedString(forIdentifier: l) ?? l }

    func editable(_ f: ListingWords.Field) -> Bool { f.info ? infoOpen : f.always || version?.editable == true }
    func dirty(_ l: String) -> Bool { words[l] != saved[l] || Shots.words(rows[l] ?? [], had[l] ?? []).isEmpty == false }
    var touched: [String] { languages.filter(dirty) }
    /// One line per language: "English: Subtitle, 2 new pictures".
    var changes: [String] { touched.map { l in "\(Self.title(l)): " + ((words[l]?.changed(from: saved[l] ?? .init()).map(\.title) ?? []) + Shots.words(rows[l] ?? [], had[l] ?? [])).joined(separator: ", ") } }
    var problems: [String] { touched.flatMap { l in words[l]?.problems(from: saved[l] ?? .init()) ?? [] } }
    func undo() { words = saved; rows = had; trouble = nil }

    func load(_ app: StoreApp, _ v: StoreVersion) async {
        turn += 1; let mine = turn
        version = v; trouble = nil; saved = [:]; words = [:]; had = [:]; rows = [:]; ids = [:]; doing = "Reading the store page"
        defer { if mine == turn { doing = nil } }
        do {
            async let locs = ASC.items(["localizations", "list", "--version", v.id, "--paginate"])
            let infos = try await ASC.items(["apps", "info", "list", "--app", app.id])
            let open = infos.first { ($0.text("state") ?? "READY") .hasPrefix("READY_FOR_DISTRIBUTION") == false }   // the one Apple still takes words on
            let info = open ?? infos.first
            let own = info == nil ? [] : try await ASC.items(["localizations", "list", "--app", app.id, "--type", "app-info", "--app-info", info!.id, "--paginate"])
            let got = try await locs
            guard mine == turn else { return }
            infoOpen = open.map { ["PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED"].contains($0.text("state") ?? $0.text("appStoreState") ?? "") } ?? false
            for l in got { guard let k = l.text("locale") else { continue }; let i = own.first { $0.text("locale") == k }; ids[k] = (l.id, i?.id); saved[k] = ListingWords(version: l, info: i) }
            words = saved
            if saved[language] == nil { language = saved["en-US"] != nil ? "en-US" : saved["en-CA"] != nil ? "en-CA" : languages.first ?? "" }
            if saved.isEmpty { trouble = "This version has no languages yet." }
        } catch { if mine == turn, !Task.isCancelled { trouble = error.localizedDescription } }
    }

    func loadPictures() async {
        let l = language, mine = turn
        guard let id = ids[l]?.version, had[l] == nil else { return }
        do {
            let got = try await Self.pictures(id)
            guard mine == turn, had[l] == nil else { return }
            had[l] = got; rows[l] = got
        } catch { if mine == turn, !Task.isCancelled { trouble = error.localizedDescription } }
    }
    static func pictures(_ loc: String) async throws -> [ShotRow] {
        try JSONDecoder().decode(MediaSets.self, from: try await ASC.run(["screenshots", "list", "--version-localization", loc])).sets.map { s in
            ShotRow(type: Shelf.bare(s.set.text("screenshotDisplayType") ?? ""), set: s.set.id, shots: s.assets.map { Shot(id: $0.id, name: $0.attributes?.fileName ?? "", asset: $0) })
        }.sorted { a, b in (Shelf.sizes.firstIndex { $0.type == a.type } ?? 99) < (Shelf.sizes.firstIndex { $0.type == b.type } ?? 99) }
    }

    /// Pictures dropped on the page sort themselves by their size.
    func drop(_ files: [URL]) {
        guard let v = version, v.editable else { trouble = "This version is out, so new pictures go with the next one."; return }
        var all = rows[language] ?? [], wrong: [String] = []
        for f in files.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            do {
                let (type, shot) = try Shots.take(f, on: v.platform)
                if let i = all.firstIndex(where: { $0.type == type }) {
                    if all[i].shots.count >= ShotRow.room { wrong.append("\(Shelf.name(type)) already has ten pictures.") } else { all[i].shots.append(shot) }
                } else { all.append(ShotRow(type: type, set: nil, shots: [shot])) }
            } catch { wrong.append(error.localizedDescription) }
        }
        rows[language] = all; trouble = wrong.isEmpty ? nil : wrong.joined(separator: "\n")
    }
    func remove(_ s: Shot) { edit { $0.shots.removeAll { $0.id == s.id } } }
    /// Puts one picture in another's place, within its own row.
    func move(_ id: String, onto target: String) {
        edit { r in
            guard id != target, let from = r.shots.firstIndex(where: { $0.id == id }), let to = r.shots.firstIndex(where: { $0.id == target }) else { return }
            r.shots.insert(r.shots.remove(at: from), at: to)
        }
    }
    private func edit(_ f: (inout ShotRow) -> Void) { guard var all = rows[language] else { return }; for i in all.indices { f(&all[i]) }; rows[language] = all }

    /// Words first, then pictures. What went through counts as saved even when a later part fails.
    func save() async {
        guard doing == nil, problems.isEmpty else { return }
        trouble = nil; defer { doing = nil }
        for l in touched {
            guard let id = ids[l], let now = words[l] else { continue }
            do {
                doing = "Saving \(Self.title(l))"
                for call in now.saves(from: saved[l] ?? .init(), version: id.version, info: id.info) { _ = try await ASC.run(call) }
                saved[l] = now
                if let r = rows[l], !Shots.words(r, had[l] ?? []).isEmpty {
                    doing = "Sending pictures"
                    try await send(r, was: had[l] ?? [], to: id.version)
                    let fresh = try await Self.pictures(id.version); had[l] = fresh; rows[l] = fresh
                }
            } catch { trouble = error.localizedDescription; if let fresh = try? await Self.pictures(id.version) { had[l] = fresh }; return }
        }
    }
    private func send(_ now: [ShotRow], was: [ShotRow], to loc: String) async throws {
        for s in Shots.gone(now, was) { _ = try await ASC.run(["screenshots", "delete", "--id", s.id, "--confirm"]) }
        for r in now {
            let new = r.shots.filter { $0.file != nil }
            for s in new { _ = try await ASC.run(["screenshots", "upload", "--version-localization", loc, "--path", s.file!.path, "--device-type", r.type], timeout: 600) }
            guard Shots.moved(r, was.first { $0.type == r.type }), let up = try await Self.pictures(loc).first(where: { $0.type == r.type }), let set = up.set else { continue }
            // New pictures have Apple's ids now, in the order they went up.
            var fresh = up.shots.map(\.id).filter { i in !r.shots.contains { $0.id == i } }
            let order = r.shots.compactMap { s in s.file == nil ? s.id : fresh.isEmpty ? nil : fresh.removeFirst() }
            _ = try await ASC.run(["screenshots", "reorder", "--set-id", set, "--ids", order.joined(separator: ",")])
        }
    }

    /// Made-up words and pictures, for showing the page without an account.
    func sample(_ app: StoreApp) {
        version = app.latest.first { $0.editable } ?? app.latest.first; infoOpen = true; language = "en-US"
        var w = ListingWords(); w.name = app.name; w.subtitle = "Tide times for your harbour"; w.promo = "Now with a widget for the next high tide."
        w.about = "See when the tide turns, wherever you keep your boat.\n\nPick a harbour and the day is one curve: high, low and the light in between. Works with no signal once a harbour is saved."
        w.news = "A widget for the next high tide, and faster search."; w.keywords = "tides,sailing,boat,harbour,surf,fishing,moon"; w.support = "https://example.com/help"; w.marketing = "https://example.com"; w.privacy = "https://example.com/privacy"
        saved = ["en-US": w, "fr-FR": w]; words = saved
        had = ["en-US": [ShotRow(type: "IPHONE_67", set: "a", shots: (1...5).map { Shot(id: "p\($0)", name: "\($0).png") }), ShotRow(type: "IPAD_PRO_3GEN_129", set: "b", shots: (1...3).map { Shot(id: "i\($0)", name: "\($0).png") })]]; rows = had
        words["en-US"]?.subtitle = "Tides for every harbour"
    }
}
