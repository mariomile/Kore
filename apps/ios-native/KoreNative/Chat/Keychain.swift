import Foundation
import Security

/// API keys in the Keychain under Kore's service, "kore" (AGENTS.md,
/// Naming), never synced and readable only while the device is unlocked. Only
/// a secret Kore needs while it runs in the background says `whileLocked`.
///
/// On the Mac the login keychain guards each item with the list of apps it
/// trusts, fixed when the item is made, and Kore (Tauri) files its secrets
/// under the same "kore" items. An item one app made makes the other ask for
/// the login password on every read, and each rewrite hands it back to its
/// writer (Mario 2026-12-18, "Perché?"). So Kore Native for Mac keeps its
/// own items, under "kore-native", which every signed update shares and
/// never asks for. A secret Kore already holds is copied over the first time
/// it is needed: macOS asks once ("Always Allow" ends it), and never again,
/// even when the answer was no.
///
/// A build with no team in its signature (CodeSignature.swift) is a new app
/// to macOS at every compile. It files its secrets under a service of its own
/// and never looks at the installed app's: reading those would ask for the
/// login password at every build.
///
/// The iPhone app can also see Kore (Tauri) for iPhone's items, which it
/// takes over only when asked (TauriKeychain.swift). So every query here
/// names this app's own access group: one without a group would match, and
/// rewrite or delete, Tauri's items too.
enum Keychain {
    #if os(macOS)
    private static let service = serviceName(for: .own)
    /// Kore's (Tauri's) items, read once per secret and never written.
    private static let shared = "kore"
    /// The secrets already taken from `shared` or set here, so a shared item
    /// is never read again (and a key removed here never comes back from it).
    private static let settledKey = "kore.mac.keychainSettled"

    static func serviceName(for signature: CodeSignature) -> String {
        switch signature {
        case .team: "kore-native"
        case .build(let hash): "kore-native-build-\(hash)"
        }
    }

    /// Only an app with a team takes over Kore's items, and writes the list
    /// of settled ones: every build shares the installed app's settings.
    private static let adoptsShared = CodeSignature.own == .team
    #else
    private static let service = "kore"
    #endif

    /// Any secret Kore keeps on this device: provider keys, the ChatGPT
    /// session, the Kore Cloud device key.
    static func string(_ account: String) -> String? {
        if let value = read(account, service) { return value }
        #if os(macOS)
        return adoptShared(account)
        #else
        return nil
        #endif
    }

    /// `whileLocked`: it can also be read with the iPhone locked, from the
    /// first unlock after a restart on.
    static func setString(_ value: String?, _ account: String, whileLocked: Bool = false) {
        if let value, !value.isEmpty { write(value, account, whileLocked: whileLocked) } else { delete(account) }
        #if os(macOS)
        settle(account)
        #endif
    }

    #if !os(macOS)
    /// Lets a secret filed by an earlier version be read while the iPhone is
    /// locked: changed in place, never deleted and filed again, so a refusal
    /// loses nothing. Works only while unlocked; false when it didn't.
    static func allowWhileLocked(_ account: String) -> Bool {
        guard let item = base(account) else { return false }
        let change = [kSecAttrAccessible as String: accessible(whileLocked: true)]
        return SecItemUpdate(item as CFDictionary, change as CFDictionary) == errSecSuccess
    }
    #endif

    #if os(macOS)
    /// Whether a secret is kept here or by Kore, from its attributes alone,
    /// which never asks for the password.
    static func exists(_ account: String) -> Bool {
        has(account, service) || offersShared(account)
    }

    private static var settled: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: settledKey) ?? [])
    }

    /// Whether Kore keeps a secret this app may still take over.
    private static func offersShared(_ account: String) -> Bool {
        adoptsShared && !settled.contains(account) && has(account, shared)
    }

    private static func settle(_ account: String) {
        guard adoptsShared else { return }
        var all = settled
        if all.insert(account).inserted { UserDefaults.standard.set(all.sorted(), forKey: settledKey) }
    }

    /// Kore's copy of a secret this app has never had: read once (macOS may
    /// ask, this one time) and filed as this app's own.
    private static func adoptShared(_ account: String) -> String? {
        guard offersShared(account) else { return nil }
        // Settled before the read: a "Deny" is an answer, not a question to ask again.
        settle(account)
        guard let value = read(account, shared) else { return nil }
        write(value, account)
        return value
    }

    private static func has(_ account: String, _ service: String) -> Bool {
        guard var query = base(account, service) else { return false }
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }
    #endif

    /// Nil when this app's own access group is not known yet (iPhone, before
    /// the first unlock after a restart): no query is safer than one that
    /// reaches Tauri's items.
    private static func base(_ account: String, _ service: String = Keychain.service) -> [String: Any]? {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        #if !os(macOS)
        guard let group = KeychainGroups.own else { return nil }
        query[kSecAttrAccessGroup as String] = group
        #endif
        return query
    }

    private static func read(_ account: String, _ service: String) -> String? {
        guard var query = base(account, service) else { return nil }
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func accessible(whileLocked: Bool) -> CFString {
        whileLocked ? kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly : kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    }

    private static func write(_ value: String, _ account: String, whileLocked: Bool = false) {
        guard let item = base(account) else { return }
        let data = Data(value.utf8)
        #if os(macOS)
        let update: [String: Any] = [kSecValueData as String: data]
        #else
        let update: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: accessible(whileLocked: whileLocked)]
        #endif
        if SecItemUpdate(item as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var add = item
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = accessible(whileLocked: whileLocked)
            #if os(macOS)
            add[kSecAttrLabel as String] = "Kore"
            #endif
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    private static func delete(_ account: String) {
        guard let item = base(account) else { return }
        SecItemDelete(item as CFDictionary)
    }
}
