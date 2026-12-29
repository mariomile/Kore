import AppKit

/// Move to Trash, from every menu that has it: the note leaves its pages and
/// tabs as it leaves the vault, and a notice says so, with Undo.
extension FileActions {
    /// Something moved to the trash: where it was, and where it is now.
    private typealias Trashed = (path: String, trashed: String)

    /// Notes, from a page's menu, a list's row or a selection.
    static func trash(_ notes: [NoteSummary], store: VaultStore, session: MacSession) {
        Task {
            var gone: [Trashed] = [], failure: Error?
            for note in notes {
                do { gone.append((note.path, try await store.trash(note))) } catch { failure = error }
            }
            if !gone.isEmpty {
                tell(gone, as: notes.count == 1 ? "“\(notes[0].displayTitle)”" : "\(gone.count) \(gone.count == 1 ? "note" : "notes")", in: session) { item in
                    await store.restore(item.trashed, to: item.path)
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
        offerBack("Moved \(name) to Trash", named: "Move to Trash", in: session) {
            var stuck = 0
            for item in gone where await !putBack(item) { stuck += 1 }
            if stuck > 0 {
                session.notify("Couldn’t put back \(gone.count == 1 ? name : "\(stuck) of \(name)"). Look in the vault’s .trash folder.", failed: true)
            } else if !session.comeBack(to: before, from: after) || before == after {
                session.notify("Put back \(name)")
            }
        }
    }

    /// Says what was done, with an Undo that ⌘Z runs too: `putBack` runs once.
    static func offerBack(_ done: String, named name: String, in session: MacSession, putBack: @escaping @MainActor () async -> Void) {
        var told: MacSession.Notice.ID?
        let undo = UndoOnce(named: name) {
            if let told { session.forgetNotice(told) }
            Task { await putBack() }
        }
        told = session.notify(done) { undo.run() }
        Task {
            // Once the page it went back to is up: its note takes the keys, and
            // loading empties its Undo.
            try? await Task.sleep(for: .milliseconds(300))
            undo.register()
        }
    }

    /// Asks first: a folder has no Undo here.
    static func trashFolder(_ folder: String, store: VaultStore, session: MacSession) {
        let count = store.filed.filter { $0.path.hasPrefix(folder + "/") }.count
        let name = "“\((folder as NSString).lastPathComponent)”"
        let inside = count == 1 ? "The note inside goes with it. You can bring it back" : "The \(count) notes inside go with it. You can bring them back"
        session.show(ConfirmDialog(title: "Move \(name) to Trash?", message: count == 0 ? "The folder is empty." : "\(inside) from \(trashName(in: session)).",
                                   ok: "Move to Trash", kind: .danger) {
            Task {
                do {
                    try await store.trashFolder(folder)
                    session.leave([folder])
                    session.notify("Moved \(name) to Trash")
                } catch { fail(error, doing: "move the folder to Trash") }
            }
        })
    }

    /// Asks before a selection goes, then does what `trash` does.
    static func trashAsking(_ notes: [NoteSummary], store: VaultStore, session: MacSession, then: @escaping () -> Void) {
        let one = notes.count == 1
        let onlyHere = one && (try? store.vault.read(notes[0].path)).map { !CloudSyncEngine.sends($0) } ?? false
        let place = one ? (session.hasRecentlyDeleted && !onlyHere ? "Recently deleted" : trashFolderName) : trashName(in: session)
        session.show(ConfirmDialog(title: "Move \(one ? "1 note" : "\(notes.count) notes") to Trash?",
                                   message: "You can bring \(one ? "it" : "them") back from \(place).", ok: "Move to Trash", kind: .danger) {
            then()
            trash(notes, store: store, session: session)
        })
    }

    private static let trashFolderName = "the vault’s trash folder"

    /// Where several notes are found again: Recently deleted is Kore Cloud's
    /// page, and a private note never got there.
    private static func trashName(in session: MacSession) -> String {
        session.hasRecentlyDeleted ? "Recently deleted, private ones from \(trashFolderName)" : trashFolderName
    }
}
