import AppKit
import SwiftUI

/// Rename, move and folder actions on Mac (Tauri's note-context-menu.tsx and
/// folders/folder-dialogs.tsx), over the shared VaultStore operations, so
/// links follow a renamed note and a moved folder.
@MainActor
enum FileActions {
    /// Folders Kore writes into itself keep their name and place (Tauri
    /// protects the daily folder, `notes`, `assets`).
    static func isProtected(_ folder: String, store: VaultStore) -> Bool {
        ["notes", "assets", "audio-memos", "tags", "templates", ".trash"].contains(folder.lowercased()) || folder == store.daily.folder
    }

    /// Asks for a name in a small sheet; nil when cancelled or left empty.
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
        guard let title = ask("Rename note", initial: note.title, ok: "Rename"), title != note.title else { return }
        Task {
            do {
                let renamed = try await store.rename(note, to: title)
                if session.route == .note(note.path) { session.go(.note(renamed.path)) }
            } catch { fail(error, doing: "rename the note") }
        }
    }

    static func move(_ note: NoteSummary, to folder: String, store: VaultStore, session: MacSession) {
        guard folder != note.folder else { return }
        Task {
            do {
                let moved = try await store.move(note, toFolder: folder)
                if session.route == .note(note.path) { session.go(.note(moved.path)) }
            } catch { fail(error, doing: "move the note") }
        }
    }

    // MARK: Folders

    static func newSubfolder(in parent: String, store: VaultStore, session: MacSession) {
        guard let name = ask("New folder", message: parent.isEmpty ? "" : "Inside \(parent)", ok: "Create") else { return }
        do {
            let path = try store.vault.createFolder(name, in: parent)
            session.go(.folder(path))
        } catch { fail(error, doing: "create the folder") }
    }

    static func renameFolder(_ folder: String, store: VaultStore, session: MacSession) {
        let name = (folder as NSString).lastPathComponent
        guard let next = ask("Rename folder", initial: name, ok: "Rename"), next != name else { return }
        let parent = (folder as NSString).deletingLastPathComponent
        moveFolder(folder, to: parent.isEmpty ? next : parent + "/" + next, store: store, session: session)
    }

    static func moveFolder(_ folder: String, to destination: String, store: VaultStore, session: MacSession) {
        Task {
            do {
                try await store.moveFolder(folder, to: destination)
                if session.route == .folder(folder) { session.go(.folder(destination)) }
            } catch { fail(error, doing: "move the folder") }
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
                if case .folder(let open) = session.route, open == folder || open.hasPrefix(folder + "/") { session.go(.allNotes) }
            } catch { fail(error, doing: "move the folder to Trash") }
        }
    }
}

/// "Move to": the vault's root, then every folder, as a submenu.
struct MoveToMenu: View {
    let current: String
    /// A folder can't go inside itself.
    var excluding: String? = nil
    let pick: (String) -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        Menu("Move To") {
            Button("Vault root") { pick("") }.disabled(current.isEmpty)
            Divider()
            ForEach(folders, id: \.self) { folder in
                Button(folder) { pick(folder) }.disabled(folder == current)
            }
        }
    }

    private var folders: [String] {
        var all = Set<String>()
        for note in store.notes where !note.folder.isEmpty {
            var path = note.folder
            while !path.isEmpty { all.insert(path); path = (path as NSString).deletingLastPathComponent }
        }
        return all.filter { folder in
            guard let excluding else { return !folder.hasPrefix(".") }
            return folder != excluding && !folder.hasPrefix(excluding + "/") && !folder.hasPrefix(".")
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
