import AppKit
import SwiftUI

/// One entry of a menu, written once for SwiftUI's `.contextMenu` and for
/// AppKit's `NSMenu` (the notes table draws its rows in AppKit). Menus of
/// actions carry icons; a list of choices goes without.
@MainActor
struct MenuAction {
    enum Kind { case button(() -> Void), submenu([MenuAction]), share(URL), divider }
    var title = ""
    var icon: String?
    var shortcut: KeyboardShortcut?
    var destructive = false
    var enabled = true
    /// The one in force: a check beside it.
    var isOn = false
    let kind: Kind

    static let divider = MenuAction(kind: .divider)

    static func button(_ title: String, icon: String? = nil, shortcut: KeyboardShortcut? = nil, enabled: Bool = true, destructive: Bool = false, isOn: Bool = false,
                       _ action: @escaping () -> Void) -> MenuAction {
        MenuAction(title: title, icon: icon, shortcut: shortcut, destructive: destructive, enabled: enabled, isOn: isOn, kind: .button(action))
    }

    static func submenu(_ title: String, icon: String? = nil, _ items: [MenuAction]) -> MenuAction {
        MenuAction(title: title, icon: icon, kind: .submenu(items))
    }

    /// The groups that hold something, a line between each.
    static func groups(_ groups: [MenuAction]...) -> [MenuAction] {
        Array(groups.filter { !$0.isEmpty }.joined(separator: [MenuAction.divider]))
    }

    /// Move to: the vault itself, then every folder (none inside `excluding`).
    static func moveTo(current: String, excluding: String? = nil, store: VaultStore, pick: @escaping (String) -> Void) -> MenuAction {
        var all = Set<String>()
        for folder in Set(store.notes.map(\.folder)) {
            var path = folder
            while !path.isEmpty { all.insert(path); path = (path as NSString).deletingLastPathComponent }
        }
        let folders = all.filter { folder in
            guard let excluding else { return !folder.hasPrefix(".") }
            return folder != excluding && !folder.hasPrefix(excluding + "/") && !folder.hasPrefix(".")
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return .submenu("Move to", icon: "FolderMove", groups(
            [.button("Vault", icon: "Home", enabled: !current.isEmpty) { pick("") }],
            folders.map { folder in .button(folder, icon: "Folder", enabled: folder != current) { pick(folder) } }))
    }
}

// MARK: - The actions menus share, each with one name

extension MenuAction {
    /// The two ways to open a page beside the one in front.
    static func open(_ route: MacRoute, in session: MacSession) -> [MenuAction] {
        [.button("Open in new tab", icon: "Plus") { session.newTab(route) },
         .button("Open to the right", icon: "SplitRight") { session.openToTheRight(route) }]
    }

    /// A row of a tree, opened or closed in place.
    static func unfold(_ isOpen: Bool, _ toggle: @escaping () -> Void) -> MenuAction {
        .button(isOpen ? "Collapse" : "Expand", icon: isOpen ? "ChevronUp" : "ChevronDown", toggle)
    }

