import Security
import XCTest
@testable import Kore_Native

/// A test build beside the Kore the person uses, as this test's host is:
/// what that Kore keeps stays its own, and no vault opened here syncs with
/// its Kore Cloud.
@MainActor
final class AppBuildTests: XCTestCase {
    /// An entry no Kore uses: no real key is read or changed here.
    private let account = "test-\(UUID().uuidString)"

    override func tearDown() async throws {
        Keychain.setString(nil, account)
        for service in ["kore-native", "kore"] { SecItemDelete(item(service) as CFDictionary) }
        let settled = AppBuild.current.own("kore.mac.keychainSettled")
        UserDefaults.standard.set(UserDefaults.standard.stringArray(forKey: settled)?.filter { $0 != account }, forKey: settled)
    }

    /// A released Kore finds the keys and the pairing of the version before it.
    func testOnlyAReleasedKoreHasThePersonsNames() {
        let released = AppBuild(updateKey: "key")
        XCTAssertEqual(["kore-native", "cloud.vault", "KoreCloud"].map(released.own), ["kore-native", "cloud.vault", "KoreCloud"])
        XCTAssertNotEqual(AppBuild(updateKey: nil).own("cloud.vault"), "cloud.vault")
        XCTAssertNotEqual(AppBuild(updateKey: "").own("cloud.vault"), "cloud.vault")
    }

    /// The Kore Cloud key, its owner key and the Cloudflare token among them.
    func testTheInstalledKoresKeysAreNeitherReadNorChanged() {
        file("theirs", in: "kore-native")
        file("the older app's", in: "kore")
        XCTAssertNil(Keychain.string(account))
        XCTAssertFalse(Keychain.exists(account))

        Keychain.setString("mine", account)
        XCTAssertEqual(Keychain.string(account), "mine")
        XCTAssertEqual(stored(in: "kore-native"), "theirs")
        Keychain.setString(nil, account)
        XCTAssertNil(Keychain.string(account))
        XCTAssertEqual(stored(in: "kore-native"), "theirs")
        XCTAssertEqual(stored(in: "kore"), "the older app's")
    }

    func testOnlyAVaultPairedByHandSyncs() throws {
        guard !AppBuild.current.isReleased else { return XCTFail("the entries below would be the person's own") }
        let (saved, paired) = (CloudAccess.saved, KoreCloudSync.pairedVaultID)
        let installed = UserDefaults.standard.string(forKey: "cloud.vault")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("made-up-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            CloudAccess.saved = saved
            UserDefaults.standard.set(paired, forKey: AppBuild.current.own("cloud.vault"))
            UserDefaults.standard.set(installed, forKey: "cloud.vault")
            try? FileManager.default.removeItem(at: root)
        }
        let store = VaultStore(vault: Vault(root: root), id: root.path)
        let access = CloudAccess(url: "https://kore-cloud.test", key: "k", deviceId: "d", deviceName: "Mac")
        CloudAccess.saved = access
        UserDefaults.standard.removeObject(forKey: AppBuild.current.own("cloud.vault"))

        XCTAssertFalse(KoreCloudSync(store: store).connected, "a key alone pairs no vault")
        XCTAssertNil(KoreCloudSync.pairedVaultID)

        KoreCloudSync.pair(vaultID: root.path)
        XCTAssertTrue(KoreCloudSync(store: store).connected, "paired by hand, it syncs")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "cloud.vault"), installed, "the installed Kore's pairing stands")
        // Disconnecting erases every record in this folder.
        XCTAssertFalse(CloudSyncState.folder(for: access, vault: root).pathComponents.contains("KoreCloud"))
    }

    /// This test's host is a whole Kore: under the installed one's name it
    /// would open the person's vault, and write in it.
    func testTheInstalledKoresVaultIsNotTheOneATestBuildOpens() {
        guard !AppBuild.current.isReleased else { return XCTFail("a released build opens it") }
        XCTAssertEqual(AppBuild(updateKey: "key").own("kore.mac.vaultPath"), "kore.mac.vaultPath", "a released Kore finds its vault after an update")
        XCTAssertNotEqual(MacSession.vaultKey, "kore.mac.vaultPath")
    }

    /// `kore mcp` serves the newest vault of the released Kore's list: a folder
    /// a test opens there leaves the person's agents with an empty vault.
    func testAVaultATestBuildOpensIsNotTheOneTheAgentsRead() throws {
        let agents = RecentVaults.file(of: AppBuild(updateKey: "key"))
        XCTAssertEqual(agents.lastPathComponent, "recent-graphs.json", "the name apps/cli/src/graph.rs reads")
        guard !AppBuild.current.isReleased, RecentVaults.file != agents else { return XCTFail("the folder below would stand first in the person's list") }
        let before = try? Data(contentsOf: agents)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        MacSession().open(folder, remember: false)

        XCTAssertEqual(try RecentVaults.load(RecentVaults.file).first?.root, folder.standardizedFileURL.path)
        XCTAssertEqual(try? Data(contentsOf: agents), before, "the agents' list stands")
    }

    /// Setting one up uploads over the Worker of the installed Kore, with a new key.
    func testATestBuildInstallsNoWorker() async throws {
        guard !AppBuild.current.isReleased else { return XCTFail("a released build may") }
        let vault = Vault(root: FileManager.default.temporaryDirectory)
        do {
            // Refused before the empty token is looked at, so nothing is ever asked of Cloudflare.
            _ = try await KoreCloudSetup.activate(token: "", vault: vault) { _ in }
            XCTFail("it was set up")
        } catch {
            XCTAssertEqual(error.localizedDescription, "A test build can’t make a Kore Cloud. Use a pairing link.")
        }
    }

    // MARK: The login keychain, as another app sees it

    private func item(_ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private func file(_ value: String, in service: String) {
        let status = SecItemAdd(item(service).merging([kSecValueData as String: Data(value.utf8)]) { $1 } as CFDictionary, nil)
        XCTAssertEqual(status, errSecSuccess, "the login keychain takes an entry")
    }

    private func stored(in service: String) -> String? {
        var found: CFTypeRef?
        let query = item(service).merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess else { return nil }
        return (found as? Data).map { String(decoding: $0, as: UTF8.self) }
    }
}
