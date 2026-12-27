import Foundation
import Observation

/// Every conversation, kept as one JSON file each under Application Support
/// (never in the vault: chats are not notes until the user saves one).
@MainActor
@Observable
final class ChatHistory {
    private(set) var conversations: [Conversation] = []
    /// The chats just deleted, oldest first: Undo brings all of them back
    /// until `undoTime` has passed since the last one.
    private(set) var deleted: [Conversation] = []
    /// What to say while Undo can bring them back; nil when there is nothing to undo.
    var deletedNotice: String? {
        deleted.isEmpty ? nil : deleted.count == 1 ? "Chat deleted" : "\(deleted.count) chats deleted"
    }
    @ObservationIgnored var undoTime: Duration = .seconds(8)
    @ObservationIgnored private var ending: Task<Void, Never>?

    /// Every read and write of the files, in the order they were asked for: a
    /// chat deleted right after a save stays deleted.
    nonisolated private static let disk = DispatchQueue(label: "app.kore.chats", qos: .userInitiated)
    nonisolated private static let folder: URL = DemoChats.folder ?? {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Chats", isDirectory: true)
    }()

    init() {
        _ = Self.finishedLastDeletion
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        conversations = Self.disk.sync { Self.files("json").compactMap(Self.read) }.sorted { $0.updated > $1.updated }
    }

    func conversation(_ id: UUID) -> Conversation? { conversations.first { $0.id == id } }

    func save(_ conversation: Conversation) {
        guard !conversation.messages.isEmpty else { return }
        conversations.removeAll { $0.id == conversation.id }
        conversations.insert(conversation, at: 0)
        conversations.sort { $0.updated > $1.updated }
        let url = Self.file(conversation.id)
        let data = try? JSONEncoder().encode(conversation)
        Self.disk.async { try? data?.write(to: url, options: .atomic) }
    }

    /// Puts a conversation on disk before it returns, for a move that must
    /// know it is there; a history opened after that has it.
    nonisolated static func store(_ conversation: Conversation) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(conversation)
        try disk.sync { try data.write(to: file(conversation.id), options: .atomic) }
    }

    /// The conversations on disk.
    nonisolated static func storedIDs() -> Set<UUID> {
        Set(disk.sync { files("json") }.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) })
    }

    /// Adds conversations from elsewhere (the Kore app's saved chats, a
    /// restored backup), keeping the one already here when an id repeats.
    func adopt(_ found: [Conversation]) {
        let known = Set((conversations + deleted).map(\.id))
        for conversation in found where !known.contains(conversation.id) { save(conversation) }
    }

    func setPinned(_ pinned: Bool, _ id: UUID) {
        guard var c = conversation(id) else { return }
        c.pinned = pinned
        save(c)
    }

    func rename(_ id: UUID, to title: String) {
        guard var c = conversation(id) else { return }
        c.title = title
        save(c)
    }

    // MARK: Delete and Undo

    /// Takes a chat out of the list. Its file is only set aside, and erased
    /// with its photos once Undo is over, or at the next launch.
    func delete(_ id: UUID) {
        guard let gone = conversation(id) else { return }
        conversations.removeAll { $0.id == id }
        deleted.append(gone)
        Self.disk.async {
            try? FileManager.default.removeItem(at: Self.setAside(id))
            try? FileManager.default.moveItem(at: Self.file(id), to: Self.setAside(id))
        }
        ending?.cancel()
        ending = Task { [undoTime] in
            try? await Task.sleep(for: undoTime)
            guard !Task.isCancelled else { return }
            let over = deleted
            deleted = []
            Self.disk.async { over.forEach(Self.erase) }
        }
    }

    /// Brings back every chat Undo still holds.
    func undoDelete() {
        ending?.cancel()
        let back = deleted
        deleted = []
        conversations = (conversations + back).sorted { $0.updated > $1.updated }
        // Written again rather than moved back: whatever became of the file set
        // aside, the chat on screen is on disk.
        Self.disk.async {
            for chat in back where (try? JSONEncoder().encode(chat).write(to: Self.file(chat.id), options: .atomic)) != nil {
                try? FileManager.default.removeItem(at: Self.setAside(chat.id))
            }
        }
    }

    /// Kore was closed while Undo was still up: those chats go now. Once, as
    /// the app starts: later ones may still be waiting in another history.
    nonisolated private static let finishedLastDeletion: Void = finishDeletions()

    /// Erases the chats set aside. One whose own file is there too was brought
    /// back just as Kore closed: it stays, with its photos.
    nonisolated static func finishDeletions() {
        disk.async {
            for chat in files(asideExtension).compactMap(read) {
                if FileManager.default.fileExists(atPath: file(chat.id).path) {
                    try? FileManager.default.removeItem(at: setAside(chat.id))
                } else {
                    erase(chat)
                }
            }
        }
    }

    nonisolated private static func erase(_ chat: Conversation) {
        ChatImages.remove(chat.messages.flatMap { $0.images ?? [] })
        ChatFiles.remove(chat.messages.flatMap { $0.files ?? [] })
        for url in [setAside(chat.id), file(chat.id)] { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: Files

    nonisolated private static let asideExtension = "deleted"
    nonisolated private static func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }
    nonisolated private static func setAside(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + "." + asideExtension) }

    nonisolated private static func files(_ ext: String) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == ext }
    }

    nonisolated private static func read(_ url: URL) -> Conversation? {
        try? JSONDecoder().decode(Conversation.self, from: Data(contentsOf: url))
    }
}
