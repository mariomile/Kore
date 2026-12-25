import SwiftUI

/// The fields of the notes a collection shows, by path and key.
typealias CollectionValues = [String: [String: FrontmatterValue]]

/// How a table, a board or an embedded view changes one field of a note.
@MainActor
struct CollectionWriter {
    let store: VaultStore
    let session: MacSession
    @Binding var values: CollectionValues

    /// Shows the change at once, then writes it; a failed write puts the old
    /// values back and says so.
    func set(_ note: NoteSummary, _ key: String, _ value: FrontmatterValue?) {
        let vault = store.vault
        guard let text = try? vault.read(note.path) else { return refuse(note) }
        let next = NoteText.settingProperty(text, key: key, value: value)
        guard next != text else { return }
        let before = values[note.path]
        values[note.path, default: [:]][key] = value
        do {
            _ = try vault.save(next, to: note.path, base: text)
            store.noteChangedOnDisk(note.path)
        } catch {
            values[note.path] = before
            refuse(note)
        }
    }

    private func refuse(_ note: NoteSummary) {
        session.notify("Could not change \(note.displayTitle)", failed: true)
    }
}
