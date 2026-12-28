import AppKit

// Whole-block selection, as Notion (Mario 2026-12-19): a selection that
// crosses from one block into another takes both blocks whole; Esc selects
// the caret's block. With blocks selected, ⇧↑↓ takes one block more or gives
// one back, Tab / ⇧Tab nest them, ⌥⇧↑↓ moves them past the block beside them,
// ⌘⇧D duplicates them; Delete and ⌘X take them out with no empty line left,
// ⌘C works on them as on any selection. The block rule is the iPhone's (BlockModel).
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
            // An end resting on an empty line: more than one block goes whole
            // all the same, and one picked before keeps its card.
            guard let held = blocksBetweenEmptyLines(new, in: text), let top = held.first, let bottom = held.last,
                  held.count > 1 || (blockMode && NSUnionRange(top, new) == new) else { blockMode = false; return new }
            return pick(NSUnionRange(new, NSUnionRange(top, bottom)), from: new)
        }
        if first == last || NSLocationInRange(NSMaxRange(new) - 1, first) {
            // Still the one block: text, unless it is the whole block Esc
            // picked, or a page's card, which has no text to pick from.
            blockMode = (blockMode && new == first) || styler.pages.contains { $0.block == new }
            return new
        }
        return pick(NSUnionRange(first, last), from: new)
    }

    /// The blocks that a selection reaching `range` takes whole. When a key or
    /// the pointer extends it, the end already selected is the one that stays,
    /// which ⇧↑↓ reach out from.
    private func pick(_ blocks: NSRange, from range: NSRange) -> NSRange {
        blockMode = true
        guard let view = textView, view.arrow?.extends == true || view.isPressing else { return blocks }
        let before = view.selectedRange(), kept = before.location...NSMaxRange(before)
        let staysAtTop = kept.contains(range.location), staysAtBottom = kept.contains(NSMaxRange(range))
        if staysAtTop != staysAtBottom { blockAnchor = staysAtTop ? .top : .bottom }
        return blocks
    }

    /// The blocks `range` touches when each of its ends is in one or on an
    /// empty line; nil when one is in the title or the frontmatter.
    private func blocksBetweenEmptyLines(_ range: NSRange, in text: NSString) -> [NSRange]? {
        let endsClean = [range.location, NSMaxRange(range) - 1].allSatisfy { end in
            block(at: end, in: text) != nil || BlockModel.isBlank(text.substring(with: text.lineRange(for: NSRange(location: end, length: 0))))
        }
        return endsClean ? blocks(in: range, of: text) : nil
    }

    private func blocks(in range: NSRange, of text: NSString) -> [NSRange] {
        BlockModel.blocks(in: range, of: text) { styler.gripBlock(at: $0, in: text) }
    }

    /// ⇧↑↓ on selected blocks, a whole block a press. AppKit would move the
    /// far end of the selection from the block's first letter, so ⇧↑ after Esc
    /// dropped the block instead of taking the one above.
    private func reachBlocks(up: Bool) {
        guard let view = textView else { return }
        let text = view.string as NSString
        guard let reach = BlockReach.step(from: view.selectedRange(), anchor: blockAnchor, up: up, in: text, block: { styler.gripBlock(at: $0, in: text) }) else { return }
        blockAnchor = reach.anchor
        view.setSelectedRange(reach.range)
        view.scrollRangeToVisible(up ? NSRange(location: reach.range.location, length: 0) : NSRange(location: NSMaxRange(reach.range), length: 0))
    }

    /// Esc, ⇧↑↓, Tab and ⇧Tab while blocks are selected (or Esc on a caret).
    func handleBlockCommand(_ command: Selector) -> Bool {
        guard let view = textView else { return false }
        let sel = view.selectedRange()
        let text = view.string as NSString
        switch command {
        case #selector(NSResponder.cancelOperation(_:)) where view.deselectPost():
            return true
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
        case #selector(NSResponder.moveUpAndModifySelection(_:)), #selector(NSResponder.moveDownAndModifySelection(_:)):
            guard blockMode else { return false }
            reachBlocks(up: command == #selector(NSResponder.moveUpAndModifySelection(_:)))
            return true
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            guard blockMode else { return false }
            let step = command == #selector(NSResponder.insertTab(_:)) ? 1 : -1
            nestSelectedBlocks(by: step)
            return true
        default:
            return false
        }
    }

    /// Tab and ⇧Tab, ⌘] and ⌘[ on selected blocks: every item among them moves
    /// a step with what is under it, and words alone go into the item above or
    /// come out, as on the iPhone. One undo step, and they stay selected; a
    /// beep when nothing can move.
    func nestSelectedBlocks(by step: Int) {
        guard let view = textView, view.isEditable else { return }
        let text = view.string as NSString, blocks = selectedBlocks()
        // One item alone nests only under one above it.
        let line = text.lineRange(for: NSRange(location: blocks.first?.location ?? 0, length: 0))
        guard step < 0 || blocks.count != 1 || !BlockModel.isItem(text.substring(with: line)) || BlockModel.canIndent(line, in: text) else { NSSound.beep(); return }
        view.undoManager?.beginUndoGrouping()
        defer { view.undoManager?.endUndoGrouping() }
        guard let kept = nest(blocks, by: step, keeping: view.selectedRange(), isWhole: true) else { NSSound.beep(); return }
        blockMode = true
        view.setSelectedRange(kept)
    }

    /// Where the selected blocks go past the block above or below; nil when they stay.
    func placeForSelected(up: Bool, in text: NSString) -> Int? {
        guard let selection = textView?.selectedRange(),
              let place = BlockReach.place(past: selection, up: up, in: text, block: { styler.gripBlock(at: $0, in: text) }) else { return nil }
        // Under the first line of what is read alone, never over it.
        return styler.zoom.map { place > $0.location && place <= NSMaxRange($0) } == false ? nil : place
    }

    /// ⌥⇧↑↓ on selected blocks: they move together past the block above or
    /// below, one undo step, and stay selected.
    @discardableResult func moveSelectedBlocks(up: Bool) -> Bool {
        guard let view = textView else { return false }
        let text = view.string as NSString
        let sel = view.selectedRange()
        guard let target = placeForSelected(up: up, in: text), let move = BlockOps.relocate([sel], to: target, in: text), let landed = move.starts.first,
              editStaysInZoom(move.edit.range) else { return false }
        view.undoManager?.beginUndoGrouping()
        defer { view.undoManager?.endUndoGrouping() }
        guard replace(move.edit.range, with: move.edit.replacement) else { return false }
        renumber(around: landed)
        blockMode = true
        view.setSelectedRange(NSRange(location: landed, length: min(sel.length, (view.string as NSString).length - landed)))
        return true
    }

    /// Delete, Backspace and ⌘X on selected blocks: they go as with their
    /// menu's Delete, one undo step. False with no block selected.
    func removeSelectedBlocks() -> Bool {
        let blocks = selectedBlocks()
        guard let view = textView, view.isEditable, !blocks.isEmpty else { return false }
        view.undoManager?.beginUndoGrouping()
        defer { view.undoManager?.endUndoGrouping() }
        var isGone = false
        // Each removal is the app's own, whatever delete key asked for it.
        view.asOwnEdit { withoutCaretRules { isGone = remove(blocks, in: view.string as NSString) } }
        guard isGone else { return false }
        keepInPage()
        placeCaret(view.selectedRange().location)
        return true
    }

    /// Takes `blocks` out, all or none, and leaves the caret where they were.
    @discardableResult func remove(_ blocks: [NSRange], in text: NSString) -> Bool {
        let edits = PostBlock.removals(of: blocks, in: text)
        guard let view = textView, let first = edits.first, edits.allSatisfy({ editStaysInZoom($0.range) }) else { return false }
        for edit in edits.reversed() { replace(edit.range, with: edit.replacement) }
        let now = view.string as NSString
        let caret = first.replacement.isEmpty ? BlockGaps.caret(afterRemovalAt: first.range.location, in: now) : first.range.location
        blockMode = false
        view.setSelectedRange(NSRange(location: caret, length: 0))
        if now.length > 0 { renumber(around: min(caret, now.length - 1)) }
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

/// ⇧↑↓ over whole blocks: the selection grows away from its anchor and
/// shrinks back to it. Empty lines between blocks are passed, never a stop.
enum BlockReach {
    /// The end of the selected blocks that stays while the other one moves.
    enum Anchor { case top, bottom }

    /// The selection after one press, and the end it reaches out from; nil
    /// when there is nothing more that way. With no `anchor` it grows.
    static func step(from selection: NSRange, anchor: Anchor?, up: Bool, in text: NSString,
                     block: (_ line: NSRange) -> NSRange?) -> (range: NSRange, anchor: Anchor)? {
        let held = BlockModel.blocks(in: selection, of: text, block: block)
        guard let top = held.first, let bottom = held.last else { return nil }
        let nearEnd: Anchor = up ? .top : .bottom, farEnd: Anchor = up ? .bottom : .top
        // The anchor is at the end the press moves toward: give a block back.
        if held.count > 1, anchor == nearEnd {
            let kept = up ? NSUnionRange(top, held[held.count - 2]) : NSUnionRange(held[1], bottom)
            return (kept, nearEnd)
        }
        guard let beyond = closest(to: up ? top.location : NSMaxRange(bottom), up: up, in: text, block: block) else { return nil }
        return (NSUnionRange(beyond, NSUnionRange(top, bottom)), farEnd)
    }

    /// The closest block above or below `edge`, over empty lines only.
    static func closest(to edge: Int, up: Bool, in text: NSString, block: (NSRange) -> NSRange?) -> NSRange? {
        var at = edge
        while up ? (at > 0) : (at < text.length) {
            let line = text.lineRange(for: NSRange(location: up ? at - 1 : at, length: 0))
            if let found = block(line) { return found }
            guard BlockModel.isBlank(text.substring(with: line)) else { return nil }
            at = up ? line.location : NSMaxRange(line)
        }
        return nil
    }
}

/// The layout of a note. Without the keyboard AppKit paints a selection in a
/// grey of its own, whatever colour the view asks for, so a selection that
/// shows as cards or a ring gives it nothing to paint.
final class NoteLayoutManager: NSTextLayoutManager {
    var hidesSelection = false

    override func enumerateTextSegments(in range: NSTextRange, type: NSTextLayoutManager.SegmentType, options: NSTextLayoutManager.SegmentOptions = [],
                                        using block: (NSTextRange?, CGRect, CGFloat, NSTextContainer) -> Bool) {
        if hidesSelection, type == .selection { return }
        super.enumerateTextSegments(in: range, type: type, options: options, using: block)
    }
}

extension MacNoteTextView {
    /// Whole selected blocks wear the iPhone's cards, one per block, instead
    /// of the text highlight; none puts the highlight back. A selected post
    /// has its ring.
    func showBlockSelection(_ blocks: [NSRange]) {
        cardedBlocks = blocks
        placeBlockCards()
        let isHidden = !blockWashes.isEmpty || selectedPost != nil
        selectedTextAttributes = [.backgroundColor: isHidden ? NSColor.clear : MacTokens.ns(.accentSoft)]
        // AppKit places its highlight later in the same turn, so it needs no other call.
        (textLayoutManager as? NoteLayoutManager)?.hidesSelection = isHidden
    }

    /// The cards where their blocks are now: asked again after every layout
    /// (`placeEmbeds`), as a line above may have changed height since.
    func placeBlockCards() {
        if let first = cardedBlocks.first, let last = cardedBlocks.last { layOut(through: NSUnionRange(first, last)) }
        blockWashes = BlockCards.seamed(cardedBlocks.compactMap(blockWashFrame), gap: MacTokens.space1)
    }

    /// Lays the text out from the top of the screen down to `range`. A line
    /// laid out on its own sits as if the lines just restyled above it had no
    /// height: the first card was drawn one line too high, and a web card over
    /// the link card above it.
    func layOut(through range: NSRange) {
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let end = content.location(content.documentRange.location, offsetBy: min(NSMaxRange(range), (string as NSString).length)) else { return }
        var top = content.location(content.documentRange.location, offsetBy: range.location) ?? content.documentRange.location
        let shown = manager.textViewportLayoutController.viewportRange?.location ?? content.documentRange.location
        if shown.compare(top) == .orderedAscending { top = shown }
        if let span = NSTextRange(location: top, end: end) { manager.ensureLayout(for: span) }
    }
}
