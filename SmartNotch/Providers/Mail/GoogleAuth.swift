import AppKit
import CryptoKit
import Network
import Security

/// Google sign-in for a desktop app: OAuth 2.0 with PKCE and a loopback redirect. The browser
/// does the sign-in; a one-shot listener on 127.0.0.1 catches the code; the refresh token lives
/// in the login keychain. The app ships no Google credentials: the user creates a "Desktop app"
/// OAuth client in Google Cloud and pastes its ID (and secret) into Settings.
@MainActor
final class GoogleAuth {
    static let scope = "https://www.googleapis.com/auth/gmail.modify"
    static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!

    struct Client: Equatable { var id: String; var secret: String }

    enum AuthError: Error, Equatable, CustomStringConvertible {
        case notConfigured, cancelled, signedOut
        case failed(String)
        var description: String {
            switch self {
            case .notConfigured: return "Add your Google OAuth client in Settings"
            case .cancelled: return "Sign-in was cancelled"
            case .signedOut: return "Signed out"
            case .failed(let m): return m
            }
        }
    }

    var client: Client?
    private var accessToken: String?
    private var expiry = Date.distantPast
    private var pendingSignIn: LoopbackReceiver?

    var hasRefreshToken: Bool { Keychain.read(Keychain.refreshToken) != nil }

    // MARK: Sign in

    func signIn() async throws {
        guard let client, !client.id.isEmpty else { throw AuthError.notConfigured }
        pendingSignIn?.cancel()
        let verifier = PKCE.verifier()
        let state = PKCE.verifier().prefix(24)
        let receiver = LoopbackReceiver()
        pendingSignIn = receiver
        defer { pendingSignIn = nil }
        let port = try await receiver.start()
        let redirect = "http://127.0.0.1:\(port)"

        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            .init(name: "client_id", value: client.id), .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"), .init(name: "scope", value: Self.scope),
            .init(name: "code_challenge", value: PKCE.challenge(verifier)), .init(name: "code_challenge_method", value: "S256"),
            .init(name: "access_type", value: "offline"), .init(name: "prompt", value: "consent"),
            .init(name: "state", value: String(state)),
        ]
        NSWorkspace.shared.open(c.url!)

        let params = try await receiver.waitForRedirect(timeout: 300)
        guard params["state"] == String(state) else { throw AuthError.failed("Sign-in response didn't match; try again") }
        if let err = params["error"] { throw err == "access_denied" ? AuthError.cancelled : AuthError.failed(err) }
        guard let code = params["code"] else { throw AuthError.failed("Google returned no code") }

        let json = try await postToken([
            "code": code, "client_id": client.id, "client_secret": client.secret,
            "redirect_uri": redirect, "grant_type": "authorization_code", "code_verifier": verifier,
        ])
        guard let refresh = json["refresh_token"] as? String else { throw AuthError.failed("Google returned no refresh token") }
        Keychain.write(refresh, for: Keychain.refreshToken)
        take(json)
    }

    func cancelSignIn() { pendingSignIn?.cancel() }

    func signOut() {
        if let t = Keychain.read(Keychain.refreshToken) {
            var r = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
            r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.httpBody = Self.form(["token": t])
            URLSession.shared.dataTask(with: r).resume()
        }
        Keychain.delete(Keychain.refreshToken)
        accessToken = nil
        expiry = .distantPast
    }

    // MARK: Tokens

    /// A valid access token, refreshed when it is about to expire.
    func token(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh, let t = accessToken, expiry.timeIntervalSinceNow > 60 { return t }
        guard let client, !client.id.isEmpty else { throw AuthError.notConfigured }
        guard let refresh = Keychain.read(Keychain.refreshToken) else { throw AuthError.signedOut }
        do {
            let json = try await postToken(["refresh_token": refresh, "client_id": client.id,
                                            "client_secret": client.secret, "grant_type": "refresh_token"])
            take(json)
            guard let t = accessToken else { throw AuthError.failed("No access token") }
            return t
        } catch AuthError.failed(let m) where m.contains("invalid_grant") {
            // Revoked, expired (unverified apps' tokens last 7 days) or the client changed.
            Keychain.delete(Keychain.refreshToken)
            throw AuthError.signedOut
        }
    }

    private func take(_ json: [String: Any]) {
        accessToken = json["access_token"] as? String
        expiry = Date().addingTimeInterval((json["expires_in"] as? Double) ?? 3000)
    }

    private func postToken(_ fields: [String: String]) async throws -> [String: Any] {
        var r = URLRequest(url: Self.tokenURL)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Self.form(fields.filter { !$0.value.isEmpty })
        let (data, response) = try await URLSession.shared.data(for: r)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            let e = json["error"] as? String ?? "token request failed"
            let d = json["error_description"] as? String
            throw AuthError.failed([e, d].compactMap { $0 }.joined(separator: ": "))
        }
        return json
    }

    static func form(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").utf8)
    }
}

