import Foundation
import Security

/// API keys in the iOS Keychain under Kore's service, "kore" (AGENTS.md,
/// Naming), readable only while the iPhone is unlocked and never synced.
enum Keychain {
    private static let service = "kore"
    private static let anthropicAccount = "anthropic-api-key"

    static var anthropicKey: String? {
        get { read(anthropicAccount) }
        set { setString(newValue?.trimmingCharacters(in: .whitespacesAndNewlines), anthropicAccount) }
    }

    /// Any other secret Kore keeps on this iPhone (the Kore Cloud device key).
    static func string(_ account: String) -> String? { read(account) }

    static func setString(_ value: String?, _ account: String) {
        if let value, !value.isEmpty { write(value, account) } else { delete(account) }
    }

    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func read(_ account: String) -> String? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func write(_ value: String, _ account: String) {
        let data = Data(value.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        if SecItemUpdate(base(account) as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var add = base(account)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    private static func delete(_ account: String) {
        SecItemDelete(base(account) as CFDictionary)
    }
}
