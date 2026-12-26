import Foundation
@testable import Kore_Native

/// A handoff folder as Kore (Tauri) for iPhone writes it
/// (apps/desktop/src-tauri/src/native_handoff.rs, migration 0008): the
/// iPhone's own vault with two private files, one chat with a photo and a
/// text file, an iCloud vault that hands over a chat alone, and one whose
/// index is from before chats: an empty database.
struct TauriHandoffFixture {
    static let chatID = "5B0C9C5E-0B52-4E50-9F5B-6C2B8C0F1A01"
    static let icloudChatID = "5B0C9C5E-0B52-4E50-9F5B-6C2B8C0F1A02"
    static let vaultRoot = "/var/mobile/Containers/Data/Application/OLD/Documents/Kore"

    let container: URL
    let vaultName: String

    /// `left`: how many files the old app left out, since Kore Cloud has them.
    init(container: URL, vaultName: String = "Move \(UUID().uuidString.prefix(8))", left: Int = 0, settings: [String: Any] = [:]) throws {
        self.container = container
        self.vaultName = vaultName
        let handoff = container.appending(path: "tauri-handoff")
        let own = handoff.appending(path: "vaults/0"), icloud = handoff.appending(path: "vaults/1")

        try Self.write("---\nprivate: true\n---\n# Diary\n\nOnly on this iPhone.\n", to: own.appending(path: "notes/Diary.md"))
        try Self.write("memo", to: own.appending(path: "audio-memos/memo.m4a"))
        try Self.write("photo", to: own.appending(path: ".kore/chat-attachments/a.png"))
        try Self.write("words", to: own.appending(path: ".kore/chat-attachments/b.txt"))
        try Self.chat(Self.chatID, title: "Plans", in: own, attachments: """
        [{"id":"1","name":"a.png","mediaType":"image/png","path":".kore/chat-attachments/a.png"},
         {"id":"2","name":"b.txt","mediaType":"text/plain","path":".kore/chat-attachments/b.txt"}]
        """)
        try Self.chat(Self.icloudChatID, title: "From iCloud", in: icloud, attachments: "[]")

        let before = handoff.appending(path: "vaults/2/.kore")
        try FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
        try SQLite(before.appending(path: "index.sqlite"), readOnly: false).script("VACUUM")

        let manifest = TauriHandoff.Manifest(version: 1, createdMs: 1_766_300_000_000, vaults: [
            .init(name: vaultName, folder: "vaults/0", conversations: 1, messages: 1, chatAttachments: 2, files: 2, left: left),
            .init(name: "Cloudy", folder: "vaults/1", conversations: 1, messages: 1, chatAttachments: 0, files: 0, left: 0),
            .init(name: "Early", folder: "vaults/2", conversations: 0, messages: 0, chatAttachments: 0, files: 0, left: 0),
        ])
        try JSONSerialization.data(withJSONObject: settings).write(to: handoff.appending(path: "settings.json"))
        try JSONEncoder().encode(manifest).write(to: handoff.appending(path: "handoff.json"))
    }

    static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private static func chat(_ id: String, title: String, in vault: URL, attachments: String) throws {
        try FileManager.default.createDirectory(at: vault.appending(path: ".kore"), withIntermediateDirectories: true)
        let database = try SQLite(TauriChats.database(vault), readOnly: false)
        try database.script("""
        CREATE TABLE chat_conversations (id TEXT PRIMARY KEY NOT NULL, title TEXT NOT NULL, created_ms INTEGER NOT NULL, updated_ms INTEGER NOT NULL);
        CREATE TABLE chat_messages (id TEXT PRIMARY KEY NOT NULL, conversation_id TEXT NOT NULL REFERENCES chat_conversations(id) ON DELETE CASCADE, seq INTEGER NOT NULL, user_text TEXT NOT NULL, attachments TEXT NOT NULL, parts TEXT NOT NULL, response_messages TEXT NOT NULL, created_ms INTEGER NOT NULL);
        INSERT INTO chat_conversations VALUES ('\(id)', '\(title)', 1766300000000, 1766300001000);
        INSERT INTO chat_messages VALUES ('\(id)-1', '\(id)', 0, 'What now?', '\(attachments)', '[{"kind":"text","text":"Ship it."}]', '[]', 1766300000000);
        """)
    }
}