enum PKCE {
    static func verifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64url(Data(bytes))
    }
    static func challenge(_ verifier: String) -> String { base64url(Data(SHA256.hash(data: Data(verifier.utf8)))) }
    static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Listens once on 127.0.0.1 for the browser's redirect, answers with a short page, and hands
/// back the query parameters.
final class LoopbackReceiver: @unchecked Sendable {
    private var listener: NWListener?
    private var continuation: CheckedContinuation<[String: String], Error>?
    private let queue = DispatchQueue(label: "smartnotch.oauth.loopback")
    private let lock = NSLock()

    func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let l = try NWListener(using: params)
        listener = l
        return try await withCheckedThrowingContinuation { cont in
            let once = Once()
            l.stateUpdateHandler = { state in
                switch state {
                case .ready: once.run { cont.resume(returning: l.port?.rawValue ?? 0) }
                case .failed(let e): once.run { cont.resume(throwing: e) }
                case .cancelled: once.run { cont.resume(throwing: GoogleAuth.AuthError.cancelled) }
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
            l.start(queue: queue)
        }
    }

    func waitForRedirect(timeout: TimeInterval) async throws -> [String: String] {
        try await withCheckedThrowingContinuation { cont in
            lock.lock(); continuation = cont; lock.unlock()
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.finish(.failure(GoogleAuth.AuthError.cancelled)) }
        }
    }

    func cancel() { finish(.failure(GoogleAuth.AuthError.cancelled)) }

    private func finish(_ result: Result<[String: String], Error>) {
        lock.lock(); let c = continuation; continuation = nil; lock.unlock()
        listener?.cancel(); listener = nil
        c?.resume(with: result)
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, _, _ in
            let request = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            guard let params = Self.queryParameters(fromRequest: request) else {
                conn.send(content: Self.response(status: "404 Not Found", body: ""), completion: .contentProcessed { _ in conn.cancel() })
                return
            }
            let ok = params["code"] != nil
            let page = """
            <!doctype html><meta charset="utf-8"><title>SmartNotch</title>
            <body style="font:16px -apple-system;display:grid;place-items:center;height:90vh;color:#222">
            <div style="text-align:center"><h2>\(ok ? "You're signed in" : "Sign-in didn't finish")</h2>
            <p>\(ok ? "Gmail now shows up in your notch. You can close this tab." : "Go back to SmartNotch and try again.")</p></div>
            """
            conn.send(content: Self.response(status: "200 OK", body: page), completion: .contentProcessed { _ in
                conn.cancel()
                self?.finish(.success(params))
            })
        }
    }

    /// Parameters from "GET /?code=…&state=… HTTP/1.1"; nil for anything else (e.g. /favicon.ico).
    static func queryParameters(fromRequest request: String) -> [String: String]? {
        guard let line = request.split(separator: "\r\n").first ?? request.split(separator: "\n").first else { return nil }
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET", let c = URLComponents(string: String(parts[1])),
              c.path == "/" || c.path.isEmpty, let items = c.queryItems, !items.isEmpty else { return nil }
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }

    private static func response(status: String, body: String) -> Data {
        let b = Data(body.utf8)
        return Data("HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(b.count)\r\nConnection: close\r\n\r\n".utf8) + b
    }
}

private final class Once: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func run(_ body: () -> Void) {
        lock.lock(); let first = !done; done = true; lock.unlock()
        if first { body() }
    }
}

/// Minimal generic-password keychain storage for the Google tokens and client secret.
enum Keychain {
    static let service = "dev.smartnotch.gmail"
    static let refreshToken = "refresh-token"
    static let clientSecret = "client-secret"

    static func read(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func write(_ value: String, for account: String) {
        delete(account)
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecValueData as String: Data(value.utf8),
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func delete(_ account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }
}
