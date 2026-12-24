import Foundation

/// A note's `# ` title line, changed with the file's name.
enum TitleLine {
    /// The text with its first title line saying `new`, when it said exactly
    /// `old`. The line may stand under the properties; one in code is none.
    static func renamed(_ text: String, from old: String, to new: String) -> String {
        guard let heading = IndexedNote(path: "", source: text, layout: .standard).headings.first(where: { $0.level == 1 && !$0.text.isEmpty }),
              heading.text == old else { return text }
        let source = text as NSString
        let line = source.lineRange(for: NSRange(location: heading.from, length: 0))
        let name = source.range(of: old, options: .literal, range: line)
        guard name.location != NSNotFound, source.substring(with: line).hasPrefix("#") else { return text }
        return source.replacingCharacters(in: name, with: new)
    }
}
