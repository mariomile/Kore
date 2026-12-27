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

    func testTheTauriGroupSharesNativesTeamPrefix() {
        let bundleID = "app.kore.native.proto"
        XCTAssertEqual(KeychainGroups.tauri(own: "TEAM.app.kore.native.proto", bundleID: bundleID), "TEAM.app.kore.ios")
        XCTAssertEqual(KeychainGroups.tauri(own: bundleID, bundleID: bundleID), "app.kore.ios")
        XCTAssertNil(KeychainGroups.tauri(own: "TEAM.xapp.kore.native.proto", bundleID: bundleID))
        XCTAssertNil(KeychainGroups.tauri(own: nil, bundleID: bundleID))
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
