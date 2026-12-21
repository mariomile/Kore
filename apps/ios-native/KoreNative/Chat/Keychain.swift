import Foundation
import Security

/// API keys in the Keychain under Kore's service, "kore" (AGENTS.md,
/// Naming), readable only while the device is unlocked and never synced.
///
/// Kore (Tauri) already holds the same secrets under the same account names,
/// and Kore Native takes each one over the first time it is needed, so
/// nobody types a key or pairs Kore Cloud again when moving to Native. The
/// Tauri item is read once and never written or deleted: it stays Tauri's.
///
/// - On the Mac the login keychain guards each item with the list of apps
///   it trusts, fixed when the item is made. An item one app made makes the
///   other ask for the login password on every read, and each rewrite hands
///   it back to its writer (Mario 2026-12-18, "Perché?"). So Kore Native for
///   Mac keeps its own items under "kore-native"; reading a Tauri "kore"
///   item asks once ("Always Allow" ends it), and never again, even when the
///   answer was no.
/// - On iPhone every app sees only its own access groups. Kore Native lists
///   the Tauri app's group (`<team>.app.kore.ios`) after its own in
///   `keychain-access-groups` (KoreNative.entitlements), so it can read the
///   Tauri items; its own stay in its own group, the first one listed.
enum Keychain {
    /// Any secret Kore keeps on this device: provider keys, the ChatGPT
    /// session, the Kore Cloud device key.
    static func string(_ account: String) -> String? { live.string(account) }

    static func setString(_ value: String?, _ account: String) { live.setString(value, account) }

    /// Whether a secret is kept here or by Kore (Tauri), from its attributes
    /// alone, which never asks for the password.
    static func exists(_ account: String) -> Bool { live.exists(account) }

    /// Built per call: on iPhone the scopes wait for the keychain to tell
    /// this app's own group, which it cannot before the first unlock.
    private static var live: SecretVault { SecretVault(
        items: SystemKeychain(), own: Scopes.own, tauri: Scopes.tauri,
        settled: SettledAccounts(defaults: .standard, key: settledKey)) }

    #if os(macOS)
    private static let settledKey = "kore.mac.keychainSettled"
    #else
    private static let settledKey = "kore.keychainSettled"
    #endif
}

/// Where a secret lives: a keychain service and, on iPhone, the access group
/// that owns it (nil: the app's default group).
struct KeychainScope: Hashable {
    let service: String
    let accessGroup: String?
}

/// The two places of `Keychain`: this app's own, and the Tauri app's.
enum Scopes {
    #if os(macOS)
    static let own = KeychainScope(service: "kore-native", accessGroup: nil)
    static let tauri: KeychainScope? = KeychainScope(service: "kore", accessGroup: nil)
    #else
    static var own: KeychainScope { KeychainScope(service: "kore", accessGroup: ownGroup) }
    static var tauri: KeychainScope? {
        tauriGroup(own: ownGroup, bundleID: Bundle.main.bundleIdentifier)
            .map { KeychainScope(service: "kore", accessGroup: $0) }
    }

    /// The bundle id of Kore (Tauri) for iPhone, whose application
    /// identifier is the access group its keychain items sit in.
    static let tauriBundleID = "app.kore.ios"

    /// This app's default access group, `<team>.app.kore.native.proto`, as
    /// the keychain reports it on an item filed with no group. Nil where
    /// the build has no keychain entitlement (an unsigned simulator build),
    /// and before the first unlock after a restart (a background launch),
    /// so only an answer is kept and a nil is asked again next time.
    static var ownGroup: String? {
        groupLock.lock()
        defer { groupLock.unlock() }
        if knownGroup == nil { knownGroup = SystemKeychain.defaultAccessGroup() }
        return knownGroup
    }

    private static let groupLock = NSLock()
    nonisolated(unsafe) private static var knownGroup: String?

    /// `<team>.app.kore.ios`, from this app's own `<team>.<bundle id>` (a
    /// simulator build signed with no team has no `<team>.` at all).
    static func tauriGroup(own: String?, bundleID: String?) -> String? {
        guard let own, let bundleID, own.hasSuffix(bundleID) else { return nil }
        let prefix = own.dropLast(bundleID.count)
        guard prefix.isEmpty || prefix.hasSuffix(".") else { return nil }
        return String(prefix) + tauriBundleID
    }
    #endif
}

