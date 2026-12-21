import AppKit

// Whole-block selection, as Notion (Mario 2026-12-19): a selection that
// crosses from one block into another takes both blocks whole; Esc selects
// the caret's block. With blocks selected, Tab / ⇧Tab nest them, ⌥⇧↑↓ moves
// them past the block beside them, ⌘⇧D duplicates them; Delete and ⌘C work
// on them as on any selection. The block rule is the iPhone's (BlockModel).
extension EditorSession {
    /// The block the line at `location` belongs to, as the grip carries it.
    private func block(at location: Int, in text: NSString) -> NSRange? {
        guard text.length > 0 else { return nil }
        let line = text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
        return styler.gripBlock(at: line, in: text)
    }

    /// A selection reaching into a second block grows to cover every block
    /// it touches; inside one block it stays text.
    func snappedToBlocks(_ new: NSRange) -> NSRange {
        guard let view = textView, new.length > 0 else { blockMode = false; return new }
        let text = view.string as NSString
        guard let first = block(at: new.location, in: text), let last = block(at: NSMaxRange(new) - 1, in: text) else {
            // An arrow resting on an empty line on its way to the next block
            // keeps the blocks picked so far in their cards.
            blockMode = blockMode && holdsWholeBlocks(new, in: text)
            return new
        }
        if first == last || NSLocationInRange(NSMaxRange(new) - 1, first) {
            // Still the one block: text, unless it is the whole block Esc
            // picked, or a page's card, which has no text to pick from.
            blockMode = (blockMode && new == first) || styler.pages.contains { $0.block == new }
            return new
        }
        blockMode = true
        return NSUnionRange(first, last)
    }

    /// Whether `range` is whole blocks and empty lines, nothing else at its
    /// ends: no part of a block, no title, no frontmatter.
    private func holdsWholeBlocks(_ range: NSRange, in text: NSString) -> Bool {
        let endsClean = [range.location, NSMaxRange(range) - 1].allSatisfy { end in
            block(at: end, in: text) != nil || BlockModel.isBlank(text.substring(with: text.lineRange(for: NSRange(location: end, length: 0))))
        }
        let covered = blocks(in: range, of: text)
        return endsClean && !covered.isEmpty && covered.allSatisfy { NSIntersectionRange($0, range) == $0 }
    }

    private func blocks(in range: NSRange, of text: NSString) -> [NSRange] {
        BlockModel.blocks(in: range, of: text) { styler.gripBlock(at: $0, in: text) }
    }

    /// Esc, Tab and ⇧Tab while blocks are selected (or Esc on a caret).
    func handleBlockCommand(_ command: Selector) -> Bool {
        guard let view = textView else { return false }
        let sel = view.selectedRange()
        let text = view.string as NSString
        switch command {
        case #selector(NSResponder.cancelOperation(_:)):
            if blockMode {
                blockMode = false
                view.setSelectedRange(NSRange(location: sel.location, length: 0))
                return true
            }
            // A zoom steps out first; a text selection collapses as usual.
            guard sel.length == 0, styler.zoom == nil, let block = block(at: sel.location, in: text) else { return false }
            blockMode = true
            view.setSelectedRange(block)
            return true
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            guard blockMode else { return false }
            let step = command == #selector(NSResponder.insertTab(_:)) ? 1 : -1
            if step > 0, !BlockModel.canIndent(text.lineRange(for: NSRange(location: sel.location, length: 0)), in: text) { NSSound.beep(); return true }
            view.undoManager?.beginUndoGrouping()
            let deltas = nest(sel, by: step)
            view.undoManager?.endUndoGrouping()
            let gained = deltas.reduce(0, +)
            blockMode = true
            view.setSelectedRange(NSRange(location: sel.location, length: max(0, sel.length + gained)))
            return true
        default:
            return false
        }
    }

    /// ⌥⇧↑↓ on selected blocks: they move together past the block above or
    /// below, one undo step, and stay selected.
    func moveSelectedBlocks(up: Bool) -> Bool {
        guard let view = textView else { return false }
        let text = view.string as NSString
        let sel = view.selectedRange()
        let target: Int
        if up {
            guard sel.location > 0, let above = block(at: sel.location - 1, in: text) else { return false }
            target = text.lineRange(for: NSRange(location: above.location, length: 0)).location
        } else {
            guard NSMaxRange(sel) < text.length, let below = block(at: NSMaxRange(sel), in: text) else { return false }
            target = NSMaxRange(below)
        }
        guard let move = BlockOps.relocate(sel, to: target, in: text), editStaysInZoom(move.range) else { return false }
        view.undoManager?.beginUndoGrouping()
        defer { view.undoManager?.endUndoGrouping() }
        guard replace(move.range, with: move.replacement) else { return false }
        renumber(around: move.caret)
        blockMode = true
        // relocate's caret is where the moved text now starts.
        view.setSelectedRange(NSRange(location: move.caret, length: min(sel.length, (view.string as NSString).length - move.caret)))
        return true
    }

    /// ⌘⇧D on selected blocks: a copy of them right under them, selected.
    func duplicateSelectedBlocks() {
        guard let view = textView else { return }
        let text = view.string as NSString
        let sel = view.selectedRange()
        let copy = BlockOps.duplicate(sel, in: text)
        view.undoManager?.beginUndoGrouping()
        defer { view.undoManager?.endUndoGrouping() }
        guard replace(NSRange(location: copy.at, length: 0), with: copy.text) else { return }
        let lead = copy.text.hasPrefix("\n") ? 1 : 0
        renumber(around: copy.at + lead)
        blockMode = true
        // A copy's line ids may be shorter than the original's.
        let length = (copy.text as NSString).length - lead
        view.setSelectedRange(NSRange(location: copy.at + lead, length: min(length, (view.string as NSString).length - copy.at - lead)))
    }

    /// The whole blocks a block-mode selection covers, top to bottom.
    func selectedBlocks() -> [NSRange] {
        guard blockMode, let view = textView else { return [] }
        return blocks(in: view.selectedRange(), of: view.string as NSString)
    }
}

extension MacNoteTextView {
    /// Whole selected blocks wear the iPhone's cards, one per block, instead
    /// of the text highlight; none puts the highlight back.
    func showBlockSelection(_ blocks: [NSRange]) {
        blockWashes = BlockCards.seamed(blocks.compactMap(blockWashFrame), gap: MacTokens.space1)
        let highlight = blockWashes.isEmpty ? MacTokens.ns(.accentSoft) : NSColor.clear
        selectedTextAttributes = [.backgroundColor: highlight]
    }
}
