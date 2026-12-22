import Security
import XCTest
@testable import Kore_Native

/// Not a check: leaves in the real App Group and keychain what the old
/// iPhone app would, for TauriMoveFlowTests to bring in by hand. The UI
/// test's own process holds neither entitlement; this one runs in the app.
/// Asked for by `TEST_RUNNER_KORE_MOVE_SEED=1`.
final class TauriMoveSeed: XCTestCase {
    func testLeaveAHandoffForTheApp() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KORE_MOVE_SEED"] == "1")
        let container = try XCTUnwrap(TauriHandoff.sharedContainer, "signed without \(TauriHandoff.appGroup)")
        for name in ["tauri-handoff", "tauri-handoff-imported.json"] { try? FileManager.default.removeItem(at: container.appending(path: name)) }
        _ = try TauriHandoffFixture(container: container, vaultName: "Old Kore", settings: [
            "dateFormat": "dmy",
            "aiProviders": [["id": "seed-openai", "provider": "openai", "model": "gpt-5.5", "keyHint": "seed1"]],
        ])
        for (account, value) in ["ai-api-key:seed-openai": "sk-test-seed1", "connector:readwise": "readwise-seed"] {
            let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "kore",
                                       kSecAttrAccount as String: account, kSecAttrAccessGroup as String: try XCTUnwrap(KeychainGroups.tauri)]
            SecItemDelete(item as CFDictionary)
            XCTAssertEqual(SecItemAdd(item.merging([kSecValueData as String: Data(value.utf8)]) { $1 } as CFDictionary, nil), errSecSuccess)
        }
        XCTAssertNotNil(TauriHandoff.waiting())
    }
}
