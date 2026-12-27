#if os(macOS)
import AppKit
import CryptoKit
import Network

/// RevenueCat in the browser, where the person is already signed in: they press Allow and come back here. Nothing to copy.
/// Trippy asks to read projects and their numbers, and nothing else. What it is given lives in the Keychain as `CatPass`.
enum CatSignIn {
    static let client = "https://trippy.jaybulb.com/oauth/client.json", port: UInt16 = 48127
    static let back = "http://127.0.0.1:\(port)/revenuecat"
    static let scope = "project_configuration:projects:read project_configuration:apps:read charts_metrics:overview:read"

    static func random() -> String { url64(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })) }
    static func url64(_ d: Data) -> String { d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }

    static func page(client: String, state: String, proof: String) -> URL {
        var c = URLComponents(string: "https://api.revenuecat.com/oauth2/authorize")!
        c.queryItems = [.init(name: "client_id", value: client), .init(name: "response_type", value: "code"), .init(name: "redirect_uri", value: back), .init(name: "scope", value: scope),
                        .init(name: "state", value: state), .init(name: "code_challenge", value: url64(Data(SHA256.hash(data: Data(proof.utf8))))), .init(name: "code_challenge_method", value: "S256")]
        return c.url!
    }

    /// The code in the first line the browser sends, nil when this is some other request, or the reason it was refused.
    static func code(_ request: String, state: String, from who: String = "RevenueCat") throws -> String? {
        let first = request.prefix { $0 != "\r" && $0 != "\n" }.split(separator: " ")
        guard first.count >= 2, first[0] == "GET", let c = URLComponents(string: "http://127.0.0.1" + first[1]), c.path == "/" + who.lowercased().replacingOccurrences(of: " ", with: "") else { return nil }
        func q(_ n: String) -> String? { c.queryItems?.first { $0.name == n }?.value }
        guard q("state") == state else { return nil }   // not the answer to what we asked
        if let code = q("code") { return code }
        throw Trouble(q("error") == "access_denied" ? "\(who) was not allowed, so nothing changed." : "\(who): " + (q("error_description") ?? q("error") ?? "no answer"))
    }

    static func go() async throws -> CatPass {
        // RevenueCat reads this page to learn who is asking. Without it, it only shows an error in the browser.
        guard let (d, r) = try? await URLSession.shared.data(from: URL(string: client)!), (r as? HTTPURLResponse)?.statusCode == 200, String(decoding: d, as: UTF8.self).contains(back) else { throw Trouble("RevenueCat's sign-in is not ready yet. Use a key for now.") }
        let state = random(), proof = random()
        let door = try Door(state: state)
        defer { door.close() }
        await MainActor.run { _ = NSWorkspace.shared.open(page(client: client, state: state, proof: proof)) }
        let code = try await door.wait(1800)
        return try await CatPass.ask(["grant_type": "authorization_code", "code": code, "client_id": client, "redirect_uri": back, "code_verifier": proof])
    }

    /// Listens on this Mac only, for the one answer.
    final class Door: @unchecked Sendable {
        private let ear: NWListener, line = DispatchQueue(label: "signin"), state: String, who: String
        private var answer: Result<String, Error>?, waiting: CheckedContinuation<String, Error>?

        init(state: String, from who: String = "RevenueCat") throws {
            self.state = state; self.who = who
            let p = NWParameters.tcp; p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .init(rawValue: port)!); p.allowLocalEndpointReuse = true
            ear = try NWListener(using: p)
            ear.newConnectionHandler = { [weak self] c in self?.hear(c) }
            ear.stateUpdateHandler = { [weak self] s in if case .failed = s { self?.done(.failure(Trouble("Trippy could not listen for \(who)'s answer. Try again."))) } }
            ear.start(queue: line)
        }
        private func hear(_ c: NWConnection) {
            c.start(queue: line)
            c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] d, _, _, _ in
                guard let self else { return c.cancel() }
                let r = Result { try CatSignIn.code(String(decoding: d ?? Data(), as: UTF8.self), state: self.state, from: self.who) }
                var said = "Not found", status = "404 Not Found"
                switch r {
                case .success(let code?): said = "\(self.who) is connected. You can close this and go back to Trippy."; status = "200 OK"; self.done(.success(code))
                case .success(nil): break
                case .failure(let e): said = "Nothing changed. You can close this and go back to Trippy."; status = "200 OK"; self.done(.failure(e))
                }
                let body = "<!doctype html><meta charset=utf-8><title>Trippy</title><p style=\"font:17px -apple-system;margin:20vh auto;max-width:24em;text-align:center\">\(said)</p>"
                c.send(content: Data("HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8), completion: .contentProcessed { _ in c.cancel() })
            }
        }
        private func done(_ r: Result<String, Error>) { guard answer == nil else { return }; answer = r; waiting?.resume(with: r); waiting = nil }
        func wait(_ seconds: Double) async throws -> String {
            line.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.done(.failure(Trouble("\(self?.who ?? "It") was not answered in time. Try again."))) }
            return try await withCheckedThrowingContinuation { c in line.async { if let a = self.answer { c.resume(with: a) } else { self.waiting = c } } }
        }
        func close() { ear.cancel() }
    }
}
/// How a sign-in asked for from the command line went. Never what was given.
func say(_ who: String, _ ok: Bool, _ trouble: String?) { FileHandle.standardError.write(Data("\(who): \(ok ? "connected" : trouble ?? "not connected")\n".utf8)) }

/// Product Hunt the same way. It only returns to a secure address, so a page on Trippy's site hands the answer to this Mac.
enum HuntSignIn {
    static let client = "-mAH37becanEskRAZof5_sC0Q9X-LED3N3EYFq81BhM"   // Trippy's public name there; this kind of app has no secret
    static let back = "https://trippy.jaybulb.com/oauth/producthunt"

    static func page(state: String, proof: String) -> URL {
        var c = URLComponents(string: "https://api.producthunt.com/v2/oauth/authorize")!
        c.queryItems = [.init(name: "client_id", value: client), .init(name: "redirect_uri", value: back), .init(name: "response_type", value: "code"), .init(name: "scope", value: "public private"),
                        .init(name: "state", value: state), .init(name: "code_challenge", value: CatSignIn.url64(Data(SHA256.hash(data: Data(proof.utf8))))), .init(name: "code_challenge_method", value: "S256")]
        return c.url!
    }

    static func go() async throws -> String {
        let state = CatSignIn.random(), proof = CatSignIn.random()
        let door = try CatSignIn.Door(state: state, from: "Product Hunt")
        defer { door.close() }
        await MainActor.run { _ = NSWorkspace.shared.open(page(state: state, proof: proof)) }
        let code = try await door.wait(1800)
        var r = URLRequest(url: URL(string: "https://api.producthunt.com/v2/oauth/token")!, timeoutInterval: 30)
        r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["client_id": client, "redirect_uri": back, "code": code, "grant_type": "authorization_code", "code_verifier": proof])
        let (d, _) = try await URLSession.shared.data(for: r)
        struct A: Decodable { let access_token, error_description: String? }
        let a = try? JSONDecoder().decode(A.self, from: d)
        guard let t = a?.access_token else { throw Trouble("Product Hunt: " + (a?.error_description ?? "no answer")) }
        return t
    }
}
#endif
