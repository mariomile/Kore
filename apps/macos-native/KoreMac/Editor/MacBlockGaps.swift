import AppKit

/// The keys that would move the lines around the caret (BlockGaps, the rule
/// the iPhone shares): what each writes on the page.
extension MacNoteTextView {
    /// An arrow never stops on a line out of sight, which would open under it:
    /// a key has just carried the caret from `before`, and it goes on until it
    /// is off one. Up and down keep their `column`, which such a line, with no
    /// words, would lose, and so would a table's row: the room between its
    /// cells hangs on a hidden pipe, and AppKit steps over it to the next cell.
    func passUnseenLines(from before: NSRange, column: CGFloat?) {
        let back = selectedRange().location <= before.location
        var last = before
        while selectedRange() != last, let line = unseenLine(at: selectedRange()), !waysOut(of: line).isEmpty {
            last = selectedRange()
            let edge = back ? line.location - 1 : NSMaxRange(line)
            setSelectedRange(NSRange(location: column.map { place(at: $0, edge) } ?? edge, length: 0))
        }
        let text = string as NSString, caret = selectedRange(), line = text.lineRange(for: caret)
        guard let column, caret.length == 0, line != text.lineRange(for: before), styler?.marks == .hide,
              inFence?(caret.location) != true, EditorSyntax.table(text, line) != nil else { return }
        setSelectedRange(NSRange(location: place(at: column, back ? MacMarkdownStyler.trimmingNewline(line, text).upperBound : line.location), length: 0))
    }

    /// The column up and down keep from the caret at `caret`: its own, or the
    /// one they came with over a shorter line.
    func columnForArrows(from caret: Int) -> CGFloat? {
        if let known = arrowColumn, known.caret == caret { return known.x }
        return glyphRect(for: NSRange(location: caret, length: 0))?.minX
    }

