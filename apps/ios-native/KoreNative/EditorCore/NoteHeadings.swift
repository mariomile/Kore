import Foundation

/// The headings a reader sees in a note, wherever they stand: at the margin,
/// in the text of an item, or an item's own words (`- ## Trips`). The outline,
/// a link to a heading and the Mac's folds read them here.
enum NoteHeadings {
    /// Top to bottom, the properties and code skipped. It looks for `# `, not
    /// at every line: a note's sections are read again on a key.
    static func all(in text: NSString, skipping protected: (frontmatter: NSRange?, fences: [NSRange])? = nil) -> [NoteLine] {
        let (frontmatter, fences) = protected ?? BlockModel.protectedRanges(text)
        var headings: [NoteLine] = []
        var from = frontmatter.map(NSMaxRange) ?? 0
        while from < text.length {
            let mark = text.range(of: "# ", options: .literal, range: NSRange(location: from, length: text.length - from))
            guard mark.location != NSNotFound else { break }
            let range = text.lineRange(for: mark)
            from = NSMaxRange(range)
            if let fence = fences.last(where: { NSLocationInRange(range.location, $0) }) { from = max(from, NSMaxRange(fence)); continue }
            let line = NoteLine(range, in: text)
            if line.heading != nil { headings.append(line) }
        }
        return headings
    }

    /// The words of `heading` as a reader sees them: no link syntax, marks or `^id`.
    static func words(of heading: NoteLine, in text: NSString) -> String {
        let start = heading.words
        return EmbedSyntax.plain(text.substring(with: NSRange(location: start, length: max(0, heading.wordsEnd - start))))
    }
}
