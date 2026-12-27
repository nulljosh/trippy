import Foundation

/// What RevenueCat gives an app that was allowed in: a pass for eight hours, and a second one that gets the next pair. Each works once, so the newest pair is always the one kept.
struct CatPass: Codable, Equatable, Sendable {
    var access, refresh, client: String, until: Date

    var text: String { String(decoding: (try? JSONEncoder().encode(self)) ?? Data(), as: UTF8.self) }
    init?(_ s: String) { guard let p = try? JSONDecoder().decode(CatPass.self, from: Data(s.utf8)) else { return nil }; self = p }
    init(access: String, refresh: String, client: String, until: Date) { self.access = access; self.refresh = refresh; self.client = client; self.until = until }

    struct Answer: Decodable { let access_token, refresh_token: String; let expires_in: Double }
    struct Refusal: Decodable { let error: String?; let error_description: String? }

    static func ask(_ form: [String: String]) async throws -> CatPass {
        var r = URLRequest(url: URL(string: "https://api.revenuecat.com/oauth2/token")!, timeoutInterval: 30)
        r.httpMethod = "POST"; r.httpBody = Data(Stripe.form(form).utf8)
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let (d, res) = try await URLSession.shared.data(for: r)
        guard (res as? HTTPURLResponse)?.statusCode == 200, let a = try? JSONDecoder().decode(Answer.self, from: d) else {
            let no = try? JSONDecoder().decode(Refusal.self, from: d)
            throw Trouble(no?.error == "invalid_grant" ? "RevenueCat ended the connection. Connect it again below." : "RevenueCat: " + (no?.error_description ?? no?.error ?? "no answer"), stops: no?.error == "invalid_grant")
        }
        return CatPass(access: a.access_token, refresh: a.refresh_token, client: form["client_id"] ?? "", until: Date().addingTimeInterval(a.expires_in))
    }

    /// What to send: a pasted key as it is, or a pass that still works. A new pair is saved before it is used.
    static func current(_ jar: TokenStore, now: Date = Date()) async throws -> String? {
        guard let s = jar.read(), !s.isEmpty else { return nil }
        guard let p = CatPass(s) else { return s }
        if p.until > now.addingTimeInterval(120) { return p.access }
        let new = try await ask(["grant_type": "refresh_token", "refresh_token": p.refresh, "client_id": p.client])
        jar.write(new.text)
        return new.access
    }
}
