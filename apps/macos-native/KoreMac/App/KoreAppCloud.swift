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

    private static let service = "kore"
    private static let account = "kore-cloud"

    /// Kore keeps a Kore Cloud on this Mac. Reads the entry's attributes
    /// only, so macOS asks nothing until Connect.
    static var available: Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnAttributes as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    /// Kore's owner entry. macOS asks once whether this app may read it.
    static func owner() -> Owner? {
        Keychain.string(account).flatMap { try? JSONDecoder().decode(Owner.self, from: Data($0.utf8)) }
    }

    /// Kept where Kore keeps it, so both apps see one Kore Cloud on this Mac.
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
        guard let url = URL(string: owner.url + "/devices/pair") else { throw Problem.none }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(owner.ownerKey)", forHTTPHeaderField: "authorization")
        request.setValue(CloudClient.clientName, forHTTPHeaderField: "x-kore-client")
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        struct Answer: Decodable { let code: String }
        guard status == 200, let code = try? JSONDecoder().decode(Answer.self, from: data).code else { throw Problem.refused(status) }
        var link = URLComponents()
        link.scheme = "kore"
        link.host = "pair"
        link.queryItems = [URLQueryItem(name: "url", value: owner.url), URLQueryItem(name: "code", value: code)]
        guard let made = link.string else { throw Problem.refused(status) }
        return made
    }
}
