import SwiftUI

/// Pushes a note on the navigation stack the caller lives in. Each tab's
/// stack installs its own, so a link opens in the tab you tapped it in.
struct OpenNoteAction: Equatable {
    let push: (NoteSummary) -> Void
    /// Pushes a file's own screen: a `.canvas` board, a `.base` database.
    var route: (FileRoute) -> Void = { _ in }
    /// The tab stack it pushes on. Two actions of the same stack are the
    /// same action: the app rebuilds them each time its root redraws (a
    /// note opened, a tab switched), and a new closure every time made
    /// every screen that reads `openNote` redraw too, the Tasks list in all
    /// its rows (300 ms a note open on Projects).
    var stack: String?

    static func == (a: Self, b: Self) -> Bool { a.stack != nil && a.stack == b.stack }
    func callAsFunction(_ note: NoteSummary) { push(note) }

    /// Opens a tapped `[[link]]`. A date (a chip) opens that day in Daily;
    /// a name with no note becomes one, as Tauri does.
    @MainActor func callAsFunction(link: String, in store: VaultStore) {
        let target = VaultStore.linkTarget(link)
        if target.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil, let day = TaskDates.iso.date(from: target) {
            IntentInbox.shared.day = day
            return
        }
        if FileRoute.opens(target) {
            // `[[Board.base#View]]` opens that view of the base.
            let view = link.split(separator: "#", maxSplits: 1).dropFirst().first.map { String($0).trimmingCharacters(in: .whitespaces) }
            if let path = store.filePath(target) { route(FileRoute.of(path, view: view)) } else { Haptics.notify(.warning) }
            return
        }
        guard !target.isEmpty else { Haptics.notify(.warning); return }
        let listed = store.resolve(link)
        // The list has no claim: the files on disk answer before anything is
        // created, so the first read of a vault never makes an empty copy (Tauri #968).
        let onDisk: LinkLookup = listed == nil
            ? store.vault.lookupNoteFile(named: (target as NSString).lastPathComponent, templates: NoteTemplates.Layout.load(root: store.vault.root).folder)
            : .missing
        switch LinkOpening.plan(listed: listed?.path, onDisk: onDisk, firstReadDone: store.loaded) {
        case .open(let path):
            Perf.shared.begin("note_open")
            // `[[Note#Heading]]`, `[[Note#^id]]`: the editor scrolls there.
            let spot = link.split(separator: "#", maxSplits: 1).dropFirst().first
                .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            IntentInbox.shared.anchor = spot.isEmpty ? nil : NoteAnchor(path: path, target: spot)
            push(listed ?? store.summary(at: path))
        case .download(let path):
            IntentInbox.shared.notice = "Downloading “\(target)” from iCloud…"
            let url = store.vault.url(for: path)
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            Task { @MainActor in
                for _ in 0..<60 {
                    try? await Task.sleep(for: .milliseconds(500))
                    let status = (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
                    if FileManager.default.fileExists(atPath: url.path), status == nil || status == .current || status == .downloaded {
                        IntentInbox.shared.notice = nil
                        push(store.summary(at: path))
                        return
                    }
                }
                IntentInbox.shared.notice = "“\(target)” isn’t on this iPhone yet. Try again in a moment."
            }
        case .notYet:
            Haptics.notify(.warning)
            IntentInbox.shared.notice = LinkOpening.notYet(target)
        case .create:
            guard let note = store.createLinkedNote(target) else { Haptics.notify(.warning); return }
            Haptics.impact(.light)
            push(note)
        }
    }
}

extension EnvironmentValues {
    @Entry var openNote = OpenNoteAction { _ in }
}

extension VaultStore {
    /// A `[[target]]` as Kore and Obsidian resolve it: a path, a file name or
    /// a title, case-insensitive; `#heading` and `^block` suffixes ignored.
    func resolve(_ link: String) -> NoteSummary? {
        let target = Self.linkTarget(link)
        guard !target.isEmpty else { return nil }
        let key = target.lowercased()
        let pathKey = key.hasSuffix(".md") ? key : key + ".md"
        func stem(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased() }
        if let hit = notes.first(where: { $0.path.lowercased() == pathKey })
            ?? notes.first(where: { stem($0.path) == key })
            ?? notes.first(where: { $0.title.lowercased() == key })
            ?? notes.first(where: { $0.aliases.contains { $0.lowercased() == key } }) {
            return hit
        }
        // Notes the list leaves out (daily notes): by file, at the root or in the daily folder.
        for path in [target + ".md", (daily.folder.isEmpty ? "" : daily.folder + "/") + target + ".md"] where exists(path) {
            let folder = (path as NSString).deletingLastPathComponent
            return NoteSummary(path: path, title: target, preview: "", modified: Date(), folder: folder)
        }
        return nil
    }

    /// A note at `path`: the list's entry, else one read from its file name.
    func summary(at path: String) -> NoteSummary {
        notes.first { $0.path == path } ?? vault.summary(of: path)
            ?? NoteSummary(path: path, title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, preview: "", modified: Date(), folder: (path as NSString).deletingLastPathComponent)
    }

    /// The `.canvas` or `.base` file a link names: by vault path, else by file name.
    func filePath(_ target: String) -> String? {
        if exists(target) { return target }
        let name = (target as NSString).lastPathComponent.lowercased()
        return vault.files().first { ($0.path as NSString).lastPathComponent.lowercased() == name }?.path
    }

    /// The note a link names: before any `#heading` or `^block`, trimmed.
    static func linkTarget(_ link: String) -> String {
        link.split(separator: "#", maxSplits: 1).first.map(String.init)?
            .split(separator: "^", maxSplits: 1).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
    }
}
