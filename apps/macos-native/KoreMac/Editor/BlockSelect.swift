import AppKit

// Whole-block selection, as Notion (Mario 2026-12-19): a selection that
// crosses from one block into another takes both blocks whole; Esc selects
// the caret's block. With blocks selected, ↑↓ go to the block beside, ⇧ and an
// arrow takes one block more or gives one back, Tab / ⇧Tab nest them, ⌥⇧↑↓ moves them past the block beside them,
// ⌘⇧D duplicates them; Delete and ⌘X take them out with no empty line left,
// ⌘C works on them as on any selection. The block rule is the iPhone's (BlockModel).
extension EditorSession {
    /// The block the line at `location` belongs to, as the grip carries it.
    private func block(at location: Int, in text: NSString) -> NSRange? {
        guard text.length > 0 else { return nil }
        let line = text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
        return BlockModel.reader(of: text, fences: styler.fences)(line)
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
            // A divider or a link's card has none either.
            blockMode = (blockMode && new == first) || styler.pages.contains { $0.block == new } || view.solidBlock(at: new.location) == new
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
        BlockModel.blocks(in: range, of: text, block: BlockModel.reader(of: text, fences: styler.fences))
    }

    /// ⇧↑↓ on selected blocks, a whole block a press. AppKit would move the
    /// far end of the selection from the block's first letter, so ⇧↑ after Esc
    /// dropped the block instead of taking the one above.
    private func reachBlocks(up: Bool) {
        guard let view = textView else { return }
        let text = view.string as NSString
        guard let reach = BlockReach.step(from: view.selectedRange(), anchor: blockAnchor, up: up, in: text, block: BlockModel.reader(of: text, fences: styler.fences)) else { return }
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
            if view.deselectSolid() { return true }
            if blockMode {
                backIntoBlock()
                return true
            }
            // Words selected let go, the caret at the end that moved.
            if sel.length > 0 {
                guard view.selectedPicture == nil else { return false }
                view.setSelectedRange(NSRange(location: view.movingEnd ?? NSMaxRange(sel), length: 0))
                return true
            }
            guard let block = block(at: sel.location, in: text) else { return false }
            blockMode = true
            view.setSelectedRange(block)
            leftCaret = (block, sel.location)
            return true
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
            return stepBlock(up: command == #selector(NSResponder.moveUp(_:)))
        case #selector(NSResponder.moveLeftAndModifySelection(_:)), #selector(NSResponder.moveRightAndModifySelection(_:)),
             #selector(NSResponder.moveWordLeftAndModifySelection(_:)), #selector(NSResponder.moveWordRightAndModifySelection(_:)):
            // One block alone gives letters back, as words do.
            guard selectedBlocks().count > 1 else { return false }
            reachBlocks(up: NSStringFromSelector(command).contains("Left"))
            return true
        case #selector(NSResponder.insertNewline(_:)):
            // Return on one block goes back to writing in it, as on a card of Notion's.
            guard view.selectedSolid == nil, view.selectedPost == nil, view.selectedPicture == nil, !styler.pages.contains(where: { $0.block == sel }),
                  selectedBlocks().count == 1 else { return false }
            backIntoBlock()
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
            return view.staysOnThing(command)
        }
    }

    /// ↑↓ on selected blocks: the one above or below them is selected instead,
    /// none past the first and the last one shown. A thing the caret stops on
    /// is left as the caret leaves it, unless these keys came to it.
    private func stepBlock(up: Bool) -> Bool {
        guard blockMode, let view = textView else { return false }
        let picked = view.selectedRange(), text = view.string as NSString
        let isThing = view.selectedSolid != nil || view.selectedPost != nil || view.selectedPicture != nil || styler.pages.contains { $0.block == picked }
        guard !isThing || leftCaret?.block == picked else { return false }
        guard let beside = BlockReach.closest(to: up ? picked.location : NSMaxRange(picked), up: up, in: text, block: BlockModel.reader(of: text, fences: styler.fences)),
              styler.zoom.map({ beside.location > $0.location && NSMaxRange(beside) <= NSMaxRange($0) }) != false else { return true }
        view.setSelectedRange(beside)
        leftCaret = (beside, view.wordsEnd(of: BlockModel.line(at: beside.location, in: text)))
        view.scrollRangeToVisible(beside)
        return true
    }

    /// From the selected blocks to the words: the caret where Esc found it, or
    /// at the end of the first block's own line.
    private func backIntoBlock() {
        guard let view = textView else { return }
        let selection = view.selectedRange(), text = view.string as NSString
        let left = leftCaret.flatMap { $0.block == selection ? $0.caret : nil }
        blockMode = false
        view.setSelectedRange(NSRange(location: left ?? view.wordsEnd(of: BlockModel.line(at: selection.location, in: text)), length: 0))
    }

    /// Tab and ⇧Tab, ⌘] and ⌘[ on selected blocks: every item among them moves
    /// a step with what is under it, and words alone go into the item above or
    /// come out, as on the iPhone. One undo step, and they stay selected; a
    /// beep when nothing can move.
    func nestSelectedBlocks(by step: Int) {
        guard let view = textView, view.isEditable else { return }
        let text = view.string as NSString, blocks = selectedBlocks()
        if !canNest(blocks, by: step, in: text) || !nest(blocks, by: step) { NSSound.beep() }
    }

    /// Delete, Backspace and ⌘X on selected blocks: they go as with their
    /// menu's Delete. False with no block selected.
    func removeSelectedBlocks() -> Bool {
        let blocks = selectedBlocks()
        guard let view = textView, !blocks.isEmpty else { return false }
        var isGone = false
        // Each removal is the app's own, whatever delete key asked for it.
        view.asOwnEdit { isGone = takeOut(blocks, keepingWords: true) }
        return isGone
    }

    /// The whole blocks a block-mode selection covers, top to bottom.
    func selectedBlocks() -> [NSRange] {
        guard blockMode, let view = textView else { return [] }
        return blocks(in: view.selectedRange(), of: view.string as NSString)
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
    /// or picture has its ring.
    func showBlockSelection(_ blocks: [NSRange]) {
        cardedBlocks = blocks
        placeBlockCards()
        let isHidden = !blockWashes.isEmpty || selectedPost != nil || selectedPicture != nil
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
