import Foundation
import Observation
import os

/// The words typed in each chat and not sent yet. They outlive the chat's page
/// and the app, as Kore T's composer keeps its draft while the chat is closed.
@MainActor
@Observable
final class ChatDrafts {
    /// The app's own; a demo chat's words are gone with the app.
    static let shared = ChatDrafts(file: DemoEngine.on || DemoChats.folder != nil ? nil
        : URL.applicationSupportDirectory.appendingPathComponent("Chat drafts.json"), chats: ChatHistory.storedIDs())

    /// The chat a draft belongs to.
    enum Slot: Hashable {
        /// A chat with nothing asked yet, whichever it is.
        case new
        /// The same, opened to change the live page at this path.
        case page(String)
        case chat(UUID)

        fileprivate var key: String {
            switch self {
            case .new: "new"
            case .page(let path): "page:" + path
            case .chat(let id): id.uuidString
            }
        }
    }

    private struct Stored: Codable {
        var words: [String: String]
        var open: UUID?
    }

    @ObservationIgnored private let file: URL?
    private var words: [String: String] = [:]
    /// The chat to come back to: it was on screen with words not sent.
    @ObservationIgnored private(set) var open: UUID?
    @ObservationIgnored private var saving: Task<Void, Never>?
    nonisolated private static let log = Logger(subsystem: "app.kore.native", category: "chat-drafts")
    /// Reads and writes in the order they were asked for.
    nonisolated private static let disk = DispatchQueue(label: "app.kore.chat-drafts", qos: .userInitiated)

    /// `chats` are the ones in the history: words of any other are let go.
    init(file: URL?, chats: Set<UUID>) {
        self.file = file
        guard let file, let data = Self.disk.sync(execute: { try? Data(contentsOf: file) }),
              let read = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        open = read.open
        words = read.words.filter { key, _ in UUID(uuidString: key).map(chats.contains) ?? true }
    }

    subscript(slot: Slot) -> String {
        get { words[slot.key] ?? "" }
        set {
            words[slot.key] = newValue.isEmpty ? nil : newValue
            show(slot)
        }
    }

    /// `slot` is the chat on screen.
    func show(_ slot: Slot) {
        if case .chat(let id) = slot, words[slot.key] != nil { open = id } else { open = nil }
        saveSoon()
    }

    /// Once the typing rests: a key never waits for the disk.
    private func saveSoon() {
        guard file != nil else { return }
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { save() }
        }
    }

    /// The app is about to quit or be put away: what was just typed is on disk
    /// when this returns.
    func flush() {
        guard file != nil else { return }
        save()
        Self.disk.sync {}
    }

    private func save() {
        saving?.cancel()
        guard let file, let data = try? JSONEncoder().encode(Stored(words: words, open: open)) else { return }
        Self.disk.async {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
            } catch {
                // On screen they still are: the next change tries again.
                Self.log.error("Chat drafts not saved: \(error.localizedDescription)")
            }
        }
    }
}
