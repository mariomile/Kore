import Foundation

/// What ⌘A selects first, on both apps: the words of the block the selection is
/// in. Pressed again it takes the whole note.
enum BlockWords {
    /// A code block's lines, a table's cell, a quote's lines, else the line's.
    /// Nil when there are none, they are all selected already, or the selection
    /// goes past them. `start` and `end` say where a line's words do, as the
    /// page shows them.
    static func around(_ selection: NSRange, in text: NSString, fences: [NSRange], start: (_ line: NSRange) -> Int, end: (_ line: NSRange) -> Int) -> NSRange? {
        let line = BlockModel.line(at: selection.location, in: text), words: NSRange
        if let fence = fences.first(where: { NSLocationInRange(line.location, $0) }) {
            let first = NSMaxRange(BlockModel.line(at: fence.location, in: text))
            let last = BlockModel.isClosed(fence, in: text) ? BlockModel.line(at: NSMaxRange(fence) - 1, in: text).location - 1 : NSMaxRange(fence)
            words = NSRange(location: first, length: max(0, last - first))
        } else if EditorSyntax.table(text, line) != nil {
            let cells = EditorSyntax.tableCells(text.substring(with: ImageAtoms.content(of: line, in: text))).cells
            guard let cell = cells.last(where: { line.location + $0.location <= selection.location }) else { return nil }
            words = EditorSyntax.words(ofCell: NSRange(location: line.location + cell.location, length: cell.length), in: text)
        } else {
            let block = EditorSyntax.quote(text, line) ?? line
            let first = start(BlockModel.line(at: block.location, in: text))
            words = NSRange(location: first, length: max(0, end(BlockModel.line(at: max(block.location, NSMaxRange(block) - 1), in: text)) - first))
        }
        return words.length > 0 && words != selection && NSUnionRange(words, selection) == words ? words : nil
    }
}
