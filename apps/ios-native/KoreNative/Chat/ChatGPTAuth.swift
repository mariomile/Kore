import AuthenticationServices
import CryptoKit
import Foundation
import Network
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Sign in with ChatGPT (packages/core/src/ai/chatgpt-sign-in.ts): the user's
/// Plus or Pro plan pays instead of an API key. OAuth authorization code with
/// PKCE against auth.openai.com, a `127.0.0.1` loopback redirect caught by a
/// listener inside the app, then bearer calls to the public Responses API.
/// Tokens live in the Keychain only, one JSON entry.
enum ChatGPTAuth {
    private static let authorizeURL = "https://auth.openai.com/api/accounts/authorize"
    private static let tokenURL = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!
    private static let revokeURL = URL(string: "https://auth.openai.com/api/accounts/oauth/revoke")!
    private static let modelsURL = URL(string: "https://api.openai.com/v1/models")!
    private static let resource = "https://api.openai.com/v1"
    private static let scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    private static let planScope = "chatgpt.tokens.use.direct"
    private static let registrationClientID = "dynamic_agent_client"
    private static let callbackPath = "/auth/callback"
    private static let preferredPort: UInt16 = 1455
    /// Refresh this long before expiry so a request never races the deadline.
    private static let refreshMargin: TimeInterval = 5 * 60
    private static let sessionAccount = "chatgpt-plan-session"
    private static let hostAccount = "chatgpt-plan-host-id"
    private static let clientAccount = "chatgpt-plan-client-id"

    struct Session: Codable {
        var clientID: String
        var accessToken: String
        var refreshToken: String
        var idToken: String
        var expiresAt: Date
        var scopes: [String]
        var email: String?

        init(clientID: String, accessToken: String, refreshToken: String, idToken: String,
             expiresAt: Date, scopes: [String], email: String?) {
            self.clientID = clientID
            self.accessToken = accessToken
            self.refreshToken = refreshToken
            self.idToken = idToken
            self.expiresAt = expiresAt
            self.scopes = scopes
            self.email = email
        }

        /// Also reads the session Kore (Tauri) keeps under the same name
        /// (`sessionSchema`, packages/core/src/ai/chatgpt-sign-in.ts:
        /// `clientId`, `expiresAtMs`), so moving to Native keeps the sign-in.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            accessToken = try c.decode(String.self, forKey: .accessToken)
            refreshToken = try c.decode(String.self, forKey: .refreshToken)
            idToken = try c.decode(String.self, forKey: .idToken)
            scopes = try c.decode([String].self, forKey: .scopes)
            email = try c.decodeIfPresent(String.self, forKey: .email)
            if let clientID = try c.decodeIfPresent(String.self, forKey: .clientID) {
                self.clientID = clientID
                expiresAt = try c.decode(Date.self, forKey: .expiresAt)
            } else {
                let tauri = try decoder.container(keyedBy: TauriKeys.self)
                clientID = try tauri.decode(String.self, forKey: .clientId)
                expiresAt = Date(timeIntervalSince1970: try tauri.decode(Double.self, forKey: .expiresAtMs) / 1000)
            }
        }

        private enum CodingKeys: String, CodingKey {
            case clientID, accessToken, refreshToken, idToken, expiresAt, scopes, email
        }

