import XCTest
@testable import Kore_Native

/// The secrets Kore (Tauri) for iPhone keeps, in its own JSON, decode as
/// Kore Native's: the Kore Cloud pairing and the ChatGPT sign-in survive the
/// move. Shapes from packages/core/src/cloud/app.ts (`deviceSchema`) and
/// packages/core/src/ai/chatgpt-sign-in.ts (`sessionSchema`).
final class TauriSecretFormatsTests: XCTestCase {
    func testTauriKoreCloudDeviceEntryDecodes() throws {
        let tauri = #"{"url":"https://kore.example.workers.dev","key":"dev_123","deviceId":"d1","vaultRoot":"/var/mobile/Containers/Data/Application/UUID/Documents/Kore"}"#
        let access = try JSONDecoder().decode(CloudAccess.self, from: Data(tauri.utf8))
        XCTAssertEqual(access, CloudAccess(url: "https://kore.example.workers.dev", key: "dev_123", deviceId: "d1", deviceName: "iPhone"))

        let again = try JSONDecoder().decode(CloudAccess.self, from: JSONEncoder().encode(access))
        XCTAssertEqual(again, access)
    }

    func testTauriChatGPTSessionDecodes() throws {
        let tauri = #"{"clientId":"c1","accessToken":"a","refreshToken":"r","idToken":"i","expiresAtMs":1766300000000,"scopes":["openid"],"email":null}"#
        let session = try JSONDecoder().decode(ChatGPTAuth.Session.self, from: Data(tauri.utf8))
        XCTAssertEqual(session.clientID, "c1")
        XCTAssertEqual(session.expiresAt, Date(timeIntervalSince1970: 1_766_300_000))
        XCTAssertNil(session.email)

        let again = try JSONDecoder().decode(ChatGPTAuth.Session.self, from: JSONEncoder().encode(session))
        XCTAssertEqual(again.clientID, "c1")
        XCTAssertEqual(again.expiresAt, session.expiresAt)
    }
}