    static func showInFinder(_ url: URL) -> MenuAction {
        .button("Show in Finder", icon: "FolderOpen") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    /// What a page kept in a file or a folder adds: send it, find it, copy where it is.
    static func file(of route: MacRoute, in session: MacSession) -> [MenuAction] {
        guard let url = session.fileURL(of: route) else { return [] }
        var isFolder: Bool { if case .folder = route { true } else { false } }
        return [
            MenuAction(title: "Send a copy…", icon: "Share", kind: .share(url)),
            showInFinder(url),
            .button(isFolder ? "Copy folder path" : "Copy file path", icon: "Copy") { FileActions.copy(url.path) },
        ]
    }

    /// A tab's menu, the same in the strip and in the sidebar.
    static func tab(_ tab: MacTab, in session: MacSession) -> [MenuAction] {
        // ⌘W closes the tab in front, so only that one's menu names it; on
        // a split tab it closes one pane.
        let front = tab.id == session.tabs.front.id && !tab.isSplit
        return groups(
            [.button("New tab", icon: "Plus", shortcut: KeyboardShortcut("t", modifiers: [.command, .option])) { session.newTab() },
             .button("Duplicate tab", icon: "Layers") { session.newTab(tab.route) },
             .button(tab.isPinned ? "Unpin tab" : "Pin tab", icon: tab.isPinned ? "PinOff" : "Pin") { session.tabs.togglePin(tab.id) }],
            file(of: tab.route, in: session),
            [.button("Close tab", icon: "Close", shortcut: front ? KeyboardShortcut("w") : nil) { session.tabs.close(tab.id) },
             .button("Close other tabs", icon: "Close", enabled: !session.tabs.closable(besides: tab.id).isEmpty) { session.tabs.close(session.tabs.closable(besides: tab.id), then: tab.id) },
             .button("Close to the right", icon: "Close", enabled: !session.tabs.closable(rightOf: tab.id).isEmpty) { session.tabs.close(session.tabs.closable(rightOf: tab.id), then: tab.id) },
             .button("Close all", icon: "Close", enabled: !session.tabs.closable.isEmpty) { session.tabs.close(session.tabs.closable) }])
    }

    /// A note's menu (note-context-menu), for SwiftUI and AppKit rows alike. A
    /// daily note's name and place are its date: a day is not renamed, moved
    /// or trashed from here.
    static func note(_ note: NoteSummary, store: VaultStore, session: MacSession, openWindow: @escaping (String) -> Void) -> [MenuAction] {
        // A file listed among the notes has a file's menu.
        if (note.path as NSString).pathExtension.lowercased() != "md" { return attachment(note.path, store: store, session: session) }
        let locked = FileActions.isPrivate(note, store: store)
        let isDay = store.dailyDate(of: note.path) != nil
        let route = session.notePage(at: note.path), url = store.vault.url(for: note.path)
        let opening: [MenuAction] = [.button("Open", icon: "ArrowRight") { session.openPath(note.path) }]
            + open(route, in: session)
            + [.button("Open in new window", icon: "ExternalLink") { openWindow(note.path) }]
        var place: [MenuAction] = [
            .button(note.pinned ? "Unpin" : "Pin", icon: note.pinned ? "PinOff" : "Pin") { FileActions.togglePin(note.path, store: store, session: session) },
        ]
        var trash: [MenuAction] = []
        if !isDay {
            place.append(.button("Rename…", icon: "Pencil") { FileActions.rename(note, store: store, session: session) })
            place.append(.moveTo(current: note.folder, store: store) { FileActions.move(note, to: $0, store: store, session: session) })
            trash.append(.button("Move to Trash", icon: "Trash", destructive: true) { FileActions.trash([note], store: store, session: session) })
        }
        place.append(.button(locked ? "Unlock" : "Lock from AI", icon: "Lock") { FileActions.setPrivate(!locked, note, store: store, session: session) })
        let sending: [MenuAction] = [
            .button("Copy link", icon: "Link") { FileActions.copyLink(note) },
            .submenu("Copy as", icon: "Copy", [
                .button("App link", icon: "Link") { FileActions.copyAppLink(note) },
                .button("File path", icon: "Copy") { FileActions.copy(url.path) },
            ]),
            .button("Attach file…", icon: "Paperclip") { FileActions.attach(to: note, store: store, session: session) },
            .button("Export as HTML…", icon: "Note") { FileActions.exportHTML(note, store: store) },
            showInFinder(url),
        ]
        return groups(opening, place, sending, trash)
    }

    /// A file's menu: a PDF, a picture, a page. What only a note can do
    /// (pin, lock, export) is not in it.
    static func attachment(_ path: String, store: VaultStore, session: MacSession) -> [MenuAction] {
        if CanvasDocument.isCanvas(path) { return canvas(path, store: store, session: session) }
        let url = store.vault.url(for: path)
        return groups(
            [.button("Open", icon: "ArrowRight") { session.openPath(path) }],
            [.moveTo(current: (path as NSString).deletingLastPathComponent, store: store) { FileActions.moveFile(path, to: $0, store: store, session: session) }],
            [.button("Copy file path", icon: "Copy") { FileActions.copy(url.path) }, showInFinder(url)],
            [.button("Move to Trash", icon: "Trash", destructive: true) { FileActions.trashFile(path, store: store, session: session) }])
    }

    /// A board's menu, on its card and in its •••, where it `isOpen` already.
    static func canvas(_ path: String, isOpen: Bool = false, store: VaultStore, session: MacSession) -> [MenuAction] {
        let url = store.vault.url(for: path)
        var first: [MenuAction] = [
            .button("Rename…", icon: "Pencil") { FileActions.renameCanvas(path, store: store, session: session) },
            .moveTo(current: (path as NSString).deletingLastPathComponent, store: store) { FileActions.moveFile(path, to: $0, store: store, session: session) },
            .button("Copy file path", icon: "Copy") { FileActions.copy(url.path) },
            showInFinder(url),
        ]
        if !isOpen { first.insert(.button("Open", icon: "ArrowRight") { session.go(.canvas(path)) }, at: 0) }
        return groups(first, [.button("Move to Trash", icon: "Trash", destructive: true) { FileActions.trashFile(path, store: store, session: session) }])
    }

    /// A folder's menu. The folders Kore writes into itself keep their name and place.
    static func folder(_ folder: String, unfold: MenuAction?, store: VaultStore, session: MacSession) -> [MenuAction] {
        let pinned = store.isPinned(folder: folder)
        let own = !store.isProtected(folder: folder)
        var opening = open(.folder(folder), in: session)
        if let unfold { opening.append(unfold) }
        let creating: [MenuAction] = [
            .button("New note", icon: "NotePlus") { if let note = store.newNote(in: folder) { session.go(.note(note.path)) } },
            .button("New subfolder…", icon: "FolderPlus") { FileActions.newSubfolder(in: folder, store: store, session: session) },
        ]
        var place: [MenuAction] = [
            .button(pinned ? "Unpin" : "Pin", icon: pinned ? "PinOff" : "Pin") { store.togglePin(VaultPin(kind: .folder, target: folder)) },
        ]
        var trash: [MenuAction] = []
        if own {
            place.append(.button("Rename…", icon: "Pencil") { FileActions.renameFolder(folder, store: store, session: session) })
            place.append(.moveTo(current: (folder as NSString).deletingLastPathComponent, excluding: folder, store: store) { parent in
                let name = (folder as NSString).lastPathComponent
                FileActions.moveFolder(folder, to: parent.isEmpty ? name : parent + "/" + name, store: store, session: session)
            })
            trash.append(.button("Move to Trash", icon: "Trash", destructive: true) { FileActions.trashFolder(folder, store: store, session: session) })
        }
        return groups(opening, creating, place, file(of: .folder(folder), in: session), trash)
    }
}

// MARK: - Drawn

/// `MenuAction`s as SwiftUI menu content, worked out when the menu opens:
/// `.contextMenu` runs its closure each time its row is drawn, and a folder's
/// menu reads the whole vault.
struct MenuItems: View {
    private let items: () -> [MenuAction]

