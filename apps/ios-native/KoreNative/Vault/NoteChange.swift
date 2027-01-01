import Foundation

/// What one write did to a note: the text it found and the text it left, for
/// an undo. `before` is nil for a note it made.
struct NoteChange: Codable, Hashable, Sendable {
    let path: String
    let before: String?
    let after: String

    var isEmpty: Bool { before == after }
}

extension Vault {
    /// A note was written since the change that was to be taken back.
    struct ChangedSince: LocalizedError {
        let path: String
        var errorDescription: String? { "\((path as NSString).lastPathComponent) changed since, so it was left as it is." }
    }

    /// Takes changes back, each note while it still reads as the last of them
    /// left it. All are looked at before any is written: with one half of a
    /// move gone, the task would be in both notes. What another writer added
    /// between two of them stays. A note they made goes to the vault's trash;
    /// one that is back already counts as done.
    func undo(_ changes: [NoteChange]) throws {
        let made = Dictionary(grouping: changes, by: \.path)
        try WriteTurns.shared.hold(made.keys.map(url(for:))) {
            var left: [String: (now: String, before: String?)] = [:]
            for (path, made) in made {
                let now = try Self.existingText(url(for: path))
                if now == made[0].before { continue }
                guard let now, now == made[made.count - 1].after else { throw ChangedSince(path: path) }
                left[path] = (now, try made.reversed().reduce(now) { try Self.taking($1, out: $0) })
            }
            // The last one written goes back first: a moved task is in its
            // old note again before it leaves the new one.
            for path in changes.reversed().map(\.path) {
                guard let (now, before) = left.removeValue(forKey: path) else { continue }
                guard let before else {
                    try deciding(path) {
                        guard try Self.existingText(url(for: path)) == now else { throw ChangedSince(path: path) }
                        try trash(path, ifStill: { try Self.existingText($0) == now })
                    }
                    continue
                }
                try change(path) { onDisk in
                    guard onDisk == now else { throw ChangedSince(path: path) }
                    return before
                }
            }
        }
    }

    /// `text` without what `change` did to it; nil when it made the note.
    private static func taking(_ change: NoteChange, out text: String?) throws -> String? {
        guard let text, text != change.after else { return change.before }
        guard let before = change.before, !NoteMerge.clashes(base: change.after, ours: before, theirs: text),
              let merged = NoteMerge.merge(base: change.after, ours: before, theirs: text, newer: .theirs) else { throw ChangedSince(path: change.path) }
        return merged
    }
}
