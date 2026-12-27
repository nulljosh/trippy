#if os(macOS)
import Foundation

/// What a model's own tool says about itself: is it here, which version, and who is signed in.
public struct About: Equatable, Sendable {
    public var version: String?, account: String?, plan: String?, signedIn: Bool?, at: Date
    public init(version: String? = nil, account: String? = nil, plan: String? = nil, signedIn: Bool? = nil, at: Date = Date()) {
        self.version = version; self.account = account; self.plan = plan; self.signedIn = signedIn; self.at = at
    }
    public static let sample = About(version: "2.1.358", account: "you@example.com", plan: "Pro", signedIn: true)

    /// Asks the tool. Nothing here is saved or sent anywhere.
    public static func read(_ kind: EngineKind) async -> About {
        guard kind != .ollama, Shell.find(kind.rawValue) != nil else { return About() }
        async let v = Shell.run(kind.rawValue, ["--version"], timeout: 20)
        async let s = Shell.run(kind.rawValue, kind == .claude ? ["auth", "status"] : ["login", "status"], timeout: 20)
        let version = (try? await v).flatMap { number($0.out) }, said = try? await s
        var a = kind == .claude ? claude(said?.out ?? "") : codex(said.map { $0.out + $0.err } ?? "")
        a.version = version
        return a
    }

    /// The first thing in the line that looks like a version.
    static func number(_ s: String) -> String? { s.split(whereSeparator: \.isWhitespace).first { $0.first?.isNumber == true && $0.contains(".") }.map(String.init) }

    static func claude(_ out: String) -> About {
        guard let d = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else { return About() }
        return About(account: d["email"] as? String, plan: (d["subscriptionType"] as? String)?.capitalized, signedIn: d["loggedIn"] as? Bool)
    }
    /// Codex says one line: "Logged in using ChatGPT" or "Not logged in".
    static func codex(_ out: String) -> About {
        if out.localizedCaseInsensitiveContains("not logged in") { return About(signedIn: false) }
        guard let r = out.range(of: "Logged in using ") else { return About() }
        let how = out[r.upperBound...].prefix { $0 != "\n" }
        return About(account: how.hasPrefix("an API key") ? "API key" : String(how), signedIn: true)
    }
}
#endif
