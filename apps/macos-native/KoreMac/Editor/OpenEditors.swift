import AppKit

/// Every editor there is, on screen, on a kept page or in a window of its own.
extension EditorSession {
    private static let alive = NSHashTable<EditorSession>.weakObjects()

    static func register(_ editor: EditorSession) { alive.add(editor) }

    static var all: [EditorSession] { alive.allObjects }

    /// The notes open in an editor that have a file, or had one when last
    /// looked at: a new day still empty never had one. A file outside the
    /// vault is none of its notes, so it never counts as gone from there.
    static var openPaths: Set<String> { Set(all.filter { $0.hasFile && $0.outside == nil }.map(\.place)) }

    /// Words typed at `path`, or in the folder there, that are not on their way to disk yet.
    static func hasWords(at path: String) -> Bool { all.contains { VaultPath.holds(path, $0.place) && $0.hasWords } }

    /// The file at `path` is there only because a save under way made it again.
    static func hasRemade(at path: String) -> Bool { all.contains { $0.place == path && $0.hasRemade } }

    /// Starts the save of what is typed at `path`, or in the folder there. False when nothing waited.
    static func save(at path: String) -> Bool {
        var started = false
        for editor in all where VaultPath.holds(path, editor.place) {
            // Counted, as taking the words in may write them itself.
            let before = editor.saving
            editor.takeInWords()
            editor.flush()
            if editor.saving > before { started = true }
        }
        return started
    }

    /// The words typed in a note that moved go with it, and the page of a day
    /// that was deleted shows it empty.
    static func apply(_ left: [Departure], isDay: (String) -> Bool) {
        for departure in left {
            for editor in all where VaultPath.holds(departure.path, editor.place) {
                let new = departure.movedTo.map { VaultPath.moved(editor.place, from: departure.path, to: $0) }
                editor.noteLeft(for: new, day: isDay(editor.path))
            }
        }
    }
}
