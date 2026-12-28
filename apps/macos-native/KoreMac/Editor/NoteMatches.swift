import Foundation

/// Where a note says the words Find looks for, first to last.
struct NoteMatches: Equatable {
    private(set) var ranges: [NSRange] = []

    init() {}

    /// Every place `text` says `words`, whatever their case, but for what
    /// makes a line a page (`^page-…`) and what `isHidden` leaves out.
    init(of words: String, in text: NSString, isHidden: (NSRange) -> Bool = { _ in false }) {
        guard !words.isEmpty else { return }
        var from = 0
        while from < text.length {
            let hit = text.range(of: words, options: .caseInsensitive, range: NSRange(location: from, length: text.length - from))
            guard hit.location != NSNotFound, hit.length > 0 else { break }
            from = NSMaxRange(hit)
            if !Self.isPageMark(hit, in: text), !isHidden(hit) { ranges.append(hit) }
        }
    }

    /// The match an arrow goes to from `place` (the match shown, or the
    /// caret), round the note's end or start; nil with no match.
    func step(from place: NSRange, forward: Bool) -> Int? {
        guard !ranges.isEmpty else { return nil }
        return forward
            ? ranges.firstIndex { $0.location >= NSMaxRange(place) } ?? 0
            : ranges.lastIndex { NSMaxRange($0) <= place.location } ?? ranges.count - 1
    }

    private static func isPageMark(_ hit: NSRange, in text: NSString) -> Bool {
        let line = text.lineRange(for: hit)
        let mark = text.range(of: "^page-", options: .literal, range: line)
        guard mark.location != NSNotFound, NSMaxRange(hit) > mark.location else { return false }
        return EmbedSyntax.pageId(text.substring(with: ImageAtoms.content(of: line, in: text))) != nil
    }
}
