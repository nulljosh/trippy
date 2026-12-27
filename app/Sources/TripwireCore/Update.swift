#if os(macOS)
import Foundation
import Security

/// Trippy looks after itself: it finds the newest release, checks that the download is really Trippy, and puts it in place when you say so.
/// An old copy keeps old safety rules, so an update is worth asking about. It never installs one without a press.
@MainActor public final class Update: ObservableObject {
    public static let shared = Update()
    public struct Release: Equatable, Sendable { public let version: String, disk: URL }
    @Published public private(set) var ready: Release?   // newer than this copy
    @Published public private(set) var step: String?     // what it is doing now
    @Published public var trouble: String?
    private var lookedAt: Date?

    nonisolated static let team = "QMM486NPYC", bundle = "com.nulljosh.tripwire"
    nonisolated static let latest = URL(string: "https://api.github.com/repos/nulljosh/trippy/releases/latest")!
    public nonisolated static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    /// 2.10 is newer than 2.9, and anything that is not a plain number is never newer.
    nonisolated static func newer(_ a: String, than b: String) -> Bool {
        func parts(_ v: String) -> [Int]? { let p = v.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }; return p.isEmpty || p.contains(nil) ? nil : p.compactMap { $0 } }
        guard let x = parts(a), let y = parts(b) else { return false }
        for i in 0..<max(x.count, y.count) { let m = i < x.count ? x[i] : 0, n = i < y.count ? y[i] : 0; if m != n { return m > n } }
        return false
    }
    /// The disk image has to come from this project's own releases.
    nonisolated static func read(_ d: Data) -> Release? {
        struct R: Decodable { struct A: Decodable { let name: String, browser_download_url: URL }; let tag_name: String, draft: Bool?, prerelease: Bool?, assets: [A] }
        guard let r = try? JSONDecoder().decode(R.self, from: d), r.draft != true, r.prerelease != true, r.tag_name.hasPrefix("v"),
              let u = r.assets.first(where: { $0.name == "Trippy.dmg" })?.browser_download_url,
              u.absoluteString.hasPrefix("https://github.com/nulljosh/trippy/releases/download/\(r.tag_name)/") else { return nil }
        return Release(version: String(r.tag_name.dropFirst()), disk: u)
    }

    /// Asks GitHub, without a sign-in, at most every `age` seconds. Being offline is not worth a message unless someone pressed the button.
    public func look(olderThan age: TimeInterval = 0, asked: Bool = false) async {
        guard step == nil, Date().timeIntervalSince(lookedAt ?? .distantPast) >= age else { return }
        do {
            var q = URLRequest(url: Self.latest, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20); q.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (d, res) = try await URLSession.shared.data(for: q)
            guard (res as? HTTPURLResponse)?.statusCode == 200, let r = Self.read(d) else { throw Trouble("GitHub did not say what the newest version is.") }
            lookedAt = Date(); trouble = nil; ready = Self.newer(r.version, than: Self.version) ? r : nil
        } catch { if asked { trouble = error.localizedDescription } }
    }

    /// Downloads, checks and swaps the app. The old copy is only gone once the new one is in its place. Returns true when it is time to quit.
    public func install() async -> Bool {
        guard let r = ready, step == nil else { return false }
        trouble = nil; defer { step = nil }
        let app = Bundle.main.bundleURL, fm = FileManager.default
        do {
            guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/"), fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
                throw Trouble("Move Trippy to your Applications folder first, then try again.")
            }
            step = "Downloading \(r.version)"
            let (file, res) = try await URLSession.shared.download(from: r.disk)
            let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true); defer { try? fm.removeItem(at: work) }
            let disk = work.appendingPathComponent("Trippy.dmg"), mount = work.appendingPathComponent("disk"), new = work.appendingPathComponent("Trippy.app")
            try fm.moveItem(at: file, to: disk)
            guard (res as? HTTPURLResponse)?.statusCode == 200 else { throw Trouble("The download did not finish.") }
            step = "Checking \(r.version)"
            try fm.createDirectory(at: mount, withIntermediateDirectories: true)
            guard try await Shell.run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", mount.path, disk.path]).code == 0 else { throw Trouble("The download could not be opened.") }
            let copied = try? await Shell.run("/usr/bin/ditto", [mount.appendingPathComponent("Trippy.app").path, new.path])
            _ = try? await Shell.run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", mount.path])
            guard copied?.code == 0 else { throw Trouble("The download could not be opened.") }
            try await Self.check(new, is: r.version, over: Self.version)
            step = "Installing \(r.version)"
            _ = try fm.replaceItemAt(app, withItemAt: new)
            return true
        } catch { trouble = error.localizedDescription; return false }
    }

    /// Signed by the same team, for this app, approved by Apple, and the version it says it is. The copy is checked, not the disk, so nothing can change in between.
    nonisolated static func check(_ app: URL, is version: String, over old: String) async throws {
        try signed(app)
        guard try await Shell.run("/usr/sbin/spctl", ["-a", "-t", "exec", app.path]).code == 0 else { throw Trouble("Apple has not approved this download, so it was not installed.") }
        let plist = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")), says = plist?["CFBundleShortVersionString"] as? String ?? ""
        guard says == version, newer(says, than: old) else { throw Trouble("The download is version \(says.isEmpty ? "unknown" : says), not \(version), so it was not installed.") }
    }
    nonisolated static func signed(_ app: URL) throws {
        var code: SecStaticCode?, rule: SecRequirement?
        let text = "anchor apple generic and identifier \"\(bundle)\" and certificate leaf[subject.OU] = \"\(team)\""
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code, SecRequirementCreateWithString(text as CFString, [], &rule) == errSecSuccess, let rule,
              SecStaticCodeCheckValidity(code, flags, rule) == errSecSuccess else { throw Trouble("The download is not signed by Trippy's maker, so it was not installed.") }
    }

    /// Opens the app again once this copy has quit.
    public nonisolated static func reopen() {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; open \"$2\"", "sh", "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath]
        try? p.run()
    }
}
#endif
