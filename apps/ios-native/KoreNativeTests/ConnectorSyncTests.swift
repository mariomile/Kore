import XCTest
@testable import Kore_Native

/// iOS starts Kore in the background with the iPhone locked: the Keychain
/// refuses the credential, and the source read "Not connected" until the app
/// was closed by hand.
@MainActor
final class ConnectorSyncTests: XCTestCase {
    func testACredentialRefusedAtLaunchIsReadAgain() throws {
        let kept = ConnectorSettingsStore.token(.granola)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("connector-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = VaultStore(vault: Vault(root: root), id: "device:Vaults/Connector")
        let sync = ConnectorSync()
        defer {
            ConnectorSettingsStore.setToken(kept, .granola)
            try? FileManager.default.removeItem(at: root)
        }

        ConnectorSettingsStore.setToken(nil, .granola)
        sync.attach(store)
        // Off, so reading the credential again starts no run.
        sync.update(.granola) { $0.enabled = false }
        XCTAssertFalse(sync.connected.contains(.granola), "refused")

        XCTAssertTrue(ConnectorSettingsStore.setToken("test", .granola))
        sync.pass()
        XCTAssertTrue(sync.connected.contains(.granola))

        sync.disconnect(.granola)
        sync.pass()
        XCTAssertFalse(sync.connected.contains(.granola), "a disconnected source stays out")
    }
}
