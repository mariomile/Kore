import XCTest
@testable import Kore_Native

/// Backups as Tauri's src-tauri/src/db/backup.rs tests them: a Kore app
/// archive restores into a new vault with its chats and paused automations,
/// a Native backup carries its chats and automations both ways, and an
/// archive with a link restores nothing.
final class VaultBackupTests: XCTestCase {
    private let fm = FileManager.default
    private var scratch: URL!
    private var sinkFolder: URL { scratch.appending(path: "sink") }

    override func setUpWithError() throws {
        scratch = fm.temporaryDirectory.appending(path: "backup-\(UUID().uuidString)")
        try fm.createDirectory(at: scratch.appending(path: "sink"), withIntermediateDirectories: true)
        try fm.createDirectory(at: scratch.appending(path: "restore"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: scratch) }

    /// Writes into the test's own folder, never the user's chats.
    private var sink: ChatFileSink {
        let folder = sinkFolder
        return ChatFileSink(
            image: { data, ext in
                let name = UUID().uuidString + "." + ext
                return (try? data.write(to: folder.appending(path: name))).map { name }
            },
            file: { data, name, mediaType in
                let stored = UUID().uuidString + ".bin"
                return (try? data.write(to: folder.appending(path: stored))).map { ChatFileRef(file: stored, name: name, mediaType: mediaType) }
            })
    }

    private func write(_ text: String, _ path: String, in root: URL) throws {
        let url = root.appending(path: path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func zip(_ folder: URL, to archive: URL, links: Bool = false) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-r", "-q"] + (links ? ["-y"] : []) + [archive.path(percentEncoded: false), "."]
        process.currentDirectoryURL = folder
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    /// A Kore app (Tauri) backup: a note, the index snapshot with one chat
    /// whose question carried a photo, and one automation.
    private func tauriArchive() throws -> URL {
        let source = scratch.appending(path: "tauri")
        try write("# Hello\n", "notes/hello.md", in: source)
        try write("# Perché\n", "notes/Perché così.md", in: source)
        try write("image", ".kore/chat-attachments/conv/photo.png", in: source)
        let automation: [String: Any] = [
            "id": "11111111-1111-4111-8111-111111111111", "name": "Morning", "prompt": "Plan my day",
            "graphRoot": "/Users/someone/Old vault", "enabled": true, "lastRunMs": 1_700_000_000_000,
            "schedule": ["kind": "daily", "time": "08:30"],
        ]
        try JSONSerialization.data(withJSONObject: ["version": 1, "automations": [automation]])
            .write(to: source.appending(path: VaultBackup.tauriManifest))
        // Closed before zipping, so no journal rides along.
        try SQLite(source.appending(path: VaultBackup.tauriDatabase), readOnly: false).script("""
        CREATE TABLE chat_conversations (id TEXT PRIMARY KEY NOT NULL, title TEXT NOT NULL, created_ms INTEGER NOT NULL, updated_ms INTEGER NOT NULL);
        CREATE TABLE chat_messages (id TEXT PRIMARY KEY NOT NULL, conversation_id TEXT NOT NULL, seq INTEGER NOT NULL, user_text TEXT NOT NULL,
          attachments TEXT NOT NULL, parts TEXT NOT NULL, response_messages TEXT NOT NULL, created_ms INTEGER NOT NULL);
        INSERT INTO chat_conversations VALUES ('conv', 'Budget', 1700000000000, 1700000100000);
        INSERT INTO chat_messages VALUES ('turn-1', 'conv', 0, 'What did we spend?',
          '[{"id":"a","name":"photo.png","mediaType":"image/png","path":".kore/chat-attachments/conv/photo.png"}]',
          '[{"kind":"tool","call":{"tool":"search","toolCallId":"t","query":"budget"},"result":null,"error":null},{"kind":"text","text":"About 40 euros."}]',
          '[]', 1700000000000);
        """)
        let archive = scratch.appending(path: "marioverse-2026-12-21.zip")
        try zip(source, to: archive)
        return archive
    }

    func testAKoreAppBackupRestoresNotesChatsAndPausedAutomations() throws {
        let parent = scratch.appending(path: "restore")
        let restored = try VaultBackup.restore(try tauriArchive(), into: parent, sink: sink)

        XCTAssertEqual(restored.root.lastPathComponent, "marioverse")
        XCTAssertEqual(try String(contentsOf: restored.root.appending(path: "notes/hello.md"), encoding: .utf8), "# Hello\n")
        XCTAssertEqual(try String(contentsOf: restored.root.appending(path: "notes/Perché così.md"), encoding: .utf8), "# Perché\n")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: parent.path(percentEncoded: false)), ["marioverse"])

        XCTAssertEqual(restored.conversations.count, 1)
        let chat = try XCTUnwrap(restored.conversations.first)
        XCTAssertEqual(chat.title, "Budget")
        XCTAssertEqual(chat.messages.map(\.role), [.user, .assistant])
        XCTAssertEqual(chat.messages[0].text, "What did we spend?")
        let photo = try XCTUnwrap(chat.messages[0].images?.first)
        XCTAssertEqual(try Data(contentsOf: sinkFolder.appending(path: photo)), Data("image".utf8))
        XCTAssertEqual(chat.messages[1].text, "About 40 euros.")
        XCTAssertEqual(chat.messages[1].activity.map(\.tool), ["search_notes"])
        // Read again, the same chat keeps its id, so it is adopted once.
        XCTAssertEqual(TauriChats.read(root: restored.root, sink: sink)?.map(\.id), [chat.id])

        let routine = try XCTUnwrap(restored.routines.first)
        XCTAssertEqual(routine.name, "Morning")
        XCTAssertFalse(routine.enabled)
        XCTAssertNil(routine.lastRun)
        XCTAssertEqual(routine.vaultRoot, restored.root.standardizedFileURL.path)
        XCTAssertNotEqual(routine.id, UUID(uuidString: "11111111-1111-4111-8111-111111111111"))
    }

    func testARestoreNeverTakesAnExistingFolder() throws {
        let parent = scratch.appending(path: "restore")
        try fm.createDirectory(at: parent.appending(path: "marioverse"), withIntermediateDirectories: true)
        let restored = try VaultBackup.restore(try tauriArchive(), into: parent, sink: sink)
        XCTAssertEqual(restored.root.lastPathComponent, "marioverse 2")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: parent.appending(path: "marioverse").path(percentEncoded: false)), [])
    }

    func testAnArchiveWithALinkRestoresNothing() throws {
        let source = scratch.appending(path: "linked")
        try write("# A\n", "A.md", in: source)
        try fm.createSymbolicLink(atPath: source.appending(path: "escape").path(percentEncoded: false), withDestinationPath: "/etc")
        let archive = scratch.appending(path: "linked.zip")
        try zip(source, to: archive, links: true)
        let parent = scratch.appending(path: "restore")
        XCTAssertThrowsError(try VaultBackup.restore(archive, into: parent, sink: sink))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: parent.path(percentEncoded: false)), [])
    }

    func testANativeBackupCarriesItsChatsAndAutomationsBothWays() throws {
        let vault = scratch.appending(path: "Work")
        try write("# Plan\n", "Projects/Plan.md", in: vault)
        // Names a Mac allows come back as they were.
        let odd = ["Perché così.md", #"AC\DC [live].md"#, "Idee 💡.md"]
        for name in odd { try write(name, name, in: vault) }
        try write("[core]\n", ".git/config", in: vault)
        let photo = "old-photo.jpg"
        var question = ChatMessage(role: .user, text: "Hi")
        question.images = [photo]
        let conversation = Conversation(title: "Hello", messages: [question, ChatMessage(role: .assistant, text: "Hello!")])
        var routine = Routine(vaultRoot: vault.standardizedFileURL.path, name: "Weekly", agentSlug: nil, prompt: "Review", schedule: .weekly(weekday: 0, time: "17:00"))
        routine.inFlight = .now
        let archive = scratch.appending(path: "Work backup 2026-12-21.zip")

        try VaultBackup.export(vault, to: archive, conversations: [conversation], routines: [routine],
                               image: { $0 == photo ? Data("jpeg".utf8) : nil }, file: { _ in nil })
        let restored = try VaultBackup.restore(archive, into: scratch.appending(path: "restore"), sink: sink)

        XCTAssertEqual(restored.root.lastPathComponent, "Work")
        XCTAssertEqual(try String(contentsOf: restored.root.appending(path: "Projects/Plan.md"), encoding: .utf8), "# Plan\n")
        for name in odd { XCTAssertEqual(try String(contentsOf: restored.root.appending(path: name), encoding: .utf8), name) }
        XCTAssertFalse(fm.fileExists(atPath: restored.root.appending(path: ".git").path(percentEncoded: false)))
        XCTAssertFalse(fm.fileExists(atPath: restored.root.appending(path: VaultBackup.nativeFolder).path(percentEncoded: false)))
        let chat = try XCTUnwrap(restored.conversations.first)
        XCTAssertEqual(chat.id, conversation.id)
        XCTAssertEqual(chat.messages.map(\.text), ["Hi", "Hello!"])
        let stored = try XCTUnwrap(chat.messages[0].images?.first)
        XCTAssertNotEqual(stored, photo)
        XCTAssertEqual(try Data(contentsOf: sinkFolder.appending(path: stored)), Data("jpeg".utf8))
        let back = try XCTUnwrap(restored.routines.first)
        XCTAssertEqual(back.name, "Weekly")
        XCTAssertFalse(back.enabled)
        XCTAssertNil(back.inFlight)
        XCTAssertEqual(back.vaultRoot, restored.root.standardizedFileURL.path)
    }

    func testABackupWhoseChatsCantBeReadRestoresNothing() throws {
        let source = scratch.appending(path: "broken")
        try write("# A\n", "A.md", in: source)
        try write(#"{"version":1,"automations":[]}"#, VaultBackup.tauriManifest, in: source)
        try write("not a database", VaultBackup.tauriDatabase, in: source)
        let archive = scratch.appending(path: "broken.zip")
        try zip(source, to: archive)
        let parent = scratch.appending(path: "restore")
        XCTAssertThrowsError(try VaultBackup.restore(archive, into: parent, sink: sink))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: parent.path(percentEncoded: false)), [])
    }

    func testAnExportReplacesTheBackupOfTheSameName() throws {
        let vault = scratch.appending(path: "Twice")
        let archive = scratch.appending(path: "Twice.zip")
        try write("one", "A.md", in: vault)
        try VaultBackup.export(vault, to: archive, conversations: [], routines: [])
        try write("two", "A.md", in: vault)
        try VaultBackup.export(vault, to: archive, conversations: [], routines: [])
        let restored = try VaultBackup.restore(archive, into: scratch.appending(path: "restore"), sink: sink)
        XCTAssertEqual(try String(contentsOf: restored.root.appending(path: "A.md"), encoding: .utf8), "two")
    }

    func testAnExportInsideTheVaultIsRefused() throws {
        let vault = scratch.appending(path: "Inside")
        try write("# A\n", "A.md", in: vault)
        XCTAssertThrowsError(try VaultBackup.export(vault, to: vault.appending(path: "b.zip"), conversations: [], routines: []))
        XCTAssertFalse(fm.fileExists(atPath: vault.appending(path: "b.zip").path(percentEncoded: false)))
    }

    func testABackupsNameSuggestsTheVaultsName() {
        XCTAssertEqual(VaultBackup.name(of: URL(fileURLWithPath: "/x/marioverse-2026-12-21.zip")), "marioverse")
        XCTAssertEqual(VaultBackup.name(of: URL(fileURLWithPath: "/x/notes 2024.zip")), "notes 2024")
        XCTAssertEqual(VaultBackup.name(of: URL(fileURLWithPath: "/x/Work backup 2026-12-21.zip")), "Work")
    }
}
