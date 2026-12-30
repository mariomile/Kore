import AppKit

/// What every change of whole blocks leaves behind, asked by a key, the menu or
/// the grip: one undo step, the blocks picked still picked, and the caret in the
/// words it was in, also when the blocks are others. Where they go is `BlockMove`.
extension EditorSession {
    /// Runs `change`, which has something to write and says where the selection
    /// goes after it; nil when the note refused it.
    @discardableResult
    func changingBlocks(_ change: () -> NSRange?) -> Bool {
        guard let view = textView, view.isEditable else { return false }
        let isPicked = blockMode
        view.breakUndoCoalescing()
        view.undoManager?.beginUndoGrouping()
        defer { view.undoManager?.endUndoGrouping() }
        view.keepBlocksOnUndo()
        var landed: NSRange?
        withoutCaretRules {
            landed = change()
            if let landed { view.setSelectedRange(landed) }
        }
        guard landed != nil else { return false }
        keepInPage()
        let kept = view.selectedRange()
        if kept.length == 0 { placeCaret(kept.location) } else {
            blockMode = isPicked
            view.setSelectedRange(kept)
        }
        view.keepBlocksOnUndo()
        return true
    }

    /// The same from the menu, which gives the keyboard back to the note.
    func fromMenu(_ change: () -> Void) {
        guard let view = textView else { return }
        view.window?.makeFirstResponder(view)
        change()
        view.hideGrip()
    }

    /// The blocks a key acts on: those picked, else the caret's.
    var blocksForKeys: [NSRange] {
        let picked = selectedBlocks()
        return picked.isEmpty ? blocks(at: textView?.selectedRange().location ?? 0) : picked
    }

    // MARK: Move

    /// Whether `blocks` have a place to go up or down.
    func canMove(_ blocks: [NSRange], up: Bool, in text: NSString) -> Bool {
        BlockMove.hasPlace(for: blocks, up: up, within: styler.zoom, in: text, fences: styler.fences) { styler.gripBlock(at: $0, in: text) }
    }

    /// `blocks` one place up or down; false when they stay.
    @discardableResult
    func move(_ blocks: [NSRange], up: Bool) -> Bool {
        guard let text = textView?.string as NSString?,
              let move = BlockMove(blocks, up: up, within: styler.zoom, in: text, fences: styler.fences, block: { styler.gripBlock(at: $0, in: text) }) else { return false }
        return carryOut(move)
    }

    @discardableResult
    func carryOut(_ move: BlockMove) -> Bool {
        guard let view = textView, editStaysInZoom(move.edit.range) else { return false }
        let selection = move.place(view.selectedRange())
        return changingBlocks { replace(move.edit.range, with: move.edit.replacement) ? selection : nil }
    }

    /// ⌥⇧↑↓: the picked blocks or the caret's go past the one above or below.
    /// In a table the caret's row does; the grip moves the table.
    func moveBlock(up: Bool) -> Bool {
        guard let view = textView else { return false }
        if !blockMode, let moved = moveTableRow(at: view.selectedRange().location, up: up) { return moved }
        guard move(blocksForKeys, up: up) else { return false }
        let selection = view.selectedRange()
        view.scrollRangeToVisible(up ? NSRange(location: selection.location, length: 0) : selection)
        return true
    }

    // MARK: Nest

    /// Whether `blocks` go a step in or out. One item alone nests only under one above it.
    func canNest(_ blocks: [NSRange], by step: Int, in text: NSString) -> Bool {
        if step > 0, blocks.count == 1, case let line = BlockModel.line(at: blocks[0].location, in: text), BlockOps.isItem(line, in: text) {
            return BlockModel.canIndent(line, in: text)
        }
        let zoomed = styler.zoomedItem(in: text)
        return BlockOps.canStep(blocks, by: step, in: text, fences: styler.fences) { zoomed?.lead(of: $0, in: text) ?? 0 }
    }

    /// `blocks` one step in or out, with what is under them.
    @discardableResult
    func nest(_ blocks: [NSRange], by step: Int) -> Bool {
        guard let view = textView else { return false }
        let text = view.string as NSString, zoomed = styler.zoomedItem(in: text)
        let unit = zoomed?.hang.hasSuffix("\t") == true ? "\t" : BlockModel.indentUnit(text)
        // A step starts after what an open page hides, and never moves its title.
        let moving = BlockOps.steps(of: blocks, by: step, unit: unit, in: text, fences: styler.fences, shut: styler.shut(in: text)) { zoomed?.lead(of: $0, in: text) ?? 0 }
        let moves = moving.edits.filter { edit in zoomed.map { !NSLocationInRange(edit.range.location, $0.root) } ?? true }
        // Picked blocks keep picked all that came out with them: a step in puts everything back.
        var selection = view.selectedRange()
        if blockMode { selection.length = max(NSMaxRange(selection), moving.end) - selection.location }
        return write(moves, around: moving.blocks.map(\.location), after: .shifted, keeping: selection)
    }

    // MARK: Duplicate

