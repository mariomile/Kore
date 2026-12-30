import AppKit

extension MacNoteTextView {
    /// ⌘A takes the words of the block the caret is in, then the whole note.
    override func selectAll(_ sender: Any?) {
        let selection = selectedRange()
        guard takenByAll != selection || selection.length == 0, let words = wordsOfBlock(around: selection) else { return super.selectAll(sender) }
        setSelectedRange(words)
        takenByAll = selectedRange()
    }

    /// The words of the block that holds all of `selection`; nil when there
    /// are none, or they are all selected already.
    private func wordsOfBlock(around selection: NSRange) -> NSRange? {
        guard session?.blockMode != true, selectedPost == nil, selectedPicture == nil, let styler else { return nil }
        return BlockWords.around(selection, in: string as NSString, fences: styler.fences, start: { firstWord(after: $0.location) ?? $0.location }, end: wordsEnd(of:))
    }
}
