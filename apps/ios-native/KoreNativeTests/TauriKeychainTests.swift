import Security
import XCTest
@testable import Kore_Native

/// The signed app on the real keychain: it reads what sits in the Tauri
/// app's access group, and its own keys never touch those items.
final class TauriKeychainTests: XCTestCase {
    private let account = "kore-handoff-test-\(UUID().uuidString)"

    override func tearDown() {
        Keychain.setString(nil, account)
        if let query = try? tauriItem() { SecItemDelete(query as CFDictionary) }
    }

    func testReadsEverySecretTauriHolds() throws {
        try fileAsTauri("from-tauri")
        XCTAssertEqual(try TauriKeychain.secrets()[account], "from-tauri")
    }

    func testATauriSecretIsNotUsedUntilItIsTakenOver() throws {
        try fileAsTauri("from-tauri")
        XCTAssertNil(Keychain.string(account))
    }

    func testNativesWritesAndRemovalsLeaveTheTauriItemAlone() throws {
        try fileAsTauri("from-tauri")

        Keychain.setString("native", account)
        XCTAssertEqual(Keychain.string(account), "native")
        XCTAssertEqual(try TauriKeychain.secrets()[account], "from-tauri")

        Keychain.setString(nil, account)
        XCTAssertNil(Keychain.string(account))
        XCTAssertEqual(try TauriKeychain.secrets()[account], "from-tauri")
    }

    /// A key filed by an earlier version, moved in place: same text, Tauri's
    /// item as it was, and nothing filed where there was nothing.
    func testAKeyIsAllowedWhileLockedInPlace() throws {
        try fileAsTauri("from-tauri")
        XCTAssertFalse(Keychain.allowWhileLocked(account))
        XCTAssertNil(Keychain.string(account))

        Keychain.setString("native", account)
        XCTAssertEqual(try accessible(in: KeychainGroups.own), kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        let tauri = try accessible(in: KeychainGroups.tauri)

        XCTAssertTrue(Keychain.allowWhileLocked(account))
        XCTAssertEqual(try accessible(in: KeychainGroups.own), kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        XCTAssertEqual(Keychain.string(account), "native")
        XCTAssertEqual(try accessible(in: KeychainGroups.tauri), tauri)
        XCTAssertEqual(try TauriKeychain.secrets()[account], "from-tauri")
    }

    func testAKeyIsFiledForWhileLockedOnlyWhenAsked() throws {
        Keychain.setString("native", account, whileLocked: true)
        XCTAssertEqual(try accessible(in: KeychainGroups.own), kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }

    func testTheTauriGroupSharesNativesTeamPrefix() {
        let bundleID = "app.kore.native.proto"
        XCTAssertEqual(KeychainGroups.tauri(own: "TEAM.app.kore.native.proto", bundleID: bundleID), "TEAM.app.kore.ios")
        XCTAssertEqual(KeychainGroups.tauri(own: bundleID, bundleID: bundleID), "app.kore.ios")
        XCTAssertNil(KeychainGroups.tauri(own: "TEAM.xapp.kore.native.proto", bundleID: bundleID))
        XCTAssertNil(KeychainGroups.tauri(own: nil, bundleID: bundleID))
    }

    private func accessible(in group: String?) throws -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "kore",
                                    kSecAttrAccount as String: account,
                                    kSecAttrAccessGroup as String: try XCTUnwrap(group),
                                    kSecReturnAttributes as String: true]
        var found: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &found), errSecSuccess)
        return (found as? [String: Any])?[kSecAttrAccessible as String] as? String
    }

    private func tauriItem() throws -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "kore",
         kSecAttrAccount as String: account,
         kSecAttrAccessGroup as String: try XCTUnwrap(KeychainGroups.tauri, "signed without the Tauri keychain group")]
    }

    private func fileAsTauri(_ value: String) throws {
        var item = try tauriItem()
        item[kSecValueData as String] = Data(value.utf8)
        XCTAssertEqual(SecItemAdd(item as CFDictionary, nil), errSecSuccess)
    }
}
