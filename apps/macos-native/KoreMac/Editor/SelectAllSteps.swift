import AppKit

extension MacNoteTextView {
    /// ⌘A takes the words of the block the caret is in, then the whole note.
    override func selectAll(_ sender: Any?) {
        let selection = selectedRange()
        guard takenByAll != selection || selection.length == 0, let words = wordsOfBlock(around: selection) else { return super.selectAll(sender) }
        setSelectedRange(words)
        takenByAll = selectedRange()
    }

    /// The words of the block that holds all of `selection`: a code block's
    /// lines, a table's cell, a quote's lines, else the line's. Nil when there
    /// are none, or they are all selected already.
    private func wordsOfBlock(around selection: NSRange) -> NSRange? {
        guard session?.blockMode != true, selectedPost == nil, selectedPicture == nil, let styler else { return nil }
        let text = string as NSString, line = BlockModel.line(at: selection.location, in: text), words: NSRange
        if let fence = styler.fences.first(where: { NSLocationInRange(line.location, $0) }) {
            let start = NSMaxRange(BlockModel.line(at: fence.location, in: text))
            let end = BlockModel.isClosed(fence, in: text) ? BlockModel.line(at: NSMaxRange(fence) - 1, in: text).location - 1 : NSMaxRange(fence)
            words = NSRange(location: start, length: max(0, end - start))
        } else if EditorSyntax.table(text, line) != nil {
            let cells = EditorSyntax.tableCells(text.substring(with: MacMarkdownStyler.trimmingNewline(line, text))).cells
            guard let cell = cells.last(where: { line.location + $0.location <= selection.location }) else { return nil }
            words = EditorSyntax.words(ofCell: NSRange(location: line.location + cell.location, length: cell.length), in: text)
        } else {
            let block = EditorSyntax.quote(text, line) ?? line
            let start = firstWord(after: block.location) ?? block.location
            let end = wordsEnd(of: BlockModel.line(at: max(block.location, NSMaxRange(block) - 1), in: text))
            words = NSRange(location: start, length: max(0, end - start))
        }
        return words.length > 0 && words != selection && NSUnionRange(words, selection) == words ? words : nil
    }
}
