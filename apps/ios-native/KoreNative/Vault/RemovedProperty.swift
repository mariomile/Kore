import Foundation

/// A property taken out of a note's frontmatter, with its lines exactly as
/// they were written, so putting it back loses nothing its value was read
/// without (a block of text, a nested map, a number's zeros).
struct RemovedProperty: Equatable {
    /// The note without the property.
    let text: String
    private let key: String
    private let before: String
    private let lines: [String]
    /// Its first line in the frontmatter.
    private let place: Int

    /// Nil when the note has no such property.
    init?(_ key: String, from note: String) {
        guard let yaml = NoteText.splitFrontmatter(note).0 else { return nil }
        var rest = yaml.components(separatedBy: "\n")
        guard let range = NoteText.frontmatterBlock(rest, key: key) else { return nil }
        self.key = key
        before = note
        lines = Array(rest[range])
        place = range.lowerBound
        rest.removeSubrange(range)
        text = Self.note(note, with: rest)
    }

    /// `note` with the property back where it was. A note edited since keeps
    /// its edits, and a value the property was given meanwhile.
    func restored(in note: String) -> String {
        if note == text { return before }
        var now = NoteText.splitFrontmatter(note).0?.components(separatedBy: "\n") ?? []
        guard NoteText.frontmatterBlock(now, key: key) == nil else { return note }
        var spot = min(place, now.count)
        // Never between another property and the lines under it.
        while spot < now.count, let first = now[spot].first, " \t-".contains(first) { spot += 1 }
        now.insert(contentsOf: lines, at: spot)
        return Self.note(note, with: now)
    }

    /// `note` with these frontmatter lines; one left empty goes away.
    private static func note(_ note: String, with lines: [String]) -> String {
        guard lines.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return String(NoteText.splitFrontmatter(note).1) }
        return NoteText.replacingFrontmatter(note, with: lines) ?? "---\n" + lines.joined(separator: "\n") + "\n---\n" + note
    }
}
