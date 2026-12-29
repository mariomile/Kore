import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Rename, move and folder actions on Mac (Tauri's note-context-menu.tsx and
/// folders/folder-dialogs.tsx), over the shared VaultStore operations, so
/// links follow a renamed note and a moved folder.
@MainActor
enum FileActions {
    /// Asks for a name over a dialog that is open already (Edit type); every
    /// other name goes through `NameDialog`. Nil when cancelled or left empty.
    static func ask(_ title: String, message: String = "", initial: String = "", ok: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: ok)
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        field.selectText(nil)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    static func fail(_ error: Error, doing what: String) {
        let alert = NSAlert()
        alert.messageText = "Couldn’t \(what)"
        alert.informativeText = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        alert.runModal()
    }

    // MARK: Notes

    static func rename(_ note: NoteSummary, store: VaultStore, session: MacSession) {
        session.show(NameDialog("Rename note", initial: note.title, ok: "Rename", hint: {
            let count = await store.linkSources(of: note).count
            return count == 0 ? nil : "The \(count == 1 ? "note that links" : "\(count) notes that link") here \(count == 1 ? "is" : "are") updated too."
        }) { rename(note, to: $0, store: store, session: session) })
    }

    /// Renames the file (links follow) and keeps the page on it. `unmoved`
    /// runs when the file stays where it was: refused, or the same name once
    /// the characters a file can't hold are cleaned; `moved` gets the new path.
    static func rename(_ note: NoteSummary, to title: String, store: VaultStore, session: MacSession, unmoved: @escaping () -> Void = {}, moved: @escaping (String) -> Void = { _ in }) {
        Task {
            do {
                let renamed = try await store.rename(note, to: title)
                guard renamed.path != note.path else { return unmoved() }
                moved(renamed.path)
                session.follow(from: note.path, to: renamed.path)
            } catch {
                unmoved()
                fail(error, doing: "rename the note")
            }
        }
    }

    static func move(_ note: NoteSummary, to folder: String, store: VaultStore, session: MacSession) {
        guard folder != note.folder else { return }
        Task {
            do {
                let moved = try await store.move(note, toFolder: folder)
                session.follow(from: note.path, to: moved.path)
            } catch { fail(error, doing: "move the note") }
        }
    }

    /// A file that is no note, to another folder.
    static func moveFile(_ path: String, to folder: String, store: VaultStore, session: MacSession) {
        Task {
            do { session.follow(from: path, to: try await store.moveFile(path, toFolder: folder)) } catch { fail(error, doing: "move the file") }
        }
    }

    /// A board takes another name in its folder; the links to it follow.
    static func renameCanvas(_ path: String, store: VaultStore, session: MacSession) {
        let vault = store.vault
        Task {
            let boards = await Task.detached(priority: .userInitiated) { vault.files().filter { $0.kind == .canvas }.map(\.path) }.value
            session.show(NameDialog("Rename canvas", initial: CanvasDocument.displayName(path), ok: "Rename", hint: { "Notes that link here are updated too." },
                                    problem: { CanvasLibrary.problem($0, renaming: path, existing: boards) }) { name in
                Task {
                    do { session.follow(from: path, to: try await store.renameCanvas(path, to: name)) } catch { fail(error, doing: "rename the canvas") }
                }
            })
        }
    }

    // MARK: Folders

    static func newSubfolder(in parent: String, store: VaultStore, session: MacSession) {
        session.show(NameDialog("New subfolder in \((parent as NSString).lastPathComponent)", ok: "Create") { name in
            do {
                let path = try store.vault.createFolder(name, in: parent)
                session.go(.folder(path))
            } catch { fail(error, doing: "create the folder") }
        })
    }

    static func renameFolder(_ folder: String, store: VaultStore, session: MacSession) {
        let name = (folder as NSString).lastPathComponent
        let parent = (folder as NSString).deletingLastPathComponent
        session.show(NameDialog("Rename folder", initial: name, ok: "Rename") { next in
            moveFolder(folder, to: parent.isEmpty ? next : parent + "/" + next, store: store, session: session)
        })
    }

    static func moveFolder(_ folder: String, to destination: String, store: VaultStore, session: MacSession) {
        Task {
            do {
                try await store.moveFolder(folder, to: destination)
                session.follow(from: folder, to: destination)
            } catch { fail(error, doing: "move the folder") }
        }
    }
}

// MARK: Note actions (note-context-menu)

extension FileActions {
    /// Changes a note's text: through its open editor when it is the one in
    /// front (the caret and the save loop stay one), else on disk.
    /// False when nothing was written: no change, or the write failed.
    @discardableResult
    static func edit(_ path: String, store: VaultStore, session: MacSession, _ change: @escaping (String) -> String) -> Bool {
        do {
            return try write(path, store: store, session: session, change)
        } catch {
            fail(error, doing: "change the note")
            return false
        }
    }

    /// `edit`, for a caller that says itself what went wrong.
    @discardableResult
    static func write(_ path: String, store: VaultStore, session: MacSession, _ change: @escaping (String) -> String) throws -> Bool {
        if let handle = session.liveEditor(of: path) {
            handle.rewrite(change)
            return true
        }
        let vault = store.vault
        // A day not written yet starts empty (its first action makes it).
        let missing = !FileManager.default.fileExists(atPath: vault.url(for: path).path)
        // Any other missing note was trashed meanwhile, and stays there.
        guard !missing || store.daily.date(of: path) != nil else { return false }
        let text = missing ? "" : try vault.read(path)
        let next = change(text)
        guard next != text else { return false }
        _ = try vault.save(next, to: path, base: text)
        store.noteChangedOnDisk(path)
        // An editor of the note in another pane shows it too.
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        return true
    }

    /// A pinned note dropped on another's place: every pinned note takes its
    /// place as its `pinned:` number (reorderPinnedNotes).
    static func movePinned(_ path: String, onto target: String, store: VaultStore, session: MacSession) {
        var order = store.pinned.map(\.path)
        guard path != target, let from = order.firstIndex(of: path), let to = order.firstIndex(of: target) else { return }
        order.insert(order.remove(at: from), at: to)
        store.showPinOrder(order)
        for (place, path) in order.enumerated() {
            edit(path, store: store, session: session) { NoteText.settingFrontmatter($0, key: "pinned", value: String(place)) }
        }
    }

    /// Pins the note or the day at `path`, or unpins it, as its text says now (toggleNotePinned).
    static func togglePin(_ path: String, store: VaultStore, session: MacSession) {
        edit(path, store: store, session: session) { NoteText.settingFrontmatter($0, key: "pinned", value: NoteFrontmatter($0).pin.isPinned ? nil : "true") }
    }

    /// Takes a note off the Pinned shelf, whatever its row said (unpinNote).
    static func unpin(_ path: String, store: VaultStore, session: MacSession) {
        edit(path, store: store, session: session) { NoteText.settingFrontmatter($0, key: "pinned", value: nil) }
    }

    static func isPrivate(_ note: NoteSummary, store: VaultStore) -> Bool {
        (try? store.vault.read(note.path)).map(NoteText.isPrivate) ?? false
    }

    /// `private: true`: the note never leaves this Mac (Kore Cloud, agents).
    static func setPrivate(_ on: Bool, _ note: NoteSummary, store: VaultStore, session: MacSession) {
        edit(note.path, store: store, session: session) { NoteText.settingProperty($0, key: "private", value: on ? .bool(true) : nil) }
    }

    /// Picks files, keeps them in the vault, embeds them at the note's end.
    static func attach(to note: NoteSummary, store: VaultStore, session: MacSession) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Attach"
        guard panel.runModal() == .OK else { return }
        var embeds: [String] = []
        for url in panel.urls {
            do {
                let data = try Data(contentsOf: url)
                embeds.append("![[\(try store.vault.saveAttachment(data, named: url.lastPathComponent))]]")
            } catch { fail(error, doing: "attach \(url.lastPathComponent)") }
        }
        guard !embeds.isEmpty else { return }
        edit(note.path, store: store, session: session) { text in
            (text.hasSuffix("\n") || text.isEmpty ? text : text + "\n") + "\n" + embeds.joined(separator: "\n") + "\n"
        }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// `[[Title]]`, as another note writes it.
    static func copyLink(_ note: NoteSummary) { copy("[[\(note.title)]]") }

    /// `korenativemac://open?path=…`: opens the note from anywhere on this Mac.
    static func copyAppLink(_ note: NoteSummary) {
        var parts = URLComponents()
        parts.scheme = "korenativemac"
        parts.host = "open"
        parts.queryItems = [URLQueryItem(name: "path", value: note.path)]
        copy(parts.url?.absoluteString ?? "")
    }

    /// The note as one HTML page that stands alone, in the app's theme, with
    /// its button that prints or saves a PDF; saved where the person picks.
    static func exportHTML(_ note: NoteSummary, store: VaultStore) {
        guard let text = try? store.vault.read(note.path) else { return }
        let title = note.displayTitle
        let panel = NSSavePanel()
        panel.nameFieldStringValue = SentFile.name(title, ending: "html")
        panel.allowedContentTypes = [.html]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let body = String(NoteText.splitFrontmatter(text).1), palette = MacAppearance.palette
        let vault = store.vault, folder = note.folder
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try Data(RichText.page(body, title: title, palette: palette, vault: vault, folder: folder).utf8).write(to: url, options: .atomic)
                }.value
            } catch { fail(error, doing: "export the note") }
        }
    }

    /// A note picked at random, opened (note-action-commands' random note).
    static func openRandom(store: VaultStore, session: MacSession) {
        if let note = store.notes.randomElement() { session.go(.note(note.path)) }
    }
}
