import Security
import XCTest
@testable import Kore_Native

/// A build without a team must leave the installed app's secrets alone, or
/// macOS asks for the login password at every compile (Chat/Keychain.swift).
/// The tests themselves run in such a build.
final class KeychainOwnerTests: XCTestCase {
    private let account = "test-\(UUID().uuidString)"

    override func setUpWithError() throws {
        guard case .build = CodeSignature.own else { throw XCTSkip("this build is signed with a team") }
        // Not tearDown: that one runs after a skip too.
        addTeardownBlock { [self] in
            Keychain.setString(nil, account)
            for service in ["kore", "kore-native"] { SecItemDelete(item(service) as CFDictionary) }
        }
    }

    func testABuildWithoutATeamNeverReadsTheInstalledAppsSecrets() {
        for service in ["kore", "kore-native"] {
            let secret = item(service).merging([kSecValueData as String: Data("theirs".utf8)]) { $1 }
            XCTAssertEqual(SecItemAdd(secret as CFDictionary, nil), errSecSuccess)
        }
        XCTAssertFalse(Keychain.exists(account))
        XCTAssertNil(Keychain.string(account))
    }

    func testABuildWithoutATeamKeepsItsOwnSecretsApart() {
        Keychain.setString("mine", account)
        XCTAssertEqual(Keychain.string(account), "mine")
        XCTAssertEqual(SecItemCopyMatching(item("kore-native") as CFDictionary, nil), errSecItemNotFound)
        let settled = UserDefaults.standard.stringArray(forKey: "kore.mac.keychainSettled") ?? []
        XCTAssertFalse(settled.contains(account), "the installed app reads the same settings")
    }

    func testTheInstalledAppKeepsItsItemsAcrossUpdates() {
        let hash = Data([0x0a, 0xff])
        let signed: [String: Any] = [kSecCodeInfoTeamIdentifier as String: "TEAM", kSecCodeInfoUnique as String: hash]
        let released = AppBuild(updateKey: "key")
        XCTAssertEqual(Keychain.serviceName(for: released, signedAs: CodeSignature(signingInformation: signed)), "kore-native")
        XCTAssertEqual(Keychain.serviceName(for: released, signedAs: CodeSignature(signingInformation: nil)), "kore-native")
        XCTAssertEqual(CodeSignature(signingInformation: [:]), .team)
        XCTAssertEqual(CodeSignature(signingInformation: [kSecCodeInfoUnique as String: hash]), .build("0aff"))
    }

    func testEachCompileWithoutATeamHasAServiceOfItsOwn() {
        let test = AppBuild(updateKey: nil)
        let services = [CodeSignature.team, .build("0a"), .build("ff")].map { Keychain.serviceName(for: test, signedAs: $0) }
        XCTAssertEqual(Set(services + ["kore-native", "kore"]).count, 5)
    }

    private func item(_ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
}
