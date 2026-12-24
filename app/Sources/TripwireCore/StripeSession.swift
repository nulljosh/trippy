import Combine
import SwiftUI
import WebKit

/// Stripe as the person who signed in. They sign in on Stripe's own page, shown in a web view, and after that the same view is their dashboard.
/// Trippy never sees the password or the code, and asks for no key. The page's cookies are kept in the Keychain, so one sign-in lasts as long as Stripe lets it.
@MainActor public final class StripeSession: NSObject, ObservableObject {
    public static let shared = StripeSession()
    static let home = URL(string: "https://dashboard.stripe.com/")!
    /// The dashboard is showing, so Stripe has let this person in.
    @Published public private(set) var signedIn = false
    @Published public private(set) var loading = false
    /// Whose pages are showing, for the bar above them.
    @Published public private(set) var host = "dashboard.stripe.com"
    /// Someone signed in before, so the dashboard is one press away.
    @Published public private(set) var known: Bool
    /// Why a press did nothing, in a line under the bar.
    @Published public private(set) var note: String?
    let jar: TokenStore
    private var opened = false
    private var watch: AnyCancellable?

    init(jar: TokenStore = KeychainStore("stripe-web")) { self.jar = jar; known = !(jar.read() ?? "").isEmpty; super.init() }

    public private(set) lazy var web: WKWebView = {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()   // nothing is left on disk; the Keychain is the only copy
        #if os(macOS)
        c.applicationNameForUserAgent = "Version/17.4 Safari/605.1.15"
        #endif
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 700), configuration: c)
        w.navigationDelegate = self; w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        // Stripe moves between its pages without loading a new one, so the address is watched and not only the loads.
        watch = w.publisher(for: \.url).sink { [weak self] u in Task { @MainActor in self?.moved(to: u) } }
        return w
    }()

    public func open() async {
        guard !opened else { return }
        opened = true
        for c in Self.cookies(jar.read() ?? "") { await web.configuration.websiteDataStore.httpCookieStore.setCookie(c) }
        web.load(URLRequest(url: Self.home))
    }

    public func reload() { if web.url == nil { web.load(URLRequest(url: Self.home)) } else { web.reload() } }

    private func moved(to u: URL?) {
        guard let u else { return }
        if let h = u.host, host != h { host = h }
        let now = Self.inside(u)
        if now, note != nil { note = nil }
        if signedIn != now { signedIn = now }
        if now { Task { await keep() } }
    }

    func keep() async {
        let all = await web.configuration.websiteDataStore.httpCookieStore.allCookies().filter { Self.stripe($0.domain) }
        guard signedIn, !all.isEmpty else { return }
        jar.write(Self.text(all)); known = true
    }

    public func signOut() {
        jar.write(""); known = false; signedIn = false; opened = false
        let store = web.configuration.websiteDataStore
        web.loadHTMLString("", baseURL: nil)
        Task { await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) }
    }

    // MARK: whose page, and which side of the door

    nonisolated static func stripe(_ host: String) -> Bool { let h = (host.hasPrefix(".") ? String(host.dropFirst()) : host).lowercased(); return h == "stripe.com" || h.hasSuffix(".stripe.com") }

    /// Stripe's pages for people who are not in yet. Anything else on the dashboard's own address is the dashboard,
    /// but the bare address is neither: it only sends you on to the one or the other.
    nonisolated static func inside(_ u: URL) -> Bool {
        let outside: Set<String> = ["login", "register", "reset", "logout", "sso", "auth", "emails", "invites", "confirm_email", "onboarding", "two_factor", "verify", "challenge"]
        guard u.scheme == "https", u.host?.lowercased() == "dashboard.stripe.com" else { return false }
        guard let first = u.path.split(separator: "/").first?.lowercased() else { return false }
        return !outside.contains(first)
    }

    // MARK: cookies

    nonisolated static func text(_ all: [HTTPCookie]) -> String { AppleSession.text(all) }
    nonisolated static func cookies(_ s: String, now: Date = Date()) -> [HTTPCookie] { AppleSession.cookies(s, now: now, mine: stripe) }
}

extension StripeSession: WKNavigationDelegate, WKUIDelegate {
    /// Only Stripe's pages fill the view, so nobody can be sent to a look-alike. The small frames inside them (the "are you a person" check) are Stripe's choice.
    public func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = a.request.url else { return .cancel }
        if u.scheme == "about" || u.scheme == "blob" { return .allow }
        guard u.scheme == "https" else { return .cancel }
        if a.targetFrame?.isMainFrame == false { return .allow }
        if Self.stripe(u.host ?? "") { return .allow }
        // Google and company single sign-on leave Stripe, and Google refuses to run inside an app.
        note = "That way of signing in only works in a browser. Use your email and password here."
        return .cancel
    }
    public func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { loading = true }
    public func webView(_ w: WKWebView, didFinish n: WKNavigation!) { loading = false; moved(to: w.url) }
    public func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { loading = false }
    public func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { loading = false }
    /// A link that wants its own window: Stripe's stay here, anything else goes to the browser.
    public func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let u = a.request.url, u.scheme == "https" else { return nil }
        if Self.stripe(u.host ?? "") { w.load(URLRequest(url: u)); return nil }
        #if os(macOS)
        NSWorkspace.shared.open(u)
        #else
        UIApplication.shared.open(u)
        #endif
        return nil
    }
}

// MARK: - the screen

#if os(macOS)
struct StripeWeb: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { StripeSession.shared.web }
    func updateNSView(_ v: WKWebView, context: Context) {}
}
#else
struct StripeWeb: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { StripeSession.shared.web }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
#endif

/// Stripe inside Trippy: its sign-in page first, then the dashboard, with the address always in view.
public struct StripeDashboard: View {
    @ObservedObject var session = StripeSession.shared
    var under = false
    let done: () -> Void
    public init(under: Bool = false, done: @escaping () -> Void) { self.under = under; self.done = done }
    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: done) { Label("Money", systemImage: "chevron.left") }.buttonStyle(QuietButton(height: 28)).keyboardShortcut(.cancelAction)
                VStack(alignment: .leading, spacing: 1) {
                    Label(session.host, systemImage: "lock.fill").font(.callout.weight(.medium)).lineLimit(1)
                    Text(session.signedIn ? "Your Stripe dashboard." : session.note ?? "This is Stripe's own page. Trippy never sees your password.").font(.caption).foregroundColor(session.signedIn || session.note == nil ? Look.sub : Look.wait).lineLimit(2)
                }
                Spacer(minLength: 0)
                if session.loading { ProgressView().controlSize(.small).accessibilityLabel("Loading") }
                Button { session.reload() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(QuietButton(height: 28)).accessibilityLabel("Reload")
                if session.signedIn || session.known { Button("Sign Out") { session.signOut(); done() }.buttonStyle(QuietButton(height: 28)) }
            }.padding(.horizontal, 16).padding(.vertical, 10).padding(.top, under ? 20 : 0)
            Rectangle().fill(Look.line).frame(height: 1)
            StripeWeb()
        }
        .background(Look.bg).foregroundColor(Look.text)
        .task { await session.open() }
    }
}