        private enum TauriKeys: String, CodingKey { case clientId, expiresAtMs }
    }

    struct SignInError: LocalizedError { let message: String; var errorDescription: String? { message } }

    static var session: Session? {
        Keychain.string(sessionAccount).flatMap { try? JSONDecoder().decode(Session.self, from: Data($0.utf8)) }
    }

    private static func store(_ session: Session?) {
        Keychain.setString(session.flatMap { try? String(data: JSONEncoder().encode($0), encoding: .utf8) }, sessionAccount)
    }

    // MARK: Pure pieces

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func randomToken() -> String {
        base64URL(Data((0..<32).map { _ in UInt8.random(in: 0...255) }))
    }

    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// The email in an ID token, for display only.
    static func displayEmail(_ idToken: String) -> String? {
        let parts = idToken.split(separator: ".")
        guard parts.count > 1 else { return nil }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload) else { return nil }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["email"] as? String
    }

    /// The authorize URL the sign-in page opens.
    static func authorizeRequest(clientID: String, hostID: String, redirect: String, state: String, nonce: String, verifier: String, firstSignIn: Bool) -> URL {
        var items = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "ext_agent_host_id", value: hostID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "resource", value: resource),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "nonce", value: nonce),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge(for: verifier)),
        ]
        if firstSignIn { items.append(URLQueryItem(name: "agent_name_hint", value: "Kore")) }
        var components = URLComponents(string: authorizeURL)!
        components.queryItems = items
        return components.url!
    }

    private static let deadGrants: Set<String> = ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused"]

    private struct TokenRefusal: Error { let code: String? }

    // MARK: Tokens

    private static func tokenRequest(_ fields: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = (fields.merging(["resource": resource]) { $1 }).map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let body else {
            throw TokenRefusal(code: body?["error"] as? String)
        }
        return body
    }

    private static func session(clientID: String, tokens: [String: Any], previous: Session?) -> Session? {
        guard let access = tokens["access_token"] as? String, let refresh = tokens["refresh_token"] as? String,
              let expires = tokens["expires_in"] as? Double else { return nil }
        let idToken = tokens["id_token"] as? String ?? previous?.idToken ?? ""
        let granted = (tokens["scope"] as? String)?.split(separator: " ").map(String.init) ?? previous?.scopes ?? []
        return Session(clientID: clientID, accessToken: access, refreshToken: refresh, idToken: idToken,
                       expiresAt: Date().addingTimeInterval(expires), scopes: granted, email: displayEmail(idToken) ?? previous?.email)
    }

    /// A refresh in flight, shared: refresh tokens rotate, so a second
    /// refresh with the same token would be refused as reused.
    private static var refreshing: Task<String?, Error>?

    /// A usable access token, refreshed when close to expiry; nil when signed
    /// out (also when OpenAI says the grant is gone for good).
    static func accessToken() async throws -> String? {
        guard let current = session else { return nil }
        if current.expiresAt.timeIntervalSinceNow > refreshMargin { return current.accessToken }
        let task = refreshing ?? Task { () -> String? in
            do {
                let tokens = try await tokenRequest(["grant_type": "refresh_token", "client_id": current.clientID, "refresh_token": current.refreshToken])
                guard let refreshed = session(clientID: current.clientID, tokens: tokens, previous: current) else { return nil }
                store(refreshed)
                return refreshed.accessToken
            } catch let refusal as TokenRefusal {
                // Only a grant OpenAI calls dead signs out; an outage keeps the session.
                if let code = refusal.code, deadGrants.contains(code) { store(nil); return nil }
                throw SignInError(message: "ChatGPT sign-in failed (\(refusal.code ?? "network")).")
            }
        }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    // MARK: Sign in

    @MainActor
    static func signIn() async throws {
        let issued = Keychain.string(clientAccount)
        let hostID: String = {
            if let existing = Keychain.string(hostAccount) { return existing }
            let created = "urn:uuid:\(UUID().uuidString.lowercased())"
            Keychain.setString(created, hostAccount)
            return created
        }()
        let listener = LoopbackListener(path: callbackPath, preferredPort: preferredPort)
        let port = try await listener.start()
        let redirect = "http://127.0.0.1:\(port)\(callbackPath)"
        let state = randomToken(), verifier = randomToken()
        let url = authorizeRequest(clientID: issued ?? registrationClientID, hostID: hostID, redirect: redirect, state: state, nonce: randomToken(), verifier: verifier, firstSignIn: issued == nil)

        let page = SignInPage()
        let query: [String: String]
        do {
            async let redirected = listener.redirect(timeout: 300)
            page.open(url) { listener.cancel() }
            query = try await redirected
            page.close()
        } catch {
            page.close()
            listener.cancel()
            throw error
        }
        guard query["state"] == state else { throw SignInError(message: "ChatGPT sign-in was interrupted. Try again.") }
        if query["error"] != nil { throw SignInError(message: "ChatGPT sign-in was cancelled.") }
        let clientID = query["client_id"] ?? issued
        guard let code = query["code"], let clientID, clientID != registrationClientID else {
            throw SignInError(message: "ChatGPT sign-in returned an incomplete answer. Try again.")
        }
        if let issued, clientID != issued { throw SignInError(message: "ChatGPT sign-in answered for a different app. Try again.") }
        let tokens: [String: Any]
        do {
            tokens = try await tokenRequest(["grant_type": "authorization_code", "client_id": clientID, "code": code, "code_verifier": verifier, "redirect_uri": redirect])
        } catch let refusal as TokenRefusal {
            throw SignInError(message: "ChatGPT sign-in failed (\(refusal.code ?? "network")).")
        }
        guard let fresh = session(clientID: clientID, tokens: tokens, previous: nil) else {
            throw SignInError(message: "ChatGPT sign-in returned an incomplete answer. Try again.")
        }
        guard fresh.scopes.contains(planScope) else {
            throw SignInError(message: "This ChatGPT account can’t share its plan with Kore (Plus or Pro needed).")
        }
        Keychain.setString(clientID, clientAccount)
        store(fresh)
    }

    /// The model slugs this plan may use, in OpenAI's listing order.
    static func models(token: String) async -> [String] {
        var request = URLRequest(url: modelsURL)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        let entries = (object["data"] as? [[String: Any]] ?? []) + (object["models"] as? [[String: Any]] ?? [])
        return entries.compactMap { entry in
            if let visibility = entry["visibility"] as? String, visibility != "list" { return nil }
            return entry["id"] as? String ?? entry["slug"] as? String
        }
    }

    /// Connects the plan for a new provider entry: reuse a live session or
    /// sign in, then pick the model to store (`connectChatGpt`).
    @MainActor
    static func connect(wantedModel: String) async throws -> String {
        var token = try await accessToken()
        if token == nil {
            try await signIn()
            token = try await accessToken()
        }
        guard let token else { throw SignInError(message: "ChatGPT sign-in did not complete. Try again.") }
        let models = await models(token: token)
        return models.isEmpty || models.contains(wantedModel) ? wantedModel : models[0]
    }

    /// Revokes the refresh token (best effort) and forgets the session.
    static func signOut() async {
        if let session {
            var request = URLRequest(url: revokeURL)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var form = URLComponents()
            form.queryItems = [URLQueryItem(name: "token", value: session.refreshToken), URLQueryItem(name: "token_type_hint", value: "refresh_token"), URLQueryItem(name: "client_id", value: session.clientID)]
            request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)
            _ = try? await URLSession.shared.data(for: request)
        }
        store(nil)
    }
}