    /// A copy of `blocks` right under them, a title's section with it. With
    /// `follows` the copy is what is picked or has the caret.
    func duplicate(_ blocks: [NSRange], follows: Bool) {
        guard let view = textView else { return }
        let text = view.string as NSString, carried = BlockMove.carried(blocks, in: text, fences: styler.fences)
        guard let first = carried.first else { return }
        let span = carried.reduce(first, NSUnionRange), copy = BlockOps.duplicate(span, in: text), selection = view.selectedRange()
        let written: BlockOps.Edit = (NSRange(location: copy.at, length: 0), copy.text)
        changingBlocks {
            guard replace(written.range, with: written.replacement) else { return nil }
            let now = view.string as NSString, start = copy.at + (copy.text as NSString).range(of: #"^\n*"#, options: .regularExpression).length
            let end = min(copy.at + (copy.text as NSString).length, now.length)
            // Its ids are gone from it, and only its first line may be picked.
            let isWhole = NSMaxRange(selection) >= NSMaxRange(span), at = start + max(0, selection.location - span.location)
            let length = selection.length == 0 ? 0 : isWhole ? end - at : NSMaxRange(now.lineRange(for: NSRange(location: at, length: 0))) - at
            let followed = NSRange(location: min(at, end), length: max(0, length))
            return recount(around: [start], after: .moved, keeping: follows ? followed : BlockOps.moved(selection, by: [written]))
        }
    }

    // MARK: Delete

    /// Takes `blocks` out, all or none, with no empty line left. A caret that
    /// was in them goes to what took their place.
    @discardableResult
    func delete(_ blocks: [NSRange]) -> Bool {
        guard let view = textView else { return false }
        let gone = PostBlock.removals(of: blocks, in: view.string as NSString), selection = view.selectedRange()
        guard let first = gone.first, gone.allSatisfy({ editStaysInZoom($0.range) }) else { return false }
        let isIn = gone.contains { selection.location <= NSMaxRange($0.range) && $0.range.location <= NSMaxRange(selection) }
        return changingBlocks {
            for edit in gone.reversed() { replace(edit.range, with: edit.replacement) }
            let now = view.string as NSString
            let place = first.replacement.isEmpty ? BlockGaps.caret(afterRemovalAt: first.range.location, in: now) : first.range.location
            let left = isIn ? NSRange(location: place, length: 0) : BlockOps.moved(selection, by: gone)
            return now.length == 0 ? left : recount(around: [min(place, now.length - 1)], after: .moved, keeping: left)
        }
    }

    // MARK: Written into the note

    /// Writes `edits`, in text order, as one, and counts the numbered lists of
    /// the blocks that start at `starts` again, after a `change` to them. False
    /// when nothing changes.
    @discardableResult
    func write(_ edits: [BlockOps.Edit], around starts: [Int], after change: BlockOps.ListChange, keeping selection: NSRange) -> Bool {
        guard let text = textView?.string as NSString?, let whole = BlockOps.merged(edits, in: text),
              whole.replacement != text.substring(with: whole.range) else { return false }
        let kept = selection.length == 0 ? NSRange(location: caret(selection.location, after: edits, in: text), length: 0) : BlockOps.moved(selection, by: edits)
        return changingBlocks {
            guard replace(whole.range, with: whole.replacement) else { return nil }
            return recount(around: BlockOps.moved(starts, by: edits), after: change, keeping: kept)
        }
    }

    /// Where a caret is once `edits` are in: in the words it was in, also when
    /// an edit wrote them again with a mark of another kind around them.
    private func caret(_ caret: Int, after edits: [BlockOps.Edit], in text: NSString) -> Int {
        guard let edit = edits.first(where: { $0.range.length > 0 && $0.range.location <= caret && caret <= NSMaxRange($0.range) }) else { return BlockOps.moved(caret, by: edits) }
        let line = NoteLine(at: caret, in: text), start = BlockOps.moved(edit.range.location, by: edits)
        let words = text.substring(with: NSRange(location: line.words, length: line.wordsEnd - line.words))
        let replacement = edit.replacement as NSString
        // The same words may be on lines above it too: it is after as many of them as it was.
        let above = words.isEmpty ? 0 : text.substring(with: NSRange(location: edit.range.location, length: max(0, line.words - edit.range.location))).components(separatedBy: words).count - 1
        var written = NSRange(location: NSNotFound, length: 0), from = 0
        for _ in 0...above {
            let next = replacement.range(of: words, range: NSRange(location: from, length: replacement.length - from))
            guard next.location != NSNotFound else { break }
            (written, from) = (next, NSMaxRange(next))
        }
        guard written.location != NSNotFound else { return start + replacement.length }
        return start + written.location + min(max(0, caret - line.words), written.length)
    }

    /// Counts the numbered lists at `places` (in text order) again, after a
    /// `change` to them, and returns where `selection` is then.
    func recount(around places: [Int], after change: BlockOps.ListChange, keeping selection: NSRange) -> NSRange {
        guard let view = textView else { return selection }
        let numbers: [BlockOps.Edit] = BlockOps.renumbered(around: places, after: change, in: view.string as NSString).map { ($0.range, $0.number) }
        if let counted = BlockOps.merged(numbers, in: view.string as NSString) { replace(counted.range, with: counted.replacement) }
        return BlockOps.moved(selection, by: numbers)
    }
}
