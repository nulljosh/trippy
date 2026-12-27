import SwiftUI
import WebKit

/// App Store Connect as the person who signed in. They sign in on Apple's own page, shown in a web view, and every request is made from that page.
/// Trippy never sees the password or the code. The page's cookies are kept in the Keychain, so one sign-in lasts as long as Apple lets it.
@MainActor public final class AppleSession: NSObject, ObservableObject {
    public static let shared = AppleSession()
    public struct Person: Equatable, Sendable { public let name: String, email: String, team: String }
    @Published public private(set) var person: Person?
    @Published public private(set) var checked = false   // Apple has answered at least once
    static let site = URL(string: "https://appstoreconnect.apple.com")!
    let jar: TokenStore
    private var opened = false

    init(jar: TokenStore = KeychainStore("apple")) { self.jar = jar; super.init() }

    public private(set) lazy var web: WKWebView = {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()   // nothing is left on disk; the Keychain is the only copy
        #if os(macOS)
        c.applicationNameForUserAgent = "Version/17.4 Safari/605.1.15"
        #endif
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 520, height: 640), configuration: c)
        w.navigationDelegate = self; w.uiDelegate = self
        return w
    }()

    /// Someone signed in before, so it is worth asking Apple whether that still holds.
    public var known: Bool { !(jar.read() ?? "").isEmpty }

    public func open() async {
        guard !opened else { return }
        opened = true
        for c in Self.cookies(jar.read() ?? "") { await web.configuration.websiteDataStore.httpCookieStore.setCookie(c) }
        web.load(URLRequest(url: Self.site.appendingPathComponent("apps")))
    }

    /// Whose session this is, or nil when Apple wants a sign-in.
    @discardableResult public func check() async -> Bool {
        struct S: Decodable { struct U: Decodable { let fullName: String?; let emailAddress: String? }; struct P: Decodable { let name: String? }; let user: U?; let provider: P? }
        guard web.url?.host == Self.site.host, let r = try? await call("GET", "/olympus/v1/session", nil) else { return person != nil }
        checked = true
        guard r.status == 200, let s = try? JSONDecoder().decode(S.self, from: r.data), let u = s.user else { if [401, 403].contains(r.status) { person = nil }; return false }
        let p = Person(name: u.fullName ?? "", email: u.emailAddress ?? "", team: s.provider?.name ?? "")
        if person != p { person = p }
        await keep()
        return true
    }

    func keep() async {
        let all = await web.configuration.websiteDataStore.httpCookieStore.allCookies().filter { Self.apple($0.domain) }
        jar.write(Self.text(all))
    }

    public func signOut() {
        jar.write(""); person = nil; checked = false; opened = false
        let store = web.configuration.websiteDataStore
        Task { await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) }
    }

    // MARK: requests

    func call(_ method: String, _ path: String, _ body: String?) async throws -> (status: Int, data: Data) {
        let js = """
        const r = await fetch(path, { method, body: body || undefined, credentials: 'include',
          headers: { 'Accept': 'application/vnd.api+json, application/json', 'Content-Type': 'application/vnd.api+json', 'X-Csrf-Itc': '[asc-ui]' } });
        return { status: r.status, text: await r.text() };
        """
        let out = try await web.callAsyncJavaScript(js, arguments: ["method": method, "path": path, "body": body ?? ""], in: nil, contentWorld: .defaultClient)
        guard let o = out as? [String: Any], let s = o["status"] as? Int, let t = o["text"] as? String else { throw Trouble("App Store Connect did not answer.") }
        return (s, Data(t.utf8))
    }

    // MARK: cookies

    nonisolated static func apple(_ host: String) -> Bool { let h = host.hasPrefix(".") ? String(host.dropFirst()) : host; return h == "apple.com" || h.hasSuffix(".apple.com") }
    nonisolated static func text(_ all: [HTTPCookie]) -> String {
        let l = all.map { c in ["n": c.name, "v": c.value, "d": c.domain, "p": c.path, "s": c.isSecure ? "1" : "", "e": c.expiresDate.map { String($0.timeIntervalSince1970) } ?? ""] }
        return (try? JSONEncoder().encode(l)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    /// `mine` says whose cookies these are: a kept cookie for any other site is dropped. StripeSession keeps its own the same way.
    nonisolated static func cookies(_ s: String, now: Date = Date(), mine: (String) -> Bool = apple) -> [HTTPCookie] {
        let l = (try? JSONDecoder().decode([[String: String]].self, from: Data(s.utf8))) ?? []
        return l.compactMap { c in
            guard let d = c["d"], mine(d) else { return nil }
            var p: [HTTPCookiePropertyKey: Any] = [.name: c["n"] ?? "", .value: c["v"] ?? "", .domain: d, .path: c["p"] ?? "/"]
            if c["s"] == "1" { p[.secure] = "TRUE" }
            if let e = c["e"].flatMap(Double.init) { if e < now.timeIntervalSince1970 { return nil }; p[.expires] = Date(timeIntervalSince1970: e) }
            return HTTPCookie(properties: p)
        }
    }
}

extension AppleSession: WKNavigationDelegate, WKUIDelegate {
    /// Only Apple's pages open in here, so nobody can be sent to a look-alike.
    public func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = a.request.url else { return .cancel }
        if u.scheme == "about" || u.scheme == "blob" { return .allow }
        return u.scheme == "https" && Self.apple(u.host ?? "") ? .allow : .cancel
    }
    public func webView(_ w: WKWebView, didFinish n: WKNavigation!) { Task { await check() } }
    public func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url, u.scheme == "https" {
            #if os(macOS)
            NSWorkspace.shared.open(u)
            #else
            UIApplication.shared.open(u)
            #endif
        }
        return nil
    }
}