    init(items: @autoclosure @escaping () -> [MenuAction]) { self.items = items }

    var body: some View {
        ForEach(Array(items().enumerated()), id: \.offset) { _, item in
            switch item.kind {
            case let .button(action):
                Button(role: item.destructive ? .destructive : nil, action: action) { MenuItemLabel(item: item) }
                    .disabled(!item.enabled)
                    .keyboardShortcut(item.shortcut)
            case let .submenu(children): Menu { MenuItems(items: children) } label: { MenuItemLabel(item: item) }
            case let .share(url): ShareLink(item: url) { MenuItemLabel(item: item) }
            case .divider: Divider()
            }
        }
    }
}

private struct MenuItemLabel: View {
    let item: MenuAction

    var body: some View {
        if let image = item.image {
            Label { Text(item.title) } icon: { Image(nsImage: image) }.menuIcon()
        } else {
            Text(item.title)
        }
    }
}

private extension MenuAction {
    var image: NSImage? {
        icon.flatMap { NSImage.kore($0, size: 16, color: destructive ? NSColor(MacTokens.destructive) : MacTokens.ns(.textSecondary)) }
    }
}

// macOS 27 hides the icons of a menu's items unless the item asks for its own.

extension View {
    /// A `Label` inside a menu, icon included. Every one in the app has it.
    func menuIcon() -> some View { labelStyle(.titleAndIcon) }
}

extension NSMenuItem {
    /// Sets the item's icon and keeps it in sight.
    func showIcon(_ icon: NSImage?) {
        image = icon
        #if compiler(>=6.4) // The Xcode 26 SDK has no such property, and macOS 26 hides nothing.
        preferredImageVisibility = icon == nil ? .automatic : .visible
        #endif
    }
}

extension NSMenu {
    /// `MenuAction`s as an AppKit menu.
    @MainActor convenience init(_ items: [MenuAction]) {
        self.init()
        autoenablesItems = false
        for item in items {
            switch item.kind {
            case .divider: addItem(.separator())
            case let .button(action):
                let entry = BlockMenuItem(item.title, icon: item.icon, destructive: item.destructive, run: action)
                entry.isEnabled = item.enabled
                entry.state = item.isOn ? .on : .off
                addItem(entry)
            case let .submenu(children):
                let entry = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                entry.showIcon(item.image)
                entry.submenu = NSMenu(children)
                addItem(entry)
            case let .share(url):
                let entry = NSSharingServicePicker(items: [url]).standardShareMenuItem
                entry.title = item.title
                entry.showIcon(item.image)
                addItem(entry)
            }
        }
    }
}
