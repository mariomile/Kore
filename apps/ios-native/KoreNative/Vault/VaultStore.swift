import Foundation

/// The app's single source of state: the vault and its note list. Disk work
/// runs off the main thread; the main thread only swaps in finished arrays.
@MainActor
final class VaultStore: ObservableObject {
    @Published private(set) var notes: [NoteSummary] = []
    @Published private(set) var loaded = false
    @Published private(set) var source: Vault.ListSource = .walk

    let vault = Vault.resolve()

    func load() async {
        Perf.shared.begin("list_load")
        let vault = self.vault
        let result = await Task.detached(priority: .userInitiated) { vault.listNotes() }.value
        notes = result.notes
        source = result.source
        loaded = true
        Perf.shared.end("list_load")
        print("[kore-native] list_count \(result.notes.count) source=\(result.source.rawValue)")
    }

    func filtered(_ query: String) -> [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return notes }
        return notes.filter {
            $0.title.localizedStandardContains(q) || $0.preview.localizedStandardContains(q) || $0.folder.localizedStandardContains(q)
        }
    }

    func newNote() -> NoteSummary? {
        guard let path = try? vault.createNote() else { return nil }
        let note = NoteSummary(path: path, title: "Untitled", preview: "", modified: Date(), folder: "")
        notes.insert(note, at: 0)
        return note
    }

    /// After a save: refresh the row and float it to the top, as Kore's list does.
    func didSave(path: String, text: String) {
        guard let index = notes.firstIndex(where: { $0.path == path }) else { return }
        var note = notes.remove(at: index)
        let fileName = (path as NSString).lastPathComponent.replacingOccurrences(of: ".md", with: "")
        let summary = NoteText.summarize(String(text.prefix(4096)), fileName: fileName)
        note.title = summary.title
        note.preview = summary.preview
        note.modified = Date()
        notes.insert(note, at: 0)
    }
}
