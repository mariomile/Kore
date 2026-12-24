import AuthenticationServices
import Foundation
import Network
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// OpenAI's page, in the system's sign-in sheet. The redirect lands on the
/// app's own loopback listener, which closes the sheet.
@MainActor
final class ChatGPTSignInPage: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    /// Opens the page that `page` makes for a redirect address on this device,
    /// and returns that address with the query the page ended on.
    static func answer(path: String, preferredPort: UInt16, page: (_ redirect: String) -> URL) async throws -> (redirect: String, query: [String: String]) {
        let listener = LoopbackListener(path: path, preferredPort: preferredPort)
        let redirect = "http://127.0.0.1:\(try await listener.start())\(path)"
        let sheet = ChatGPTSignInPage()
        defer { sheet.close() }
        do {
            async let query = listener.redirect(timeout: 300)
            sheet.open(page(redirect)) { listener.cancel() }
            return (redirect, try await query)
        } catch {
            listener.cancel()
            throw error
        }
    }

    private func open(_ url: URL, onCancel: @escaping () -> Void) {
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

    private func close() { session?.cancel(); session = nil }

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
