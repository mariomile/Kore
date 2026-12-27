import Foundation

/// The words a selection takes in, line by line and cell by cell: what a mark
/// or a link may go around. A line's own marker, its `^id`, a table's pipes
/// and whatever the page draws in its own way are none.
///
/// Foundation only: text in, ranges out.
struct SelectedWords {
    /// What is selected of them, the spaces around it left out.
    var range: NSRange
    /// All the words of their line, or of their cell.
    let place: NSRange
    let isInCell: Bool

    /// None where only spaces are selected.
    private init?(_ selection: NSRange, of place: NSRange, isInCell: Bool, in text: NSString) {
        let selected = NSIntersectionRange(selection, place)
        guard selected.length > 0 else { return nil }
        let words = EditorSyntax.words(ofCell: selected, in: text)
        guard words.length > 0 else { return nil }
        (range, self.place, self.isInCell) = (words, place, isInCell)
    }

    /// Top to bottom. `zoom` is the page open in the note.
    static func all(in selection: NSRange, of text: NSString, zoom: NSRange?) -> [SelectedWords] {
        var found: [SelectedWords] = []
        each(in: selection, of: text, zoom: zoom) { found.append($0); return true }
        return found
    }

    /// Top to bottom, until `visit` says no. `zoom` is the open page.
    static func each(in selection: NSRange, of text: NSString, zoom: NSRange?, _ visit: (SelectedWords) -> Bool) {
        let protected = BlockModel.protectedRanges(text), walks = LazyWalks()
        // A page reads as one card until it is opened.
        let pages = PageBlocks.closed(PageBlocks.all(in: text, skipping: protected), zoom: zoom)
        let closed = [protected.frontmatter].compactMap { $0 } + protected.fences + pages.map(\.block)
        var at = selection.location
        while at < NSMaxRange(selection) {
            let line = BlockModel.line(at: at, in: text)
            if let block = closed.first(where: { NSLocationInRange(line.location, $0) }) {
                at = NSMaxRange(block)
            } else if let table = EditorSyntax.table(text, line, walks: walks) {
                for cell in TableKeys.words(in: table.rows, of: text, touching: selection) {
                    if let words = SelectedWords(selection, of: cell, isInCell: true, in: text), !visit(words) { return }
                }
                at = NSMaxRange(table.block)
            } else {
                if let place = words(of: line, in: text, walks),
                   let words = SelectedWords(selection, of: place, isInCell: false, in: text), !visit(words) { return }
                at = max(NSMaxRange(line), at + 1)
            }
        }
    }

    /// Nil for a line the page draws as something else: a rule, a card, a
    /// picture, a post, a comment out of sight. The words under a post are words.
    private static func words(of line: NSRange, in text: NSString, _ walks: LazyWalks) -> NSRange? {
        let read = NoteLine(line, in: text), raw = text.substring(with: NSRange(location: line.location, length: read.end - line.location))
        guard !BlockModel.isBlank(raw), !EditorSyntax.isRule(raw), EditorSyntax.cardURL(raw) == nil, EmbedSyntax.iframe(raw) == nil,
              PostBlock.at(line.location, in: text, walks: walks) == nil else { return nil }
        let markers = NSMaxRange((raw as NSString).range(of: markers, options: .regularExpression))
        let start = max(read.words, line.location + max(markers, NoteMarks.definition(raw)?.words ?? 0))
        var place = NSRange(location: start, length: max(0, read.wordsEnd - start))
        // A line may end in a separator that is no `\n`, as pasted text has.
        while place.length > 0, let last = Unicode.Scalar(text.character(at: NSMaxRange(place) - 1)), CharacterSet.newlines.contains(last) { place.length -= 1 }
        let drawn = InlinePairs.outOfWords(in: place, of: text).reduce(NSMutableString(string: text.substring(with: place))) { rest, gone in
            rest.replaceCharacters(in: NSRange(location: gone.location - place.location, length: gone.length), with: String(repeating: " ", count: gone.length))
            return rest
        }
        return BlockModel.isBlank(drawn as String) ? nil : place
    }

    /// All the markers a line starts with, one in the other (`> - [ ] `, `1) `),
    /// a heading's last. A marker with nothing after it is one too.
    private static let markers = #"^(?:[ \t]*(?:>|(?:[-*+]|\d+[.)])(?:[ \t]+\#(TaskMarks.box))?(?:[ \t]+|$)))*[ \t]*(?:#{1,6}(?:[ \t]+|$))?"#
}