    /// The place nearest to `column` on the last row of the line ending at
    /// `edge`, or on the first row of the one starting there.
    private func place(at column: CGFloat, _ edge: Int) -> Int {
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: edge) else { return edge }
        manager.ensureLayout(for: NSTextRange(location: start))
        let text = string as NSString, line = text.lineRange(for: NSRange(location: edge, length: 0))
        guard let fragment = manager.textLayoutFragment(for: start), let last = fragment.textLineFragments.last,
              let row = edge == line.location ? fragment.textLineFragments.first : last else { return edge }
        // The end of a row that wraps is the start of the next one.
        let end = row === last ? MacMarkdownStyler.trimmingNewline(line, text).length : row.characterRange.upperBound - 1
        let left = textContainerOrigin.x + fragment.layoutFragmentFrame.minX + row.typographicBounds.minX
        var nearest = (place: edge, distance: CGFloat.infinity)
        for offset in stride(from: row.characterRange.location, through: end, by: 1) {
            let place = line.location + offset
            guard place == text.length || text.rangeOfComposedCharacterSequence(at: place).location == place else { continue }
            let distance = abs(left + row.locationForCharacter(at: offset).x - column)
            if distance < nearest.distance { nearest = (place, distance) }
        }
        return nearest.place
    }

    /// Where a press puts the caret: never on a line out of sight, which would
    /// open under the pointer, but at the end of the block above it, or at the
    /// start of the one below when the first is a post. Between two posts it
    /// opens, the one way to write there.
    func outOfBreak(_ proposed: NSRange) -> NSRange {
        guard let line = unseenLine(at: proposed), (string as NSString).lineRange(for: selectedRange()) != line else { return proposed }
        return waysOut(of: line).first ?? proposed
    }

    /// Where an arrow or a press puts the caret: never in a folded section,
    /// which would open under it, but past it the way the arrow goes, or at
    /// the end of its title (a press, or a section that ends the note).
    func outOfFolds(_ proposed: NSRange) -> NSRange {
        guard proposed.length == 0, let styler else { return proposed }
        let text = string as NSString, back = isPressing || proposed.location < selectedRange().location
        var caret = proposed.location
        while let fold = styler.fold(hiding: caret, in: text) {
            let edge = back || fold.holds(caret: NSMaxRange(fold), in: text) ? fold.location - 1 : NSMaxRange(fold)
            caret = arrow?.column.map { place(at: $0, edge) } ?? edge
        }
        return NSRange(location: caret, length: 0)
    }

    /// The end of the line above the unseen `line` and the start of the one
    /// below, but a post, which takes no caret.
    private func waysOut(of line: NSRange) -> [NSRange] {
        let text = string as NSString
        return [line.location - 1, NSMaxRange(line)].map { NSRange(location: $0, length: 0) }
            .filter { !closesPosts || PostBlock.snap($0, previous: $0, in: text, zoom: styler?.zoom) == $0 }
    }

    /// The line drawn with no height until the caret is on it, where a caret at
    /// `caret` stands: a block break or a table's `|---|` row, out of a folded section.
    private func unseenLine(at caret: NSRange) -> NSRange? {
        let text = string as NSString
        guard caret.length == 0, caret.location <= text.length, inFence?(caret.location) != true,
              styler?.fold(hiding: caret.location, in: text) == nil else { return nil }
        let line = text.lineRange(for: caret)
        if BlockGaps.isBlank(text, line) { return BlockGaps.isBreak(line, in: text) ? line : nil }
        return styler?.marks == .hide && EditorSyntax.table(text, line)?.row == 1 ? line : nil
    }

    /// The first letter of an empty line, or a deletion that empties one or
    /// goes over a block break; true when it is done here.
    func changeKeepingLines(_ range: NSRange, _ typed: String) -> Bool {
        // The styler knows code the rule doesn't (`~~~`).
        guard isEditable, !hasMarkedText(), selectedRange().length == 0 || typed.isEmpty,
              ![range.location, NSMaxRange(range)].contains(where: { inFence?($0) == true }),
              let rule = BlockGaps.change(range, typing: typed, selection: selectedRange(), in: string as NSString),
              let edit = onPage(rule) else { return false }
        write(edit)
        return true
    }

    /// Backspace at the start of an open page's `line`, whose first `lead`
    /// characters are hidden, next to a block break; true when it is done here.
    func deleteBreak(above line: NSRange, lead: Int) -> Bool {
        guard lead > 0, line.location > 0,
              let rule = BlockGaps.change(NSRange(location: line.location - 1, length: 1), typing: "",
                                          selection: NSRange(location: line.location, length: 0), in: string as NSString) else { return false }
        // Joined to the block above, the line leaves its hidden whitespace.
        let joins = rule.range.length > 0 && rule.range.location == rule.caret
        let range = NSRange(location: rule.range.location, length: rule.range.length + (joins ? lead : 0))
        guard let edit = onPage(BlockGaps.Edit(range: range, text: rule.text, caret: rule.caret)) else { return false }
        write(edit)
        return true
    }

    /// Takes a block's marker off its line; a line left empty stays one.
    func removeMarker(_ marker: NSRange) {
        let rule = BlockGaps.emptying(marker, marker: true, in: string as NSString)
        write(onPage(rule) ?? BlockGaps.Edit(range: marker, text: "", caret: marker.location))
    }

    /// A plain Return at the caret.
    func returnKeepingLines() {
        let text = string as NSString, caret = selectedRange().location
        let (line, content, _, _) = shownLine(at: caret)
        // Before a page line's first word the hidden whitespace is no word.
        let hidden = caret == content.location ? caret - line.location : 0
        let rule = BlockGaps.returning(at: caret - hidden, in: text)
        let here = NSRange(location: caret, length: 0)
        let edit = onPage(BlockGaps.Edit(range: here, text: rule.text, caret: rule.caret + hidden))
            ?? nested(BlockGaps.Edit(range: here, text: "\n", caret: caret + 1))
        // AppKit's own typing, so the word before is still corrected: the caret
        // is counted from the note's end, which a longer word leaves alone.
        let after = text.length - edit.range.length + (edit.text as NSString).length - edit.caret
        insertText(edit.text, replacementRange: edit.range)
        setSelectedRange(NSRange(location: max(0, (string as NSString).length - after), length: 0))
    }

    private func write(_ edit: BlockGaps.Edit) {
        asOwnEdit { apply(edit) }
        scrollRangeToVisible(selectedRange())
    }

    /// `edit` as an open page takes it; nil when it would change what the
    /// page keeps out of sight.
    private func onPage(_ edit: BlockGaps.Edit) -> BlockGaps.Edit? {
        let edit = nested(edit)
        return session?.editStaysInZoom(edit.range) == false ? nil : edit
    }

    /// `edit` on an open page: the line the caret goes down to starts with
    /// the whitespace the page hides.
    private func nested(_ edit: BlockGaps.Edit) -> BlockGaps.Edit {
        let nest = shownLine(at: edit.range.location).nest
        let passed = NSRange(location: NSMaxRange(edit.range), length: edit.caret - edit.range.location - (edit.text as NSString).length)
        guard !nest.isEmpty, passed.length >= 0 else { return edit }
        let text = string as NSString
        let written = edit.text + text.substring(with: passed), caret = edit.caret + (nest as NSString).length
        guard written.hasSuffix("\n") else { return edit }
        let under = NSRange(location: NSMaxRange(passed), length: text.length - NSMaxRange(passed))
        if passed.length > 0, text.range(of: nest, options: .anchored, range: under).location != NSNotFound {
            return BlockGaps.Edit(range: edit.range, text: edit.text, caret: caret)
        }
        return BlockGaps.Edit(range: NSUnionRange(edit.range, passed), text: written + nest, caret: caret)
    }
}