/// The keychain operations `SecretVault` needs, so its rules run against an
/// in-memory store in tests.
protocol KeychainItems {
    func has(_ account: String, in scope: KeychainScope) -> Bool
    func read(_ account: String, in scope: KeychainScope) -> String?
    func write(_ value: String, _ account: String, in scope: KeychainScope)
    func delete(_ account: String, in scope: KeychainScope)
}

/// The accounts already taken from Tauri or set here, so a Tauri item is
/// read at most once, and a key removed here never comes back from it.
struct SettledAccounts {
    let defaults: UserDefaults
    let key: String

    func contains(_ account: String) -> Bool { all.contains(account) }

    func insert(_ account: String) {
        var accounts = all
        if accounts.insert(account).inserted { defaults.set(accounts.sorted(), forKey: key) }
    }

    private var all: Set<String> { Set(defaults.stringArray(forKey: key) ?? []) }
}

/// `Keychain`'s rules: this app's own item wins; a secret it has never had
/// is taken over from Tauri once and filed as its own; writes and deletes
/// touch only its own items.
struct SecretVault {
    let items: KeychainItems
    let own: KeychainScope
    let tauri: KeychainScope?
    let settled: SettledAccounts

    func string(_ account: String) -> String? {
        items.read(account, in: own) ?? adoptTauri(account)
    }

    func setString(_ value: String?, _ account: String) {
        if let value, !value.isEmpty { items.write(value, account, in: own) } else { items.delete(account, in: own) }
        settled.insert(account)
    }

    func exists(_ account: String) -> Bool {
        if items.has(account, in: own) { return true }
        guard let tauri, !settled.contains(account) else { return false }
        return items.has(account, in: tauri)
    }

    private func adoptTauri(_ account: String) -> String? {
        guard let tauri, !settled.contains(account), items.has(account, in: tauri) else { return nil }
        // Settled before the read: a "Deny" on the Mac is an answer, not a
        // question to ask again.
        settled.insert(account)
        guard let value = items.read(account, in: tauri) else { return nil }
        items.write(value, account, in: own)
        return value
    }
}

/// The real keychain: generic passwords, pinned to this device.
struct SystemKeychain: KeychainItems {
    func has(_ account: String, in scope: KeychainScope) -> Bool {
        var query = Self.query(account, scope)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    func read(_ account: String, in scope: KeychainScope) -> String? {
        var query = Self.query(account, scope)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func write(_ value: String, _ account: String, in scope: KeychainScope) {
        let data = Data(value.utf8)
        let query = Self.query(account, scope)
        let update: [String: Any] = [kSecValueData as String: data]
        if SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            #if os(macOS)
            add[kSecAttrLabel as String] = "Kore Native"
            #endif
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    func delete(_ account: String, in scope: KeychainScope) {
        SecItemDelete(Self.query(account, scope) as CFDictionary)
    }

    private static func query(_ account: String, _ scope: KeychainScope) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: scope.service,
                                    kSecAttrAccount as String: account]
        if let group = scope.accessGroup { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    #if !os(macOS)
    /// The group an item filed with no group lands in: the first entry of
    /// `keychain-access-groups`, this app's own. Read from a probe item that
    /// holds nothing and stays, so the answer costs one lookup per launch.
    static func defaultAccessGroup() -> String? {
        let probe: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "kore-native-probe",
                                    kSecAttrAccount as String: "access-group"]
        var lookup = probe
        lookup[kSecReturnAttributes as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        var status = SecItemCopyMatching(lookup as CFDictionary, &found)
        if status == errSecItemNotFound {
            var add = probe
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            add[kSecReturnAttributes as String] = true
            status = SecItemAdd(add as CFDictionary, &found)
        }
        guard status == errSecSuccess, let attributes = found as? [String: Any] else { return nil }
        return attributes[kSecAttrAccessGroup as String] as? String
    }
    #endif
}
