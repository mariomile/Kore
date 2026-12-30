import AppKit

/// The line that closes a code block is out of sight: a letter in it would
/// leave the block open, so the caret passes over it.
extension MacNoteTextView {
    /// The closing line of a code block, when `offset` is on it.
    func codeCloser(at offset: Int) -> NSRange? {
        guard let styler, styler.marks != .show else { return nil }
        let text = string as NSString, line = BlockModel.line(at: offset, in: text)
        guard line.length > 0, let fence = styler.fences.first(where: { NSLocationInRange(line.location, $0) }), NSMaxRange(fence) == NSMaxRange(line),
              fence.location != line.location, BlockModel.isClosed(fence, in: text) else { return nil }
        return line
    }

    /// The end of the last line of code over the closing line the caret is on.
    var codeEndOverCaret: Int? {
        let caret = selectedRange()
        guard caret.length == 0 else { return nil }
        return codeCloser(at: caret.location).map { $0.location - 1 }
    }

    /// Where an arrow or a press goes: never into the line that closes a code
    /// block, where a letter would leave it open, but past it, or back to the
    /// code. With nothing under the block its end is the place to go on from.
    func outOfCloser(_ proposed: NSRange) -> NSRange {
        guard proposed.length == 0, isPressing || arrow?.extends == false, let closer = codeCloser(at: proposed.location) else { return proposed }
        let caret = selectedRange(), isBack = !isPressing && proposed.location < caret.location
        let under = edge(beside: closer, forward: true)
        if isBack || (isPressing && under != nil) {
            let edge = closer.location - 1
            return NSRange(location: arrow?.column.map { place(at: $0, edge) } ?? edge, length: 0)
        }
        guard let under else { return NSRange(location: NSMaxRange(MacMarkdownStyler.trimmingNewline(closer, string as NSString)), length: 0) }
        return ontoSolid(NSRange(location: arrow?.column.map { place(at: $0, under) } ?? under, length: 0))
    }
}
