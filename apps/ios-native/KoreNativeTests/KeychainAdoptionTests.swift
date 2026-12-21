import XCTest
@testable import Kore_Native

/// Moving from Kore (Tauri) to Kore Native keeps every secret: a key Tauri
/// holds is taken over once, then Native's own copy is the only one used.
final class KeychainAdoptionTests: XCTestCase {
    private let own = KeychainScope(service: "kore", accessGroup: "TEAM.app.kore.native.proto")
    private let tauri = KeychainScope(service: "kore", accessGroup: "TEAM.app.kore.ios")
    private var store: MemoryKeychain!
    private var defaults: UserDefaults!

    override func setUp() {
        store = MemoryKeychain()
        defaults = UserDefaults(suiteName: "KeychainAdoptionTests")!
        defaults.removePersistentDomain(forName: "KeychainAdoptionTests")
    }

    private func vault() -> SecretVault {
        SecretVault(items: store, own: own, tauri: tauri,
                    settled: SettledAccounts(defaults: defaults, key: "settled"))
    }

    func testATauriKeyIsTakenOverOnceAndTauriKeepsItsOwn() {
        store.items[tauri, default: [:]]["kore-cloud-device"] = "device-key"

        XCTAssertEqual(vault().string("kore-cloud-device"), "device-key")
        XCTAssertEqual(store.items[own]?["kore-cloud-device"], "device-key")
        XCTAssertEqual(store.items[tauri]?["kore-cloud-device"], "device-key")

        store.items[tauri]?["kore-cloud-device"] = "changed later in Tauri"
        XCTAssertEqual(vault().string("kore-cloud-device"), "device-key")
        XCTAssertEqual(store.reads(tauri), 1)
    }

    func testAKeyRemovedInNativeNeverComesBackFromTauri() {
        store.items[tauri, default: [:]]["ai-api-key:anthropic"] = "sk-old"

        vault().setString(nil, "ai-api-key:anthropic")

        XCTAssertNil(vault().string("ai-api-key:anthropic"))
        XCTAssertFalse(vault().exists("ai-api-key:anthropic"))
        XCTAssertEqual(store.items[tauri]?["ai-api-key:anthropic"], "sk-old")
    }

    func testNativesOwnKeyWinsAndWritesStayInItsGroup() {
        store.items[own, default: [:]]["github-auth"] = "native"
        store.items[tauri, default: [:]]["github-auth"] = "tauri"

        XCTAssertEqual(vault().string("github-auth"), "native")
        vault().setString("newer", "github-auth")

        XCTAssertEqual(store.items[own]?["github-auth"], "newer")
        XCTAssertEqual(store.items[tauri]?["github-auth"], "tauri")
        XCTAssertEqual(store.reads(tauri), 0)
    }

    #if !os(macOS)
    /// On the real keychain of the signed app: a secret filed in the Tauri
    /// app's group is read through `Keychain` and copied into Native's own.
    func testTheRealKeychainTakesOverATauriItem() throws {
        let tauri = try XCTUnwrap(Scopes.tauri, "the app is signed without the Tauri keychain group")
        let account = "kore-handoff-test-\(UUID().uuidString)"
        let keychain = SystemKeychain()
        keychain.write("from-tauri", account, in: tauri)
        defer { keychain.delete(account, in: tauri); keychain.delete(account, in: Scopes.own) }
        XCTAssertEqual(keychain.read(account, in: tauri), "from-tauri")
        XCTAssertNil(keychain.read(account, in: Scopes.own))

        XCTAssertEqual(Keychain.string(account), "from-tauri")
        XCTAssertEqual(keychain.read(account, in: Scopes.own), "from-tauri")
        XCTAssertNotEqual(Scopes.own.accessGroup, tauri.accessGroup)
    }

    func testTheTauriGroupSharesNativesTeamPrefix() {
        XCTAssertEqual(Scopes.tauriGroup(own: "ZQG9377GFQ.app.kore.native.proto", bundleID: "app.kore.native.proto"),
                       "ZQG9377GFQ.app.kore.ios")
        XCTAssertEqual(Scopes.tauriGroup(own: "app.kore.native.proto", bundleID: "app.kore.native.proto"), "app.kore.ios")
        XCTAssertNil(Scopes.tauriGroup(own: nil, bundleID: "app.kore.native.proto"))
        XCTAssertNil(Scopes.tauriGroup(own: "ZQG9377GFQ.xapp.kore.native.proto", bundleID: "app.kore.native.proto"))
        XCTAssertNil(Scopes.tauriGroup(own: "ZQG9377GFQ.other", bundleID: "app.kore.native.proto"))
    }
    #endif
}

/// Keychain items in memory, per scope, counting reads of each scope.
private final class MemoryKeychain: KeychainItems {
    var items: [KeychainScope: [String: String]] = [:]
    private var readCounts: [KeychainScope: Int] = [:]

    func reads(_ scope: KeychainScope) -> Int { readCounts[scope] ?? 0 }

    func has(_ account: String, in scope: KeychainScope) -> Bool { items[scope]?[account] != nil }

    func read(_ account: String, in scope: KeychainScope) -> String? {
        readCounts[scope, default: 0] += 1
        return items[scope]?[account]
    }

    func write(_ value: String, _ account: String, in scope: KeychainScope) {
        items[scope, default: [:]][account] = value
    }

    func delete(_ account: String, in scope: KeychainScope) { items[scope]?[account] = nil }
}
