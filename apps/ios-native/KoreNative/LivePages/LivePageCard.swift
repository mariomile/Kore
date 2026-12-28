import SwiftUI

/// A page as the chat shows it on a card: its name, what it says now, and its
/// first rows small.
struct LivePageCard: Equatable, Sendable {
    let entry: LivePageEntry
    /// "4 projects, up to date"; nil until it has been opened once.
    var says: String?
    var rows: [LivePageSummary.Row] = []
    /// Its file is not in the vault any more.
    var isGone = false
}

extension VaultStore {
    func livePageCard(at path: String) async -> LivePageCard {
        let root = vault.root, index = vault.index, memory = LivePageMemory(page: path, vault: vaultID)
        return await Task.detached(priority: .userInitiated) {
            switch LivePageFile(headOf: root.appendingPathComponent(path)) {
            case nil: return LivePageCard(entry: LivePageEntry(unread: path), says: "Not in the vault any more", isGone: true)
            case .live(let manifest)?:
                var card = LivePageCard(entry: LivePageEntry(path: path, manifest))
                if let index, let look = try? LivePageDoor(root: root, index: index, reads: manifest.reads).look(day: NoteTemplates.isoDay(Date())),
                   let told = memory.summary(look) {
                    card.says = told.summary.text + (told.isCurrent ? ", up to date" : "")
                    card.rows = told.summary.rows
                }
                return card
            default: return LivePageCard(entry: LivePageEntry(unread: path))
            }
        }.value
    }
}

extension View {
    /// Keeps `card` what the page at `path` is: its file, the notes it reads
    /// and what it last said of them.
    func reading(_ card: Binding<LivePageCard?>, of path: String, in store: VaultStore) -> some View {
        modifier(LivePageCardReader(path: path, store: store, card: card))
    }
}

private struct LivePageCardReader: ViewModifier {
    let path: String
    let store: VaultStore
    @Binding var card: LivePageCard?
    @State private var changes = 0

    private struct Now: Equatable { let path: String, revision: Int, changes: Int }

    func body(content: Content) -> some View {
        content
            .task(id: Now(path: path, revision: store.revision, changes: changes)) {
                let read = await store.livePageCard(at: path)
                if !Task.isCancelled { card = read }
            }
            .onReceive(NotificationCenter.default.publisher(for: .koreFilesChangedOnDisk)) { note in
                if (note.object as? [String])?.contains(path) == true { changes += 1 }
            }
            .onReceive(NotificationCenter.default.publisher(for: LivePageMemory.told).receive(on: DispatchQueue.main)) { note in
                if note.object as? URL == LivePageMemory(page: path, vault: store.vaultID).folder { changes += 1 }
            }
    }
}
