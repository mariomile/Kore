import XCTest
@testable import Kore_Native

/// The whole move from the old iPhone app, in the app, on a handoff folder
/// of our own: what comes in, what stays as it was, and when it must stop.
@MainActor
final class TauriMoveTests: XCTestCase {
    private var container = URL.temporaryDirectory
    private var defaults = UserDefaults()
    private let suite = "kore-move-\(UUID().uuidString)"
    private var savedCloud: CloudAccess?
    private var savedPairing: String?
    private var accounts: [String] = []
    private var vaults: Set<String> = []

    override func setUp() async throws {
        container = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        savedCloud = CloudAccess.saved
        savedPairing = KoreCloudSync.pairedVaultID
        CloudAccess.saved = nil
        vaults = Set(VaultLibrary.deviceVaults().map(\.id))
        let ids = [TauriHandoffFixture.chatID, TauriHandoffFixture.icloudChatID].compactMap(UUID.init)
        ids.forEach { ChatHistory().delete($0) }
    }

    override func tearDown() async throws {
        CloudAccess.saved = savedCloud
        if let savedPairing { KoreCloudSync.pair(vaultID: savedPairing) }
        for account in accounts { Keychain.setString(nil, account) }
        for entry in VaultLibrary.deviceVaults() where !vaults.contains(entry.id) {
            if let root = VaultLibrary.root(of: entry, documents: nil) { try? FileManager.default.removeItem(at: root) }
        }
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: container)
    }

    /// Keys the old app holds, forgotten here when the test ends.
    private func keys(_ values: [String: String]) -> () throws -> [String: String] {
        accounts += values.keys
        return { values }
    }

    private func device(_ url: String = "https://kore.example.invalid", root: String = TauriHandoffFixture.vaultRoot) -> String {
        #"{"url":"\#(url)","key":"dev_1","deviceId":"d1","vaultRoot":"\#(root)"}"#
    }

    private func waiting() throws -> TauriHandoff { try XCTUnwrap(TauriHandoff.waiting(in: container)) }

    private func root(named name: String) throws -> URL {
        let entry = try XCTUnwrap(VaultLibrary.deviceVaults().first { $0.name == name })
        return try XCTUnwrap(VaultLibrary.root(of: entry, documents: nil))
    }

    // MARK: The move

    func testEverythingTheOldAppHadIsHereWhenItIsDone() async throws {
        let provider = "move-\(UUID().uuidString)", key = AIStore.keyAccount(provider)
        let fixture = try TauriHandoffFixture(container: container, left: 3, settings: [
            "dateFormat": "dmy", "taskReminders": true,
            "aiProviders": [["id": provider, "provider": "openai-compatible", "model": "m1", "baseUrl": "https://\(provider).invalid/v1", "keyHint": "abcde"]],
        ])
        addTeardownBlock { await MainActor.run { AIStore.shared.remove(provider) } }
        let move = TauriMove(try waiting(), defaults: defaults, keys: keys([key: "sk-old", "kore-cloud-device": device()]))
        XCTAssertEqual(move.lines.map(\.value), [fixture.vaultName, "2", "2", "", "1"])

        let session = VaultSession()
        await move.run(in: session)
        XCTAssertEqual(move.phase, .done)
        XCTAssertEqual(move.finished, Set(TauriMove.Line.allCases))
        XCTAssertEqual(move.withoutKey, [])

        // Its vault, open, with the files no other place held.
        let root = try root(named: fixture.vaultName)
        XCTAssertEqual(session.entry?.name, fixture.vaultName)
        XCTAssertEqual(try String(contentsOf: root.appending(path: "notes/Diary.md"), encoding: .utf8), "---\nprivate: true\n---\n# Diary\n\nOnly on this iPhone.\n")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "audio-memos/memo.m4a").path))
        // Kore Cloud, on that vault.
        XCTAssertEqual(CloudAccess.saved?.key, "dev_1")
        XCTAssertEqual(KoreCloudSync.pairedVaultID, session.entry?.id)
        // Chats of both vaults, with what was attached.
        let history = ChatHistory()
        let chat = try XCTUnwrap(history.conversation(XCTUnwrap(UUID(uuidString: TauriHandoffFixture.chatID))))
        XCTAssertEqual(chat.messages.map(\.text), ["What now?", "Ship it."])
        XCTAssertEqual(chat.messages[0].images?.first.flatMap(ChatImages.data), Data("photo".utf8))
        XCTAssertEqual(chat.messages[0].files?.count, 1)
        XCTAssertNotNil(history.conversation(try XCTUnwrap(UUID(uuidString: TauriHandoffFixture.icloudChatID))))
        // Settings and keys.
        XCTAssertEqual(defaults.string(forKey: "dateFormat"), "dmy")
        XCTAssertEqual(defaults.object(forKey: "taskReminders") as? Bool, true)
        XCTAssertEqual(AIStore.shared.provider(provider)?.model, "m1")
        XCTAssertEqual(Keychain.string(key), "sk-old")

        // The old app is told, the offer is gone, and the copy goes at the next launch.
        XCTAssertTrue(FileManager.default.fileExists(atPath: container.appending(path: "tauri-handoff-imported.json").path))
        XCTAssertNil(TauriHandoff.waiting(in: container))
        TauriHandoff.tidy(container)
        XCTAssertFalse(FileManager.default.fileExists(atPath: container.appending(path: "tauri-handoff").path))
    }

    /// Fixtures/tauri-handoff was written by the old app's own code
    /// (`write_handoff` in native_handoff.rs) from a small vault, so the two
    /// halves are checked against each other and not against our copy of it.
    func testBringsInAFolderTheOldAppWrote() async throws {
        let written = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Fixtures/tauri-handoff")
        try FileManager.default.copyItem(at: written, to: container.appending(path: "tauri-handoff"))
        let move = TauriMove(try waiting(), defaults: defaults, keys: keys(["kore-cloud-device": device()]))
        await move.run(in: VaultSession())
        XCTAssertEqual(move.phase, .done)

        let root = try root(named: "Written by Tauri")
        for path in ["notes/Diary.md", "audio-memos/memo.m4a", ".kore.json", ".trash/Gone.md"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: path).path), path)
        }
        let chat = try XCTUnwrap(ChatHistory().conversation(XCTUnwrap(UUID(uuidString: TauriHandoffFixture.chatID))))
        XCTAssertEqual(chat.messages.map(\.text), ["What now?", "Ship it."])
        XCTAssertEqual(chat.messages[0].images?.first.flatMap(ChatImages.data), Data("photo".utf8))
        XCTAssertEqual(defaults.string(forKey: "dateFormat"), "dmy")
    }

    func testAMoveCutShortGoesOnInTheSameVault() async throws {
        let fixture = try TauriHandoffFixture(container: container)
        let index = container.appending(path: "tauri-handoff/settings.json"), whole = try Data(contentsOf: index)
        let session = VaultSession()

        let locked = TauriMove(try waiting(), defaults: defaults) { throw TauriKeychain.Failure.unavailable(errSecInteractionNotAllowed) }
        await locked.run(in: session)
        XCTAssertEqual(locked.phase, .failed(TauriMoveError.keysUnavailable.localizedDescription))
        XCTAssertNotNil(TauriHandoff.waiting(in: container), "a failed move is still on offer")

        for _ in 0..<2 {
            try? FileManager.default.removeItem(at: container.appending(path: "tauri-handoff-imported.json"))
            try whole.write(to: index)
            let move = TauriMove(try waiting(), defaults: defaults, keys: keys([:]))
            await move.run(in: session)
            XCTAssertEqual(move.phase, .done)
        }
        XCTAssertEqual(VaultLibrary.deviceVaults().filter { $0.name.hasPrefix(fixture.vaultName) }.count, 1)
        XCTAssertEqual(try TauriFiles.paths(in: root(named: fixture.vaultName)).filter { $0.contains("old Kore") }, [])
    }

    func testAKeyTheOldAppHadLostIsNamed() async throws {
        let provider = "move-\(UUID().uuidString)"
        _ = try TauriHandoffFixture(container: container, settings: [
            "aiProviders": [["id": provider, "provider": "openai-compatible", "model": "m1", "baseUrl": "https://\(provider).invalid/v1", "keyHint": "abcde"]],
        ])
        addTeardownBlock { await MainActor.run { AIStore.shared.remove(provider) } }
        let move = TauriMove(try waiting(), defaults: defaults, keys: keys([:]))
        await move.run(in: VaultSession())
        XCTAssertEqual(move.phase, .done)
        XCTAssertEqual(move.withoutKey, ["OpenAI-compatible"])
    }

    // MARK: When it must stop

    func testStopsWhenPartOfTheCopyIsMissing() async throws {
        _ = try TauriHandoffFixture(container: container)
        try FileManager.default.removeItem(at: container.appending(path: "tauri-handoff/vaults/0/notes/Diary.md"))
        try await expect(.incomplete, keys: [:])
    }

    func testAFolderTakenBackMeanwhileIsNeverMarkedAsMoved() throws {
        _ = try TauriHandoffFixture(container: container)
        let handoff = try waiting()
        try FileManager.default.removeItem(at: handoff.folder)
        XCTAssertThrowsError(try handoff.markImported())
        XCTAssertFalse(FileManager.default.fileExists(atPath: container.appending(path: "tauri-handoff-imported.json").path))
    }

    func testStopsWhenKoreCloudHoldsNotesAndItsKeyIsGone() async throws {
        _ = try TauriHandoffFixture(container: container, left: 1)
        try await expect(.cloudMissing, keys: [:])
    }

    func testStopsWhenThisAppHasAnotherKoreCloud() async throws {
        CloudAccess.saved = CloudAccess(url: "https://mine.invalid", key: "k", deviceId: "d", deviceName: "iPhone")
        _ = try TauriHandoffFixture(container: container)
        try await expect(.otherCloud(here: "mine.invalid"), keys: ["kore-cloud-device": device()])
        XCTAssertEqual(CloudAccess.saved?.key, "k")
    }

    private func expect(_ error: TauriMoveError, keys values: [String: String]) async throws {
        let move = TauriMove(try waiting(), defaults: defaults, keys: keys(values))
        await move.run(in: VaultSession())
        XCTAssertEqual(move.phase, .failed(error.localizedDescription))
        XCTAssertNotNil(TauriHandoff.waiting(in: container))
    }

    // MARK: What is here stays

    func testAFileThatDiffersStaysBesideTheOneHere() throws {
        let old = container.appending(path: "old"), here = container.appending(path: "here")
        try TauriHandoffFixture.write("same", to: old.appending(path: "a.md"))
        try TauriHandoffFixture.write("same", to: here.appending(path: "a.md"))
        try TauriHandoffFixture.write("theirs", to: old.appending(path: "daily/2026-12-21.md"))
        try TauriHandoffFixture.write("mine", to: here.appending(path: "daily/2026-12-21.md"))
        try TauriHandoffFixture.write(#"{"pinned":["x"],"theirs":1,"integrations":{"granola":{"folder":"G"},"readwise":{"folder":"old"}}}"#, to: old.appending(path: ".kore.json"))
        try TauriHandoffFixture.write(#"{"pinned":["y"],"integrations":{"readwise":{"folder":"R"}}}"#, to: here.appending(path: ".kore.json"))

        try TauriHandoffFixture.write("deleted", to: old.appending(path: ".kore/trash/gone.md"))

        XCTAssertEqual(Set(try TauriFiles.bring(from: old, into: here)), ["daily/2026-12-21 (old Kore).md", ".trash/gone.md"])
        XCTAssertEqual(try TauriFiles.bring(from: old, into: here), [], "running it again adds nothing")
        XCTAssertEqual(try String(contentsOf: here.appending(path: "daily/2026-12-21.md"), encoding: .utf8), "mine")
        let settings = try ConnectorSettingsStore.readVaultFile(root: here)
        XCTAssertEqual(settings["pinned"] as? [String], ["y"])
        XCTAssertEqual(settings["theirs"] as? Int, 1)
        XCTAssertEqual(settings["integrations"] as? [String: [String: String]], ["granola": ["folder": "G"], "readwise": ["folder": "R"]])
    }

    func testKeysSetUpHereStayAndSignInsAreNeverMixed() {
        let old = ["ai-api-key:a": "old", "ai-api-key:b": "old", "github-auth": "", "chatgpt-plan-session": "old", "chatgpt-plan-host-id": "old", "kore-cloud-device": "old"]
        let here = ["ai-api-key:a": "mine"]
        XCTAssertEqual(TauriSecrets.missing(from: old) { here[$0] },
                       ["ai-api-key:b": "old", "chatgpt-plan-session": "old", "chatgpt-plan-host-id": "old"])
        let signedIn = here.merging(["chatgpt-plan-session": "mine"]) { $1 }
        XCTAssertEqual(TauriSecrets.missing(from: old) { signedIn[$0] }, ["ai-api-key:b": "old"])
    }

    func testAChoiceMadeHereWinsAndAnUnknownOneIsLeftOut() {
        defaults.set("iso", forKey: "dateFormat")
        TauriPhoneSettings.stored(["dateFormat": "dmy", "timeFormat": "sundial", "weekStartDay": "sunday", "editorSpellCheck": false], defaults)
        XCTAssertEqual(defaults.string(forKey: "dateFormat"), "iso")
        XCTAssertNil(defaults.string(forKey: "timeFormat"))
        XCTAssertEqual(defaults.string(forKey: "weekStartDay"), "sunday")
        XCTAssertEqual(defaults.object(forKey: "editor.spellCheck") as? Bool, false)
    }

    func testAnICloudPairingIsNotTheVaultsKoreCloud() {
        XCTAssertNotNil(TauriSecrets.cloud(in: ["kore-cloud-device": device()]))
        XCTAssertNil(TauriSecrets.cloud(in: ["kore-cloud-device": device(root: "/private/var/mobile/Library/Mobile Documents/iCloud~app~kore/Documents/Kore")]))
    }
}
