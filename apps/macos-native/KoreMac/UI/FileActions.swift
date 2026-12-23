import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
        rename(note, to: title, store: store, session: session)
    }

    /// Renames the file (links follow) and keeps the page on it. `unmoved`
    /// runs when the file stays where it was: refused, or the same name once
    /// the characters a file can't hold are cleaned.
    static func rename(_ note: NoteSummary, to title: String, store: VaultStore, session: MacSession, unmoved: @escaping () -> Void = {}) {
        Task {
            do {
                let renamed = try await store.rename(note, to: title)
                guard renamed.path != note.path else { return unmoved() }
                PropertyPanelPrefs.shared.moved(from: note.path, to: renamed.path)
                if session.route == .note(note.path) { session.go(.note(renamed.path)) }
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
                PropertyPanelPrefs.shared.moved(from: note.path, to: moved.path)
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
                PropertyPanelPrefs.shared.moved(from: folder, to: destination)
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
        MenuItems(items: [MenuAction.moveTo(current: current, excluding: excluding, store: store, pick: pick)])
    }
}

/// A file's right-click menu: a PDF, a picture, a page. What only a note can
/// do (pin, make private, export) is not in it.
enum FileMenu {
    @MainActor static func actions(_ path: String, store: VaultStore, session: MacSession) -> [MenuAction] {
        let vault = store.vault, url = vault.url(for: path)
        func change(_ what: String, _ work: @escaping @Sendable () throws -> Void) {
            Task {
                do {
                    try await Task.detached(priority: .userInitiated, operation: work).value
                    Vault.filesChanged([path])
                } catch { FileActions.fail(error, doing: what) }
            }
        }
        return [
            .button("Open") { session.openPath(path) },
            .button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) },
            .button("Copy file path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.path, forType: .string)
            },
            .divider,
            .moveTo(current: (path as NSString).deletingLastPathComponent, store: store) { folder in
                change("move the file") { _ = try vault.move(path, toFolder: folder) }
            },
            .divider,
            .button("Move to Trash", destructive: true) { change("move the file to Trash") { _ = try vault.trash(path) } },
        ]
    }
}

/// One entry of a menu, written once for SwiftUI's `.contextMenu` and for
/// AppKit's `NSMenu` (the notes table draws its rows in AppKit).
@MainActor
struct MenuAction {
    enum Kind { case button(() -> Void), submenu([MenuAction]), divider }
    var title = ""
    var destructive = false
    var enabled = true
    let kind: Kind

    static let divider = MenuAction(kind: .divider)
    static func button(_ title: String, enabled: Bool = true, destructive: Bool = false, _ action: @escaping () -> Void) -> MenuAction {
        MenuAction(title: title, destructive: destructive, enabled: enabled, kind: .button(action))
    }

    /// Move To: the vault root, then every folder (none inside `excluding`).
    static func moveTo(current: String, excluding: String? = nil, store: VaultStore, pick: @escaping (String) -> Void) -> MenuAction {
        var all = Set<String>()
        for note in store.notes where !note.folder.isEmpty {
            var path = note.folder
            while !path.isEmpty { all.insert(path); path = (path as NSString).deletingLastPathComponent }
        }
        let folders = all.filter { folder in
            guard let excluding else { return !folder.hasPrefix(".") }
            return folder != excluding && !folder.hasPrefix(excluding + "/") && !folder.hasPrefix(".")
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return MenuAction(title: "Move To", kind: .submenu([.button("Vault root", enabled: !current.isEmpty) { pick("") }, .divider]
            + folders.map { folder in .button(folder, enabled: folder != current) { pick(folder) } }))
    }
}

/// `MenuAction`s as SwiftUI menu content.
struct MenuItems: View {
    let items: [MenuAction]

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            switch item.kind {
            case let .button(action): Button(item.title, role: item.destructive ? .destructive : nil, action: action).disabled(!item.enabled)
            case let .submenu(children): Menu(item.title) { MenuItems(items: children) }
            case .divider: Divider()
            }
        }
    }
}

extension NSMenu {
    /// `MenuAction`s as an AppKit menu.
    convenience init(_ items: [MenuAction]) {
        self.init()
        autoenablesItems = false
        for item in items {
            switch item.kind {
            case .divider: addItem(.separator())
            case let .button(action):
                let entry = MenuActionItem(title: item.title, action: action)
                entry.isEnabled = item.enabled
                addItem(entry)
            case let .submenu(children):
                let entry = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                entry.submenu = NSMenu(children)
                addItem(entry)
            }
        }
    }
}

/// An AppKit menu item that runs a closure.
private final class MenuActionItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, action: @escaping () -> Void) {
        run = action
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func fire() { run() }
}

// MARK: Note actions (note-context-menu)

extension FileActions {
    /// Changes a note's text: through its open editor when it is the one in
    /// front (the caret and the save loop stay one), else on disk.
    /// False when nothing was written: no change, or the write failed.
    @discardableResult
    static func edit(_ path: String, store: VaultStore, session: MacSession, _ change: @escaping (String) -> String) -> Bool {
        if let handle = session.liveEditor(of: path) {
            handle.rewrite(change)
            return true
        }
        let vault = store.vault
        do {
            // A day not written yet starts empty (its first action makes it).
            let missing = !FileManager.default.fileExists(atPath: vault.url(for: path).path)
            let text = missing ? "" : try vault.read(path)
            let next = change(text)
            guard next != text else { return false }
            _ = try vault.save(next, to: path, base: text)
            store.noteChangedOnDisk(path)
            // An editor of the note in another pane shows it too.
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
            return true
        } catch {
            fail(error, doing: "change the note")
            return false
        }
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

    /// `korenativemac://open?path=…`: opens the note from anywhere on this Mac.
    static func copyDeepLink(_ note: NoteSummary) {
        var parts = URLComponents()
        parts.scheme = "korenativemac"
        parts.host = "open"
        parts.queryItems = [URLQueryItem(name: "path", value: note.path)]
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(parts.url?.absoluteString ?? "", forType: .string)
    }

    /// The note as a standalone HTML page, saved where the person picks.
    static func exportHTML(_ note: NoteSummary, store: VaultStore) {
        guard let text = try? store.vault.read(note.path) else { return }
        let body = String(NoteText.splitFrontmatter(text).1)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = note.displayTitle + ".html"
        panel.allowedContentTypes = [.html]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
        let rendered = (try? NSAttributedString(markdown: body, options: options)) ?? NSAttributedString(string: body)
        do {
            let data = try rendered.data(from: NSRange(location: 0, length: rendered.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.html, .title: note.displayTitle])
            try data.write(to: url)
        } catch { fail(error, doing: "export the note") }
    }

    /// A note picked at random, opened (note-action-commands' random note).
    static func openRandom(store: VaultStore, session: MacSession) {
        if let note = store.notes.randomElement() { session.go(.note(note.path)) }
    }
}