/// The signed-in page as a way to ask App Store Connect.
public struct AppleSignedIn: AppleLine {
    public let name = "your Apple account"
    let session: AppleSession
    init(_ s: AppleSession) { session = s }

    static func path(_ p: String, _ q: [(String, String)]) -> String {
        var c = URLComponents(); c.path = "/iris" + p; if !q.isEmpty { c.queryItems = q.map { URLQueryItem(name: $0.0, value: $0.1) } }
        return c.string ?? "/iris" + p
    }
    public func send(_ method: String, _ path: String, _ query: [(String, String)], _ body: Data?) async throws -> Data {
        let r = try await session.call(method, Self.path(path, query), body.map { String(decoding: $0, as: UTF8.self) })
        if r.status == 401 { await session.check(); throw Trouble("Your Apple sign-in ran out. Sign in again.", status: 401) }
        guard (200..<300).contains(r.status) else {
            struct E: Decodable { struct I: Decodable { let detail: String?; let title: String? }; let errors: [I]? }
            throw Trouble("App Store Connect: " + ((try? JSONDecoder().decode(E.self, from: r.data))?.errors?.first.flatMap { $0.detail ?? $0.title } ?? "error \(r.status)"), status: r.status)
        }
        return r.data
    }

    /// Apple's own page still lists the apps you removed. Ask for the rest, and leave out any that say so themselves.
    public func apps() async throws -> [StoreApp] {
        do { return try await apps([("filter[removed]", "false")]) } catch let t as Trouble where t.status == 400 { return try await apps([]) }
    }

    struct Doc: Decodable {
        struct Item: Decodable {
            struct A: Decodable {
                let state: String?; let platform: String?; let submittedDate: String?; let createdDate: String?; let lastMessageResponseDate: String?; let messageBody: String?
                let actorType: String?; let reasons: [Rejection.Show.Reason]?; let versionString: String?
            }
            struct R: Decodable { struct D: Decodable { let id: String }; let data: D?; init(from d: Decoder) throws { data = try? d.container(keyedBy: K.self).decode(D.self, forKey: .data) }; enum K: CodingKey { case data } }
            let id: String; let type: String; let attributes: A?; let relationships: [String: R]?
        }
        let data: [Item]; let included: [Item]?
    }
    func doc(_ path: String, _ q: [(String, String)]) async throws -> Doc { try JSONDecoder().decode(Doc.self, from: await send("GET", path, q, nil)) }

    public func rejection(_ app: String) async throws -> Rejection? {
        let subs = try await doc("/v1/reviewSubmissions", [("filter[app]", app), ("filter[state]", "UNRESOLVED_ISSUES"), ("include", "appStoreVersionForReview"), ("limit", "10")])
        guard let sub = subs.data.max(by: { ($0.attributes?.submittedDate ?? "") < ($1.attributes?.submittedDate ?? "") }) else { return nil }
        let threads = try await doc("/v1/resolutionCenterThreads", [("filter[reviewSubmission]", sub.id), ("include", "reviewSubmission")])
        guard let t = threads.data.max(by: { ($0.attributes?.lastMessageResponseDate ?? "") < ($1.attributes?.lastMessageResponseDate ?? "") }) else { return nil }
        let m = try await doc("/v1/resolutionCenterThreads/\(t.id)/resolutionCenterMessages", [("include", "fromActor")])
        let whys = try? await doc("/v1/reviewRejections", [("filter[resolutionCenterMessage.resolutionCenterThread]", t.id)])
        let all = m.data.sorted { ($0.attributes?.createdDate ?? "") > ($1.attributes?.createdDate ?? "") }
        func apple(_ i: Doc.Item) -> Bool { i.relationships?["fromActor"]?.data?.id == "APPLE" }
        guard let said = all.first(where: apple) ?? all.first else { return nil }
        var rules: [String] = []
        for r in (whys?.data ?? []).flatMap({ $0.attributes?.reasons ?? [] }) {
            let w = [r.reasonSection, r.reasonDescription].compactMap { $0 }.joined(separator: " "); if !w.isEmpty, !rules.contains(w) { rules.append(w) }
        }
        var no = Rejection(thread: t.id, version: subs.included?.first { $0.id == sub.relationships?["appStoreVersionForReview"]?.data?.id }?.attributes?.versionString ?? "", platform: sub.attributes?.platform ?? "",
                         rules: rules, said: Rejection.plain(said.attributes?.messageBody ?? ""), at: Rejection.dates.date(from: said.attributes?.createdDate ?? "") ?? .distantPast, answered: !apple(all[0]))
        no.add(all.prefix { !apple($0) }.map { ($0.attributes?.messageBody, $0.attributes?.createdDate) })
        return no
    }
}

// MARK: - the screen

#if os(macOS)
struct ApplePage: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { AppleSession.shared.web }
    func updateNSView(_ v: WKWebView, context: Context) {}
}
#else
struct ApplePage: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { AppleSession.shared.web }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
#endif

public struct AppleSignIn: View {
    @ObservedObject var session = AppleSession.shared
    let done: () -> Void
    public init(done: @escaping () -> Void) { self.done = done }
    public var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Sign in to App Store Connect").font(.title3.weight(.bold))
                    Text("This is Apple's own page. Trippy never sees your password.").font(.callout).foregroundColor(Look.sub).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button("Cancel", action: done).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
            }.padding(16)
            Rectangle().fill(Look.line).frame(height: 1)
            ApplePage()
        }
        .background(Look.bg).foregroundColor(Look.text)
        .task {
            await session.open()
            // Apple's page signs in without loading a new one, so it is asked now and then.
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 2_000_000_000); if await session.check(), session.person != nil { done(); return } }
        }
    }
}
