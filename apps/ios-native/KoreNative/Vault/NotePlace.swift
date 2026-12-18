import Foundation

/// Where a note lives and what it is, as a row's second line: the folders
/// it sits in, folded when deep, and its type. Shared by the iPhone's
/// pickers and search and the Mac's ⌘K (core's noteFolderCrumbs/foldCrumbs).
enum NotePlace {
    /// The folders a note sits in, outermost first; none at the vault root
    /// or in the plain `notes/` folder (core's `noteFolderCrumbs`).
    static func crumbs(_ path: String) -> [String] {
        let segments = path.split(separator: "/").dropLast().map(String.init)
        if segments.isEmpty || segments == ["notes"] { return [] }
        return segments
    }

    /// At most `max` crumbs: the first, an ellipsis, then the last ones
    /// (core's `foldCrumbs`).
    static func fold(_ crumbs: [String], max: Int = 3) -> [String] {
        guard crumbs.count > max else { return crumbs }
        return [crumbs[0], "…"] + crumbs.suffix(max - 1)
    }

    /// A picker row's second line, the type first (`Person · CRM › People`,
    /// note-picker-row.tsx); nil for a root note with no type.
    static func detail(path: String, typeName: String?) -> String? {
        joined([typeName, folders(path)])
    }

    /// A search result's second line, the folder first (`Active · Project`),
    /// read like the session rows of Rex; nil for a root note with no type.
    static func line(path: String, typeName: String?) -> String? {
        joined([folders(path), typeName])
    }

    /// The folded folders as one line (`CRM › People`), nil at the root.
    private static func folders(_ path: String) -> String? {
        let folded = fold(crumbs(path))
        return folded.isEmpty ? nil : folded.joined(separator: " › ")
    }

    private static func joined(_ parts: [String?]) -> String? {
        let parts = parts.compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
