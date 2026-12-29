import Foundation
import Security
import SwiftUI

/// Where the sign-in is kept between launches.
public protocol TokenStore {
    func read() -> String?
    @discardableResult func write(_ v: String) -> Bool   // an empty string forgets it
}

public struct KeychainStore: TokenStore {
    let account: String
    public init(_ account: String = "github") { self.account = account }
    var q: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "Tripwire", kSecAttrAccount: account] }
    public func read() -> String? {
        var out: CFTypeRef?
        guard SecItemCopyMatching(q.merging([kSecReturnData: true]) { $1 } as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(decoding: d, as: UTF8.self)
    }
    @discardableResult public func write(_ v: String) -> Bool {
        SecItemDelete(q as CFDictionary)
        if v.isEmpty { return true }
        var new = q; new[kSecValueData] = Data(v.utf8)
        #if os(iOS)
        new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #endif
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
}

public enum Session: Sendable { case checking, out, offline, signedIn }

// MARK: - the short code you type on github.com

/// GitHub's device sign-in: show a short code, the person types it on github.com, and GitHub hands over a token.
public struct DeviceLogin: Sendable {
    /// The "Trippy" OAuth app on GitHub. A client id is public, and there is no secret in the app.
    public static let clientID = "Ov23libXcforctt66Lww"

    public struct Code: Decodable, Sendable, Equatable {
        public let deviceCode: String, userCode: String, verificationUri: URL, expiresIn: Int, interval: Int?
    }
    struct Reply: Decodable { let accessToken: String?; let error: String?; let interval: Int? }

    let id: String
    let pause: @Sendable (Double) async throws -> Void
    public init(id: String = DeviceLogin.clientID, pause: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1e9)) }) { self.id = id; self.pause = pause }
    public var ready: Bool { !id.isEmpty }

    func post(_ path: String, _ body: [String: String]) async throws -> (Int, Data) {
        var r = URLRequest(url: URL(string: "https://github.com" + path)!, timeoutInterval: 30)
        r.httpMethod = "POST"; r.cachePolicy = .reloadIgnoringLocalCacheData
        r.setValue("application/json", forHTTPHeaderField: "Accept"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, res) = try await URLSession.shared.data(for: r)
        return ((res as? HTTPURLResponse)?.statusCode ?? 0, d)
    }

    public func start() async throws -> Code {
        let status: Int, d: Data
        do { (status, d) = try await post("/login/device/code", ["client_id": id, "scope": "repo workflow"]) }
        catch let e as URLError where e.code != .cancelled { throw Trouble(GitHub.offline) }
        guard status == 200, let c = try? GitHub.decoder.decode(Code.self, from: d) else { throw Trouble("GitHub could not start the sign-in. Try again, or use a token.") }
        // This page is opened for the person, so it can only ever be GitHub's.
        guard c.verificationUri.scheme == "https", c.verificationUri.host == "github.com" else { throw Trouble("GitHub sent back a page that is not GitHub's, so the sign-in was stopped.") }
        return c
    }

    /// Asks GitHub, no faster than it allows, until the person has typed the code, said no, or let it run out.
    public func wait(for c: Code) async throws -> String {
        var gap = Double(max(c.interval ?? 5, 1)), left = Double(c.expiresIn)
        while left > 0 {
            try await pause(gap); left -= gap
            try Task.checkCancellation()
            let status: Int, d: Data
            do { (status, d) = try await post("/login/oauth/access_token", ["client_id": id, "device_code": c.deviceCode, "grant_type": "urn:ietf:params:oauth:grant-type:device_code"]) }
            catch let e as URLError where e.code != .cancelled { continue }  // the phone changed networks while they were in the browser
            if status >= 500 { continue }
            let r = try? GitHub.decoder.decode(Reply.self, from: d)
            if let t = r?.accessToken, !t.isEmpty { return t }
            switch r?.error {
            case "authorization_pending": continue
            case "slow_down": gap = max(gap + 5, Double(r?.interval ?? 0))
            case "access_denied": throw Trouble("You said no on GitHub, so nothing was signed in.")
            case "expired_token": throw Trouble(Self.late)
            default: throw Trouble("GitHub could not finish the sign-in. Try again, or use a token.")
            }
        }
        throw Trouble(Self.late)
    }
    static let late = "That code ran out. Press Sign In for a new one."
}

