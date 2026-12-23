import AppKit

/// Move to Trash, from every menu that has it: the note leaves its pages and
/// tabs as it leaves the vault, and a notice says so, with Undo.
extension FileActions {
    /// Something moved to the trash: where it was, and where it is now.
    private typealias Trashed = (path: String, trashed: String)

    static func trash(_ notes: [NoteSummary], store: VaultStore, session: MacSession) {
        Task {
            var gone: [Trashed] = [], failure: Error?
            for note in notes {
                do { gone.append((note.path, try await store.trash(note))) } catch { failure = error }
            }
            if !gone.isEmpty {
                tell(gone, as: notes.count == 1 ? "“\(notes[0].displayTitle)”" : "\(gone.count) \(gone.count == 1 ? "note" : "notes")", in: session) { item in
                    guard await store.restore(item.trashed, to: item.path) else { return false }
                    // A day's page is still open on it, empty.
                    NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: item.path)
                    return true
                }
            }
            if let failure { fail(failure, doing: notes.count == 1 ? "move the note to Trash" : "move \(notes.count - gone.count) of \(notes.count) notes to Trash") }
        }
    }

    /// A file that is no note: a PDF, a picture, a board.
    static func trashFile(_ path: String, store: VaultStore, session: MacSession) {
        let vault = store.vault
        Task {
            do {
                let trashed = try await Task.detached(priority: .userInitiated) { try vault.trash(path) }.value
                Vault.filesChanged([path])
                tell([(path, trashed)], as: "“\((path as NSString).lastPathComponent)”", in: session) { item in
                    guard (try? await Task.detached(priority: .userInitiated) { try vault.restore(item.trashed, to: item.path) }.value) != nil else { return false }
                    Vault.filesChanged([item.path])
                    return true
                }
            } catch { fail(error, doing: "move the file to Trash") }
        }
    }

    /// Leaves the pages of what went, says so, and offers it back.
    private static func tell(_ gone: [Trashed], as name: String, in session: MacSession, putBack: @escaping @MainActor (Trashed) async -> Bool) {
        let before = session.openTabs
        session.leave(gone.map(\.path))
        let after = session.openTabs
        let undo = UndoOnce(named: "Move to Trash") {
            Task {
                var kept = 0
                for item in gone where await !putBack(item) { kept += 1 }
                let back = session.comeBack(to: before, from: after)
                if kept > 0 {
                    session.notify("Couldn’t put back \(gone.count == 1 ? name : "\(kept) of \(name)"): the name is taken now. Look in the vault’s .trash folder.", failed: true)
                } else if !back || before == after {
                    session.notify("Put back \(name)")
                }
            }
        }
        session.notify("Moved \(name) to Trash") { undo.run() }
        Task {
            // Once the page it went back to is up: an editor that loads its
            // note empties the window's Undo.
            try? await Task.sleep(for: .milliseconds(300))
            undo.register()
        }
    }

    static func trashFolder(_ folder: String, store: VaultStore, session: MacSession) {
        let count = store.notes.filter { $0.path.hasPrefix(folder + "/") }.count
        let alert = NSAlert()
        alert.messageText = "Move “\((folder as NSString).lastPathComponent)” to Trash?"
        alert.informativeText = count == 0 ? "The folder is empty." : "\(count) note\(count == 1 ? "" : "s") inside go with it. You can bring them back from Recently deleted."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            do {
                try await store.trashFolder(folder)
                session.leave([folder])
                session.notify("Moved “\((folder as NSString).lastPathComponent)” to Trash")
            } catch { fail(error, doing: "move the folder to Trash") }
        }
    }
}
