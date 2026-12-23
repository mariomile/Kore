import Foundation

extension NoteText {
    /// Nothing written yet, so the page asks its prompt where the first words
    /// would go, at the end: no text, or only properties, a title and empty
    /// markers above an empty last line. The last character answers for
    /// nearly every note, so a key costs nothing here.
    static func asksPrompt(_ text: NSString) -> Bool {
        guard text.length > 0 else { return true }
        // Longer than any empty page, its properties included.
        guard text.length < 4096, [10, 32].contains(text.character(at: text.length - 1)) else { return false }
        let lines = splitFrontmatter(text as String).1.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let markers: Set = ["", "-", "*", "+", "- [ ]", "* [ ]", "+ [ ]"]
        return lines.allSatisfy { markers.contains($0) || $0.hasPrefix("# ") } && lines.last?.hasPrefix("#") != true
    }
}
