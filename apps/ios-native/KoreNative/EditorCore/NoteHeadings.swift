import Foundation

/// The headings a reader sees in a note, wherever they stand: at the margin,
/// in the text of an item, or an item's own words (`- ## Trips`). The outline,
/// a link to a heading and the Mac's folds read them here.
enum NoteHeadings {
    /// Top to bottom, the properties and code skipped.
    static func all(in text: NSString, skipping protected: (frontmatter: NSRange?, fences: [NSRange])? = nil) -> [NoteLine] {
        let (frontmatter, fences) = protected ?? BlockModel.protectedRanges(text)
        return Array(from(frontmatter.map(NSMaxRange) ?? 0, in: text, fences: fences))
    }

    /// Those from `start` on, each read when it is asked for. It looks for
    /// `# `, not at every line: a note's sections are read again on a key.
    static func from(_ start: Int, in text: NSString, fences: [NSRange]) -> some Sequence<NoteLine> {
        sequence(state: start) { cursor -> NoteLine? in
            while cursor < text.length {
                let mark = text.range(of: "# ", options: .literal, range: NSRange(location: cursor, length: text.length - cursor))
                guard mark.location != NSNotFound else { return nil }
                let range = text.lineRange(for: mark)
                cursor = NSMaxRange(range)
                if let fence = fences.last(where: { NSLocationInRange(range.location, $0) }) { cursor = max(cursor, NSMaxRange(fence)); continue }
                let line = NoteLine(range, in: text)
                if line.heading != nil { return line }
            }
            return nil
        }
    }

    /// The first heading that says `name`, as a link to it is written: capitals
    /// and accents aside.
    static func first(named name: String, in text: NSString) -> NoteLine? {
        let fold = { (words: String) in
            words.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        let wanted = fold(name)
        return all(in: text).first { fold(written($0, in: text)) == wanted }
    }

    /// The words of `heading` as they are in the file, its `^id` left out.
    private static func written(_ heading: NoteLine, in text: NSString) -> String {
        text.substring(with: NSRange(location: heading.words, length: max(0, heading.wordsEnd - heading.words)))
    }

    /// The words of `heading` as a reader sees them: no link syntax, marks or `^id`.
    static func words(of heading: NoteLine, in text: NSString) -> String {
        EmbedSyntax.plain(written(heading, in: text))
    }
}

// Here and not in `Vault/`, which the widgets and the share sheet compile without the headings.
extension BlockIds {
    /// Where the line `fragment` names starts in `text`: the line ending in
    /// `^id` (for an id alone on its line, the line above), or the heading
    /// whose words match. Nil when the note has no such line.
    static func offset(of fragment: String, in text: String) -> Int? {
        fragment.hasPrefix("^") ? offset(ofId: String(fragment.dropFirst()), in: text)
            : NoteHeadings.first(named: fragment, in: text as NSString)?.range.location
    }
}
