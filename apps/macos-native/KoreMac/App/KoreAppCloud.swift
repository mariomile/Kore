import Foundation
import Security

/// The Kore Cloud that Kore (Tauri) set up on this Mac, joined without a
/// pairing link: Kore keeps its owner key in the keychain ("kore" /
/// "kore-cloud", packages/core/src/cloud/app.ts). This app asks that Worker
/// for a pairing code with the owner key, as Kore's Add device does, and
/// claims it as its own device, so it shows in Devices and can be removed
/// alone. The owner key is read, never stored or sent anywhere else.
enum KoreAppCloud {
    /// Kore's owner entry, field for field (`StoredKoreCloud` in app.ts).
    /// `token` is the Cloudflare token, kept to update the Worker.
    struct Owner: Codable, Sendable {
        var url: String
        var ownerKey: String
        var accountId: String
        var workerName: String
        var vaultRoot: String
        var token: String?
    }

    enum Problem: LocalizedError {
        case none, otherVault(String), refused(Int)

        var errorDescription: String? {
            switch self {
            case .none: "Kore on this Mac has no Kore Cloud yet."
            case .otherVault(let root): "Kore Cloud on this Mac serves another vault (\(root)). Open that vault here to join it."
            case .refused(let status): "Kore Cloud did not give this Mac a place (\(status)). Try again, or paste a pairing link."
            }
        }
    }

    private static let account = "kore-cloud"

    /// Harness only, `-KoreDemoKoreCloudOwner YES`: this Mac made the test
    /// Cloud of `CloudAccess.demo`. Kept nowhere.
    private static var demo: Owner? {
        guard UserDefaults.standard.bool(forKey: "KoreDemoKoreCloudOwner"), let cloud = CloudAccess.demo else { return nil }
        return Owner(url: cloud.url, ownerKey: "owner", accountId: "demo", workerName: "kore-cloud", vaultRoot: "", token: nil)
    }

    /// This app or Kore keeps a Kore Cloud on this Mac. Reads the entry's
    /// attributes only, so macOS asks nothing until Connect.
    static var available: Bool { demo != nil || Keychain.exists(account) }

    /// The owner entry. Kore's is copied over the first time (macOS asks
    /// once whether this app may read it), then this app reads its own.
    static func owner() -> Owner? {
        if let demo { return demo }
        return Keychain.string(account).flatMap { try? JSONDecoder().decode(Owner.self, from: Data($0.utf8)) }
    }

    /// Kept in this app's own keychain items (Chat/Keychain.swift).
    static func save(_ owner: Owner) {
        guard let data = try? JSONEncoder().encode(owner) else { return }
        Keychain.setString(String(decoding: data, as: UTF8.self), account)
    }

    /// Forget the owner entry on this Mac (`forgetKoreCloud`): the Worker and its notes stay in Cloudflare.
    static func forget() { Keychain.setString(nil, account) }

    /// The address an agent adds as a custom connector.
    static func connectorURL(_ owner: Owner) -> String {
        owner.url.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/mcp"
    }

    /// The same folder, however each app spelled it.
    static func sameRoot(_ a: String, _ b: URL) -> Bool {
        func folded(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
        return folded(URL(fileURLWithPath: a)) == folded(b)
    }

    /// A one-time pairing link for this Mac from Kore's Worker (`POST /devices/pair`).
    static func pairingLink(for vault: URL) async throws -> String {
        guard let owner = owner() else { throw Problem.none }
        guard sameRoot(owner.vaultRoot, vault) else { throw Problem.otherVault(owner.vaultRoot) }
        return try await pairing(owner).link
    }

    /// A single-use code for a new device, as the link its camera or a paste
    /// opens (`kore://pair?url=…&code=…`), valid until `expires` (10 minutes).
    static func pairing(_ owner: Owner) async throws -> (link: String, expires: Date?) {
        let (data, status) = try await send("POST", "/devices/pair", owner)
        struct Answer: Decodable { let code: String; let expiresAt: String? }
        guard status == 200, let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw Problem.refused(status) }
        var link = URLComponents()
        link.scheme = "kore"
        link.host = "pair"
        link.queryItems = [URLQueryItem(name: "url", value: owner.url), URLQueryItem(name: "code", value: answer.code)]
        guard let made = link.string else { throw Problem.refused(status) }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let expires = answer.expiresAt.flatMap { iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        return (made, expires)
    }

    /// Takes another device off Kore Cloud (`DELETE /devices/<id>`, owner key):
    /// its key stops working, its notes stay.
    static func removeDevice(_ id: String, _ owner: Owner) async throws {
        let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? id
        let (_, status) = try await send("DELETE", "/devices/" + escaped, owner)
        guard (200..<300).contains(status) else { throw Problem.refused(status) }
    }

    /// Tells the Worker the account's Workers plan (`PUT /storage/plan`,
    /// owner key), which sets the space meter's cap on every device.
    static func setPlan(_ plan: CloudPlan, _ owner: Owner) async throws {
        let (_, status) = try await send("PUT", "/storage/plan", owner, json: ["plan": plan.rawValue])
        guard (200..<300).contains(status) else { throw Problem.refused(status) }
    }

    /// Whether Kore Cloud takes `owner`'s key.
    static func accepts(_ owner: Owner) async -> Bool {
        (try? await send("GET", "/devices", owner))?.1 == 200
    }

    private static func send(_ method: String, _ path: String, _ owner: Owner, json: [String: String]? = nil) async throws -> (Data, Int) {
        guard let url = URL(string: owner.url + path) else { throw Problem.none }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        if let json {
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
            request.setValue("application/json", forHTTPHeaderField: "content-type")
        }
        request.setValue("Bearer \(owner.ownerKey)", forHTTPHeaderField: "authorization")
        request.setValue(CloudClient.clientName, forHTTPHeaderField: "x-kore-client")
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
