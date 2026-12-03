import SwiftUI

/// Pushes a note on the navigation stack the caller lives in. Each tab's
/// stack installs its own, so a link opens in the tab you tapped it in.
struct OpenNoteAction {
    let push: (NoteSummary) -> Void
    func callAsFunction(_ note: NoteSummary) { push(note) }

    /// Opens a tapped `[[link]]`; a warning tap when no note matches.
    @MainActor func callAsFunction(link: String, in store: VaultStore) {
        guard let note = store.resolve(link) else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        Perf.shared.begin("note_open")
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
        let target = link.split(separator: "#", maxSplits: 1).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? link
        guard !target.isEmpty else { return nil }
        let key = target.lowercased()
        let pathKey = key.hasSuffix(".md") ? key : key + ".md"
        func stem(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased() }
        if let hit = notes.first(where: { $0.path.lowercased() == pathKey })
            ?? notes.first(where: { stem($0.path) == key })
            ?? notes.first(where: { $0.title.lowercased() == key }) {
            return hit
        }
        // Notes the list leaves out (daily notes): by file, at the root or in the daily folder.
        for path in [target + ".md", (daily.folder.isEmpty ? "" : daily.folder + "/") + target + ".md"] where exists(path) {
            let folder = (path as NSString).deletingLastPathComponent
            return NoteSummary(path: path, title: target, preview: "", modified: Date(), folder: folder)
        }
        return nil
    }
}
