import Foundation

/// A subfolder card's contents (Tauri #938, core `recentNotesByFolder` and
/// `folderCountLabel`): the folder's newest notes, anywhere under it, newest
/// first, and what it holds.
struct FolderPeek: Equatable {
    let path: String
    /// Notes anywhere under the folder, as core's `noteCount`.
    let noteCount: Int
    /// Its direct subfolders.
    let folderCount: Int
    /// Up to three, newest first (ties by path), the first standing in front.
    let newest: [NoteSummary]

    /// "12 notes", or "3 folders · 12 notes" when it has folders.
    var countLabel: String {
        let notes = "\(noteCount) \(noteCount == 1 ? "note" : "notes")"
        return folderCount == 0 ? notes : "\(folderCount) \(folderCount == 1 ? "folder" : "folders") · \(notes)"
    }

    /// The direct subfolders of `parent` ("" for the vault's top), sorted by
    /// name, each with its peek. `fileFolders`, the folders that hold
    /// attachments, adds one with only PDFs at zero notes (Tauri #984).
    static func children(of parent: String, notes: [NoteSummary], fileFolders: [String] = [], peek: Int = 3) -> [FolderPeek] {
        let prefix = parent.isEmpty ? "" : parent + "/"
        var members: [String: [NoteSummary]] = [:]
        var subfolders: [String: Set<String>] = [:]
        let folders = notes.map { ($0.folder, Optional($0)) } + fileFolders.map { ($0, nil as NoteSummary?) }
        for (folder, note) in folders where !folder.isEmpty && folder.hasPrefix(prefix) && folder != parent {
            let parts = folder.dropFirst(prefix.count).split(separator: "/")
            guard let first = parts.first else { continue }
            let child = prefix + first
            members[child, default: []].append(contentsOf: note.map { [$0] } ?? [])
            if parts.count > 1 { subfolders[child, default: []].insert(String(parts[1])) }
        }
        return members.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { child in
            let inside = members[child] ?? []
            let newest = inside.sorted { $0.modified != $1.modified ? $0.modified > $1.modified : $0.path < $1.path }
            return FolderPeek(path: child, noteCount: inside.count, folderCount: subfolders[child]?.count ?? 0, newest: Array(newest.prefix(peek)))
        }
    }
}