// MARK: - tokens

extension GitHub {
    static let offline = "GitHub did not answer. Check your internet connection and try again."
    public static let newToken = URL(string: "https://github.com/settings/tokens/new?scopes=repo,workflow&description=Trippy")!

    /// Tidies what someone pasted, and catches a password or half a token before it goes anywhere.
    public static func clean(_ pasted: String) throws -> String {
        var t = pasted.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`").union(.whitespacesAndNewlines))
        for p in ["bearer ", "token "] where t.lowercased().hasPrefix(p) { t = t.dropFirst(p.count).trimmingCharacters(in: .whitespaces) }
        if t.isEmpty { throw Trouble("Paste your GitHub token first.") }
        guard t.wholeMatch(of: /gh[opu]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,}|[0-9a-f]{40}/) != nil else {
            throw Trouble("That does not look like a whole GitHub token. They start with ghp_ or github_pat_.")
        }
        return t
    }

    /// Who the token belongs to, and what it may do when GitHub says (older tokens do, fine-grained ones do not).
    func who() async throws -> (User, scopes: Set<String>?) {
        let (d, res) = try await send("GET", "/user")
        let listed = res.value(forHTTPHeaderField: "X-OAuth-Scopes").map { Set($0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }) }
        let lists = ["ghp_", "gho_"].contains { token.hasPrefix($0) } || token.count == 40
        return (try Self.decoder.decode(User.self, from: d), lists ? listed : nil)
    }
}

// MARK: - signing in and out

extension Board {
    static let signedOutMark = "signed-out"
    static func unusable(_ e: Error) -> Bool { (e as? Trouble)?.status == 401 }

    /// Checks the token with GitHub before anything on screen changes. `quiet` is the try nobody asked for: it steps aside when
    /// someone signed in, or began to, while GitHub was answering.
    public func signIn(_ raw: String, quiet: Bool = false) async throws {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let g = GitHub(token: t)
        let (user, scopes) = try await g.who()
        if let scopes, !scopes.contains("repo") {
            throw Trouble("That token cannot open pull requests on your repos. Make a new one with the repo box ticked.", status: 401)
        }
        try Task.checkCancellation()
        if quiet, session != .out || signing > 0 { return }
        if let last = me?.id ?? lastID, last != user.id { clear() }
        me = user; github = g; token = t; session = .signedIn; signInNote = nil; trouble = nil; stayOut = false
    }

    /// At launch: the saved sign-in, then the GitHub command line tool's. A refused sign-in is forgotten. One that could not be checked is kept.
    /// The tool is asked twice, because a Mac that has only just started can be too busy to answer the first time.
    public func connect() async {
        guard let tokens, github == nil, !connecting else { return }
        connecting = true; defer { connecting = false }
        session = .checking; trouble = nil
        var why: String?
        let saved = tokens.read()
        if saved == Self.signedOutMark { clear(); me = nil; session = .out; stayOut = true; return }  // signing out sticks, even with the command line tool signed in
        if let saved, !saved.isEmpty {
            do { try await signIn(saved); return } catch {
                guard Self.unusable(error) else { session = .offline; trouble = error.localizedDescription; return }
                tokens.write(""); why = error.localizedDescription
            }
        }
        var t = await cli?()
        if t == nil { t = await cli?() }
        if let t {
            do { try await signIn(t); return } catch {
                guard Self.unusable(error) else { session = .offline; trouble = error.localizedDescription; return }
                why = error.localizedDescription; refused = t
            }
        }
        lastID = me?.id ?? lastID; clear(keep: true); me = nil; session = .out; signInNote = why
    }

    /// Signed out, and nobody asked for that: the command line tool was too slow when the app opened, or its sign-in has run out since.
    /// It is asked again every minute. Nothing on screen changes until GitHub accepts what it hands over.
    func askAgain() async {
        guard let cli, tokens != nil, session == .out, !stayOut, !connecting, signing == 0 else { return }
        connecting = true; defer { connecting = false }
        guard let t = await cli(), !t.isEmpty, t != refused else { return }
        do { try await signIn(t, quiet: true) } catch { if Self.unusable(error) { refused = t } }
    }

    /// Signs in if that is still to do, then reads the issues again.
    public func refresh(all: Bool = false) async {
        if github == nil { await connect() }
        guard github != nil else { return }
        await load(all: all); await checkPulls()
    }

    public func signOut() {
        tokens?.write(Self.signedOutMark); stayOut = true   // it sticks for now even if the Keychain would not keep the mark
        leave(nil)
    }

    /// GitHub turned the token down in the middle of things: it was revoked, or it ran out.
    func leave(_ why: String?) {
        #if os(macOS)
        halt()
        #endif
        if why != nil { refused = token }
        github = nil; token = ""; lastID = me?.id ?? lastID; me = nil; clear(keep: why != nil); trouble = nil; session = .out; signInNote = why
    }
    /// `keep` is for a sign-in that failed by itself: the saved list and the history stay for when the same person is back.
    func clear(keep: Bool = false) {
        issues = []; pulls = [:]; logs = [:]; loadedAt = nil; readAll = nil; progress = ""
        builds = []; buildsAt = nil; buildsRead = false; everyRepo = []; redPulls = []; goingPulls = []; pullNotes = [:]; greening = false; greenNote = ""
        talliedAt = nil
        if keep { return }
        tallies = []; lastID = nil; streak = nil
        for f in [listFile, talliesFile, streakFile].compactMap({ $0 }) { try? FileManager.default.removeItem(at: f) }
    }
}

/// The state behind the sign-in screen, apart from the screen so it can be tested.
@MainActor public final class SignInFlow: ObservableObject {
    @Published public var code: DeviceLogin.Code?
    @Published public var busy = false
    @Published public var wrong: String?
    let login: DeviceLogin
    var task: Task<Void, Never>?
    public init(login: DeviceLogin = DeviceLogin()) { self.login = login }
    public var hasDevice: Bool { login.ready }

    public func device(_ board: Board, open: @escaping @MainActor (DeviceLogin.Code) -> Void) {
        run(board) { [self] in
            let c = try await login.start()
            code = c; open(c)
            try await finish(board, login.wait(for: c), save: true)
        }
    }
    public func paste(_ board: Board, _ text: String) { run(board) { [self] in try await finish(board, GitHub.clean(text), save: true) } }
    /// The command line tool's token is used but not kept: the tool looks after it.
    public func borrow(_ board: Board, _ token: String) { run(board) { [self] in try await finish(board, token, save: false) } }
    public func cancel() { task?.cancel(); task = nil; code = nil; busy = false }

    func finish(_ board: Board, _ token: String, save: Bool) async throws {
        try await board.signIn(token)
        let kept = board.tokens?.write(save ? token : "") ?? true
        Task { await board.refresh(); if !kept { board.trouble = "Signed in, but the Keychain would not keep it, so you will be asked again next time." } }
    }

    func run(_ board: Board, _ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; wrong = nil; board.signing += 1   // the board signs nobody in by itself while a person is at it
        task = Task {
            defer { board.signing -= 1 }
            do { try await work() } catch { if !Task.isCancelled { wrong = error.localizedDescription } }
            if !Task.isCancelled { busy = false; code = nil }
        }
    }
}

// MARK: - the screen

public struct SignInPage: View {
    @ObservedObject var board: Board
    @StateObject var flow: SignInFlow
    @State private var text = ""
    @State private var byToken = false
    @State private var tool: String?
    @Environment(\.openURL) private var openURL
    #if os(iOS)
    let tall: CGFloat = 48
    #else
    let tall: CGFloat = 36
    #endif
    var tour: (() -> Void)?   // shows the app with made-up issues
    @MainActor public init(board: Board, flow: SignInFlow? = nil, tour: (() -> Void)? = nil) { self.board = board; self.tour = tour; _flow = StateObject(wrappedValue: flow ?? SignInFlow()) }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                AppMark(72).padding(.bottom, 4)
                Text("Sign in to GitHub").font(.largeTitle.weight(.bold))
                Text("Trippy reads your open issues and opens pull requests as you.").font(.title3).foregroundColor(Look.sub)
                if let n = board.signInNote, flow.wrong == nil { Text(n).foregroundColor(Look.wait) }
                if let c = flow.code { waiting(c) } else { choices }
                if let w = flow.wrong { Label(w, systemImage: "exclamationmark.circle.fill").foregroundColor(Look.bad) }
                if let tour, flow.code == nil { Button("Look Around With Sample Issues", action: tour).buttonStyle(.plain).foregroundColor(Look.accent).frame(minHeight: 44).contentShape(Rectangle()) }
                Text("Your sign-in stays in this device's Keychain and only ever goes to GitHub.").font(.footnote).foregroundColor(Look.sub)
            }.fixedSize(horizontal: false, vertical: true).padding(24).padding(.top, 64).frame(maxWidth: 480, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(Look.bg).foregroundColor(Look.text).tint(Look.accent)
        .task { tool = await board.cli?() }
        .onDisappear { flow.cancel() }
    }

    @ViewBuilder var choices: some View {
        if let tool { Button("Use My gh Sign-In") { flow.borrow(board, tool) }.buttonStyle(MainButton(height: tall)).disabled(flow.busy) }
        if flow.hasDevice {
            if tool == nil { Button("Sign In with GitHub") { go() }.buttonStyle(MainButton(height: tall)).disabled(flow.busy) }
            else { Button("Sign In with GitHub") { go() }.buttonStyle(QuietButton(height: tall)).disabled(flow.busy) }
            Button(byToken ? "Hide" : "Use a token instead") { byToken.toggle() }.buttonStyle(.plain).foregroundColor(Look.accent).frame(minHeight: 28)
        }
        if byToken || !flow.hasDevice { token }
    }

    @ViewBuilder var token: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("1. Make a token").font(.headline)
            Text("GitHub opens with the right boxes ticked. Scroll down, press Generate token, and copy it.").foregroundColor(Look.sub)
            Button("Make a Token on GitHub") { openURL(GitHub.newToken) }.buttonStyle(QuietButton(height: tall))
        }.padding(.top, 8)
        VStack(alignment: .leading, spacing: 8) {
            Text("2. Paste it here").font(.headline)
            SecureField("ghp_...", text: $text).textFieldStyle(.plain).padding(.horizontal, 12).frame(minHeight: tall)
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Look.line))
                .onSubmit { flow.paste(board, text) }
                .onChange(of: text) { t in if (try? GitHub.clean(t)) != nil { flow.paste(board, t) } }  // a whole token needs no button press
            Button(flow.busy ? "Signing In" : "Sign In") { flow.paste(board, text) }.buttonStyle(MainButton(height: tall)).disabled(text.isEmpty || flow.busy)
        }.padding(.top, 8)
    }

    @ViewBuilder func waiting(_ c: DeviceLogin.Code) -> some View {
        Text(c.userCode).font(.system(size: 40, weight: .bold, design: .monospaced)).textSelection(.enabled)
            .padding(.vertical, 16).frame(maxWidth: .infinity).background(Look.surface, in: RoundedRectangle(cornerRadius: Look.corner, style: .continuous))
            .accessibilityLabel("Your code: " + c.userCode.map(String.init).joined(separator: " "))
        Text("The code is copied. Paste it on the GitHub page that just opened, and this screen moves on by itself.").foregroundColor(Look.sub)
        HStack(spacing: 8) {
            Button("Open the Page Again") { openURL(c.verificationUri) }.buttonStyle(QuietButton(height: tall))
            Button("Cancel") { flow.cancel() }.buttonStyle(QuietButton(height: tall))
            ProgressView().controlSize(.small)
        }
    }

    func go() {
        flow.device(board) { c in
            #if os(iOS)
            UIPasteboard.general.string = c.userCode
            #else
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(c.userCode, forType: .string)
            #endif
            openURL(c.verificationUri)
        }
    }
}
