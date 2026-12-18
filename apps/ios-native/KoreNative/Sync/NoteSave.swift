import Foundation

extension Vault {
    /// What saving the editor's text did.
    enum EditOutcome: Sendable, Equatable {
        case saved
        /// Another writer changed other lines: both landed, this text.
        case merged(String)
        /// Another writer changed the same lines: this side is saved, theirs
        /// waits for the person to pick (the note's conflict prompt).
        case clash(theirs: String)
    }

    /// The note editor's save, as Kore's note session saves: when the file
    /// is no longer `base` (sync, the Mac, an agent got there first), edits
    /// on separate lines merge; the same lines changed two ways keep this
    /// text on disk and hand theirs back. Never a copy file (Kore #568).
    func saveEdit(_ text: String, to path: String, base: String) throws -> EditOutcome {
        Self.writing.lock()
        defer { Self.writing.unlock() }
        guard let onDisk = try? read(path), onDisk != base, onDisk != text else {
            _ = try save(text, to: path, base: base)
            return .saved
        }
        if NoteMerge.clashes(base: base, ours: text, theirs: onDisk) {
            _ = try save(text, to: path, base: onDisk)
            return .clash(theirs: onDisk)
        }
        let merged = NoteMerge.merge(base: base, ours: text, theirs: onDisk, newer: .ours)
            ?? NoteMerge.keepBoth(base: base, ours: text, theirs: onDisk, newer: .ours)
        _ = try save(merged, to: path, base: onDisk)
        return .merged(merged)
    }

    /// Changes a note no editor can take the change for, in its line endings.
    /// Never between an editor's read and its write: whichever comes second
    /// starts from what the first one wrote.
    func rewrite(_ path: String, _ change: (String) -> String) throws {
        Self.writing.lock()
        defer { Self.writing.unlock() }
        let text = try read(path), crlf = text.contains("\r\n")
        let changed = change(crlf ? text.replacingOccurrences(of: "\r\n", with: "\n") : text)
        let next = crlf ? changed.replacingOccurrences(of: "\n", with: "\r\n") : changed
        if next != text { _ = try save(next, to: path, base: text) }
    }

    /// Held from a note's read to its write, by the editors and `rewrite`.
    private static let writing = NSLock()
}