/// OpenAI's page, in the system's sign-in sheet. The redirect lands on the
/// app's own loopback listener, which closes the sheet.
@MainActor
private final class SignInPage: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func open(_ url: URL, onCancel: @escaping () -> Void) {
        // The scheme never fires (the redirect is http on the loopback), so
        // the only completion is the person closing the sheet.
        let session = ASWebAuthenticationSession(url: url, callback: .customScheme("kore-chatgpt-sign-in")) { _, error in
            if error != nil { onCancel() }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        self.session = session
        session.start()
    }

    func close() { session?.cancel(); session = nil }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if canImport(UIKit)
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        #else
        NSApplication.shared.keyWindow ?? ASPresentationAnchor()
        #endif
    }
}

/// A one-shot HTTP listener on the loopback interface: takes the redirect
/// the sign-in page ends on, answers it with a short page, and hands the
/// query over (`oauth/loopback`).
final class LoopbackListener: @unchecked Sendable {
    private let path: String
    private let preferredPort: UInt16
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "app.kore.native.loopback")
    private var waiter: CheckedContinuation<[String: String], Error>?
    private var result: Result<[String: String], Error>?

    init(path: String, preferredPort: UInt16) {
        self.path = path
        self.preferredPort = preferredPort
    }

    /// Starts listening, on the preferred port or any free one; returns the port.
    func start() async throws -> UInt16 {
        for candidate in [preferredPort, 0] {
            if let port = try? await listen(on: candidate) { return port }
        }
        throw ChatGPTAuth.SignInError(message: "Couldn’t open the sign-in listener on this iPhone.")
    }

    private func listen(on port: UInt16) async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        let listener = try NWListener(using: parameters, on: port == 0 ? .any : NWEndpoint.Port(rawValue: port)!)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        return try await withCheckedThrowingContinuation { continuation in
            var finished = false
            listener.stateUpdateHandler = { state in
                guard !finished else { return }
                switch state {
                case .ready:
                    finished = true
                    continuation.resume(returning: listener.port?.rawValue ?? port)
                case .failed(let error):
                    finished = true
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self, let data, let request = String(data: data, encoding: .utf8) else { connection.cancel(); return }
            let query = Self.query(ofRequest: request, path: self.path)
            let body = query == nil ? "Not found" : "<!doctype html><meta name=viewport content='width=device-width'><body style='font-family:-apple-system;text-align:center;padding:48px'><h3>You’re signed in.</h3><p>You can go back to Kore.</p>"
            let head = "HTTP/1.1 \(query == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in connection.cancel() })
            if let query { self.finish(.success(query)) }
        }
    }

    /// `GET /auth/callback?code=…&state=… HTTP/1.1` → the query, nil for any other path.
    static func query(ofRequest request: String, path: String) -> [String: String]? {
        guard let line = request.split(separator: "\r\n", maxSplits: 1, omittingEmptySubsequences: false).first else { return nil }
        let words = line.split(separator: " ")
        guard words.count >= 2, words[0] == "GET", let components = URLComponents(string: String(words[1])), components.path == path else { return nil }
        return Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { first, _ in first }
    }

    private func finish(_ outcome: Result<[String: String], Error>) {
        queue.async {
            guard self.result == nil else { return }
            self.result = outcome
            self.waiter?.resume(with: outcome)
            self.waiter = nil
            self.listener?.cancel()
        }
    }

    /// Waits for the redirect; gives up after `timeout` seconds.
    func redirect(timeout: TimeInterval) async throws -> [String: String] {
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.finish(.failure(ChatGPTAuth.SignInError(message: "ChatGPT sign-in timed out. Try again.")))
        }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if let result = self.result { continuation.resume(with: result) } else { self.waiter = continuation }
            }
        }
    }

    func cancel() { finish(.failure(ChatGPTAuth.SignInError(message: "ChatGPT sign-in was cancelled."))) }
}
