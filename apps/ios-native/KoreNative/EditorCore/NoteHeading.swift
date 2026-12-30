import Foundation

/// One heading of a note, as its outline lists it and a `[[Note#Heading]]`
/// link finds it: one rule for both apps.
struct NoteHeading: Hashable, Sendable {
    let level: Int
    /// The words a reader sees: no `[[ ]]`, link syntax, marks or block id.
    let text: String
    /// Where its line starts in the note, in UTF-16 (the editor's units).
    let location: Int

    var name: String { text.isEmpty ? "Untitled heading" : text }

    init(_ line: NoteLine, in text: NSString) {
        level = line.level ?? 1
        self.text = EmbedSyntax.plain(text.substring(with: NSRange(location: line.words, length: max(0, line.wordsEnd - line.words))))
        location = line.range.location
    }

    /// Every heading of the note, its title included, wherever it stands: at
    /// the margin, in the text of an item, or an item's own words (`- ## Trips`).
    static func all(in note: String) -> [NoteHeading] {
        let text = note as NSString
        return lines(in: text).map { NoteHeading($0, in: text) }
    }

    /// The lines those headings are, top to bottom; the properties and the
    /// code blocks have none.
    static func lines(in text: NSString, skipping protected: (frontmatter: NSRange?, fences: [NSRange])? = nil) -> [NoteLine] {
        let (frontmatter, fences) = protected ?? BlockModel.protectedRanges(text)
        return Array(lines(from: frontmatter.map(NSMaxRange) ?? 0, in: text, fences: fences))
    }

    /// Those from `start` on, each read when it is asked for. It goes from one
    /// `#` to the next: a long note's other lines are never read, on any key.
    static func lines(from start: Int, in text: NSString, fences: [NSRange]) -> some Sequence<NoteLine> {
        sequence(state: start) { at -> NoteLine? in
            while at < text.length {
                let sign = text.range(of: "#", options: .literal, range: NSRange(location: at, length: text.length - at))
                guard sign.location != NSNotFound else { return nil }
                let line = text.lineRange(for: NSRange(location: sign.location, length: 0))
                at = NSMaxRange(line)
                if let fence = fences.last(where: { NSLocationInRange(line.location, $0) }) { at = max(at, NSMaxRange(fence)); continue }
                if let heading = NoteLine.headed(line, in: text) { return heading }
            }
            return nil
        }
    }

    /// The note's sections: its headings less the title, which is a level 1
    /// heading on the first line with words.
    static func sections(in note: String) -> [NoteHeading] {
        let headings = all(in: note)
        guard let first = headings.first, first.level == 1 else { return headings }
        let text = note as NSString
        let start = BlockModel.frontmatter(text).map(NSMaxRange) ?? 0
        let above = text.substring(with: NSRange(location: start, length: first.location - start))
        return BlockModel.isBlank(above) ? Array(headings.dropFirst()) : headings
    }

    /// The heading a link's `#name` leads to: the first with those words,
    /// whatever their capitals, accents or marks.
    static func named(_ name: String, in note: String) -> NoteHeading? {
        let fold = { (words: String) in
            words.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        let wanted = fold(EmbedSyntax.plain(name))
        return all(in: note).first { fold($0.text) == wanted }
    }

    /// How many words each of `headings` has under it, down to the next one:
    /// what a reader would count, so a bullet's dash or a divider is none.
    static func words(under headings: [NoteHeading], in note: String) -> [Int] {
        let text = note as NSString
        return headings.indices.map { index in
            let start = NSMaxRange(text.lineRange(for: NSRange(location: headings[index].location, length: 0)))
            let end = index + 1 < headings.count ? headings[index + 1].location : text.length
            guard end > start else { return 0 }
            return text.substring(with: NSRange(location: start, length: end - start))
                .split(whereSeparator: \.isWhitespace).count { $0.contains { $0.isLetter || $0.isNumber } }
        }
    }

    /// Which of `headings` is being read at `offset`: the last one at or
    /// above it, else the first.
    static func reading(_ headings: [NoteHeading], at offset: Int) -> Int {
        var low = 0, high = headings.count - 1, found = 0
        while low <= high {
            let middle = (low + high) / 2
            if headings[middle].location <= offset { found = middle; low = middle + 1 } else { high = middle - 1 }
        }
        return found
    }
}

// Here and not beside the ids: the widgets and the share sheet compile those
// without the note's headings.
extension BlockIds {
    /// The offset of the line `fragment` names in `text`: the line ending in
    /// `^id` (for an id alone on its line, the line above), or the heading
    /// whose words match. Nil when the note has no such line.
    static func offset(of fragment: String, in text: String) -> Int? {
        guard fragment.hasPrefix("^") else { return NoteHeading.named(fragment, in: text)?.location }
        let ns = text as NSString
        var lines: [NSRange] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, range, _, _ in
            lines.append(range)
        }
        let wanted = String(fragment.dropFirst()).lowercased()
        guard let index = lines.firstIndex(where: { id(of: ns.substring(with: $0))?.lowercased() == wanted }) else { return nil }
        let line = ns.substring(with: lines[index])
        let alone = line.trimmingCharacters(in: .whitespaces).hasPrefix("^")
        return alone && index > 0 ? lines[index - 1].location : lines[index].location
    }
}
