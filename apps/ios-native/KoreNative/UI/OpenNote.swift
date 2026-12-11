import SwiftUI

/// Pushes a note on the navigation stack the caller lives in. Each tab's
/// stack installs its own, so a link opens in the tab you tapped it in.
struct OpenNoteAction {
    let push: (NoteSummary) -> Void
    /// Pushes a file's own screen: a `.canvas` board, a `.base` database.
    var route: (FileRoute) -> Void = { _ in }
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
        if let note = store.resolve(link) {
            Perf.shared.begin("note_open")
            push(note)
            return
        }
        guard !target.isEmpty, let note = store.createLinkedNote(target) else {
            Haptics.notify(.warning)
            return
        }
        Haptics.impact(.light)
        push(note)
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
