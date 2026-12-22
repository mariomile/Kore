#if !os(macOS)
import Foundation
import Security

/// The keychain access groups this app can read (KoreNative.entitlements).
enum KeychainGroups {
    /// This app's own group, `<team>.app.kore.native.proto`: where an item
    /// filed with no group lands, read back from an empty probe item. Nil
    /// before the first unlock after a restart and in a build signed without
    /// a keychain; only an answer is kept, a nil is asked again.
    static var own: String? {
        lock.lock()
        defer { lock.unlock() }
        if known == nil { known = probe() }
        return known
    }

    /// Kore (Tauri) for iPhone's group, `<team>.app.kore.ios`.
    static var tauri: String? { tauri(own: own, bundleID: Bundle.main.bundleIdentifier) }

    /// The Tauri group next to `own`. A simulator build signed with no team
    /// has no `<team>.` in front.
    static func tauri(own: String?, bundleID: String?) -> String? {
        guard let own, let bundleID, own == bundleID || own.hasSuffix("." + bundleID) else { return nil }
        return String(own.dropLast(bundleID.count)) + "app.kore.ios"
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: String?

    private static func probe() -> String? {
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: "kore-native-probe",
                                   kSecAttrAccount as String: "access-group"]
        var lookup = item
        lookup[kSecReturnAttributes as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        var status = SecItemCopyMatching(lookup as CFDictionary, &found)
        if status == errSecItemNotFound {
            var add = item
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            add[kSecReturnAttributes as String] = true
            status = SecItemAdd(add as CFDictionary, &found)
        }
        guard status == errSecSuccess else { return nil }
        return (found as? [String: Any])?[kSecAttrAccessGroup as String] as? String
    }
}

/// The secrets Kore (Tauri) for iPhone holds, under the same service and
/// account names as `Keychain`. Read only: they stay Tauri's.
///
/// Taking them over is a step the move from Tauri runs, never a side effect
/// of looking for a key:
/// - the ChatGPT and GitHub refresh tokens rotate, so two apps living on one
///   copy sign each other out;
/// - a Kore Cloud pairing found on its own would attach whichever vault is
///   open and push its notes there.
enum TauriKeychain {
    enum Failure: Error, Equatable {
        /// The keychain cannot be read now (iPhone locked): try again later.
        case unavailable(OSStatus)
    }

    /// Every secret Tauri holds, by account name; empty when it holds none.
    /// Throws rather than leave one out, so a move never ends with a secret
    /// silently missing.
    static func secrets() throws -> [String: String] {
        guard let group = KeychainGroups.tauri else { throw Failure.unavailable(errSecNotAvailable) }
        return try services.reduce(into: [:]) { secrets, service in
            secrets.merge(try items(service, group)) { newer, _ in newer }
        }
    }

    /// The service Tauri files under, then the ones its earlier builds used:
    /// it copies a key forward only when it next reads it (secrets.rs).
    private static let services = ["kore", "lore", "reflect-open"]

    private static func items(_ service: String, _ group: String) throws -> [String: String] {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccessGroup as String: group,
                                    kSecMatchLimit as String: kSecMatchLimitAll,
                                    kSecReturnAttributes as String: true,
                                    kSecReturnData as String: true]
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess, let items = found as? [[String: Any]] else { throw Failure.unavailable(status) }
        var secrets: [String: String] = [:]
        for item in items {
            guard let account = item[kSecAttrAccount as String] as? String,
                  let data = item[kSecValueData as String] as? Data,
                  let value = String(data: data, encoding: .utf8) else { throw Failure.unavailable(errSecDecode) }
            secrets[account] = value
        }
        return secrets
    }
}
#endif
