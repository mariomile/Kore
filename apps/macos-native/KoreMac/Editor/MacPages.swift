import AppKit

/// Pages inside a note on the Mac (Tauri's page-block-plugin.ts and
/// page-block-commands.ts): ⌥⌘P or `/page` turns the caret's block into one,
/// a click on its card zooms into it, and what is written there stays under
/// it. The rules are the shared `PageBlocks` and `ZoomedItem`; `MacPageCard`
/// draws the card.
extension EditorSession {
    // MARK: Making and opening

    /// Makes one page of the selected blocks when there are several (and the
    /// one at `location`, when given, is among them). Else turns the block at
    /// `location` (the caret's) into a page, or a page back into the block it
    /// was. One undo step; says why when it can't.
    func togglePage(at location: Int? = nil) {
        guard let view = textView, let storage = view.textStorage, view.isEditable else { return }
        let text = storage.string as NSString
        if let edit = PageBlocks.gathered(blocksForPage(at: location), in: text) { return writePage(edit) }
        switch PageBlocks.toggled(at: location ?? view.selectedRange().location, in: text) {
        case .refused(let why):
            MainActor.assumeIsolated { MacSession.current?.notify(why, failed: true) }
        case .edit(let range, let replacement):
            writePage((range, replacement))
        }
    }

    /// The selected blocks, when a page of the block at `location` takes them all.
    func blocksForPage(at location: Int?) -> [NSRange] {
        let blocks = selectedBlocks()
        return location.map { at in blocks.contains { NSLocationInRange(at, $0) } } == false ? [] : blocks
    }

    private func writePage(_ edit: BlockOps.Edit) {
        guard let view = textView, let storage = view.textStorage else { return }
        view.undoManager?.beginUndoGrouping()
        defer { view.undoManager?.endUndoGrouping() }
        leavePage(changedBy: [edit])
        guard editStaysInZoom(edit.range) else { NSSound.beep(); return }
        blockMode = false
        guard replace(edit.range, with: edit.replacement) else { return }
        let caret = PageBlocks.caret(after: edit)
        renumber(around: caret)
        let line = BlockModel.line(at: caret, in: storage.string as NSString)
        if let card = styler.pages.first(where: { $0.line == line }), NSMaxRange(card.block) == storage.length, !storage.string.hasSuffix("\n") {
            // A page that ends the note leaves a line to go on writing on.
            replace(NSRange(location: storage.length, length: 0), with: "\n")
        }
        placeCaret(caret)
    }

    /// The open page is a page no more once `edits` are in: the note shows
    /// what holds it first.
    func leavePage(changedBy edits: [BlockOps.Edit]) {
        guard let view = textView, let zoom = styler.zoom, case let text = view.string as NSString,
              case let title = BlockModel.line(at: zoom.location, in: text), isOpenPageTitle(title, in: text),
              edits.contains(where: { $0.range.location < NSMaxRange(title) }) else { return }
        self.zoom(in: false)
    }

    /// Shows the closed page at `location` alone, its title ready to type at.
    func openPage(at location: Int) {
        guard let view = textView, let page = styler.pages.first(where: { NSLocationInRange(location, $0.block) }) else { return }
        zoom(into: page)
        let text = view.string as NSString
        guard let item = styler.zoomedItem(in: text) else { return }
        view.setSelectedRange(NSRange(location: NSMaxRange(item.title(in: text)), length: 0))
    }

    func zoom(into page: PageBlocks.Page, focus: Bool = true) {
        zoom(into: BlockZoomPath.zoomRange(in: (textView?.string ?? "") as NSString, at: page.line.location) ?? page.block, focus: focus)
    }

    /// Opens the closed page that hides the text at `location`, if one does.
    func openPage(hiding location: Int, focus: Bool = false) {
        let text = (textView?.string ?? "") as NSString
        guard let page = PageBlocks.hiding(location, pages: PageBlocks.all(in: text, skipping: (styler.frontmatter, styler.fences)), zoom: styler.zoom) else { return }
        zoom(into: page, focus: focus)
    }

    /// Whether `line` is the title of the page being read: it stays one.
    func isOpenPageTitle(_ line: NSRange, in text: NSString) -> Bool {
        styler.isZoomedTitle(line, in: text)
            && EmbedSyntax.pageId(text.substring(with: ImageAtoms.content(of: line, in: text))) != nil
    }

    // MARK: The caret

    /// What the editor shows of `text`: the zoom, else all after the frontmatter.
    private func shown(of text: NSString) -> NSRange {
        let start = styler.frontmatter.map(NSMaxRange) ?? 0
        return styler.zoom ?? NSRange(location: start, length: max(0, text.length - start))
    }

    /// The caret at `location`, or past the card that hides it.
    func placeCaret(_ location: Int) {
        guard let view = textView else { return }
        let text = view.string as NSString
        view.setSelectedRange(aroundPages(from: NSRange(), to: NSRange(location: min(location, text.length), length: 0)))
    }

    /// Where a selection moving from `old` to `new` ends up: a caret steps
    /// over a card and over the whitespace an open page hides, a selection
    /// takes every card it touches whole.
    func aroundPages(from old: NSRange, to new: NSRange) -> NSRange {
        guard !caretRulesOff, let view = textView, !styler.pages.isEmpty || styler.zoom != nil else { return new }
        let text = view.string as NSString
        guard new.length == 0 else {
            // In an open page's title a selection holds its words, never what makes it a page.
            if let item = styler.zoomedItem(in: text), new.location >= item.root.location, NSMaxRange(new) <= NSMaxRange(item.root) {
                let title = item.title(in: text), end = NSMaxRange(title)
                // A step right from the title's last letter goes on under it.
                if new.location == old.location, NSMaxRange(old) == end, NSMaxRange(new) == end + 1, NSMaxRange(item.root) < NSMaxRange(item.zoom) {
                    let next = BlockModel.line(at: NSMaxRange(item.root), in: text)
                    return NSRange(location: new.location, length: next.location + item.lead(of: next, in: text) - new.location)
                }
                let start = min(max(new.location, title.location), end)
                return NSRange(location: start, length: max(start, min(NSMaxRange(new), end)) - start)
            }
            return PageBlocks.widened(new, over: styler.pages)
        }
        var at = new.location
        let here = BlockModel.line(at: at, in: text)
        let words = here.location + styler.hiddenLead(of: here, in: text)
        // A step left from a line's first letter goes to the line above.
        if words > here.location, old.length == 0, old.location == words, at == words - 1 { at = here.location - 1 }
        at = PageBlocks.stepped(at, from: old.location, over: styler.pages, within: shown(of: text), in: text)
        let line = BlockModel.line(at: at, in: text)
        let first = styler.zoomedItem(in: text).map { $0.root == line ? $0.title(in: text).location : line.location + $0.lead(of: line, in: text) }
        return NSRange(location: max(at, first ?? at), length: 0)
    }

    // MARK: Writing in an open page

    /// Typing or deleting over all of the zoomed item keeps the item, and a
    /// page a page (`ZoomedItem.replaced`). True when it made that edit instead.
    func keepsZoomedItem(_ range: NSRange, _ string: String?) -> Bool {
        guard !caretRulesOff, let string, let view = textView, !view.isRestoring,
              let edit = styler.zoomedItem(in: view.string as NSString)?.replaced(range, with: string, in: view.string as NSString) else { return false }
        blockMode = false
        if replace(edit.range, with: edit.replacement) { view.setSelectedRange(NSRange(location: edit.caret, length: 0)) }
        return true
    }

    /// Puts every line written at the margin of the zoomed item back under
    /// it (`ZoomedItem.strays`), as part of the edit that wrote it. Undo and
    /// redo restore the lines as they were, so they are left alone.
    func keepInPage() {
        guard mayStray, let view = textView, let storage = view.textStorage, !view.hasMarkedText() else { return }
        mayStray = false
        guard !view.isRestoring,
              let item = styler.zoomedItem(in: storage.string as NSString) else { return }
        let edits = item.strays(in: storage.string as NSString, fences: styler.fences)
        guard !edits.isEmpty else { return }
        let title = NSMaxRange(item.root)
        var start = view.selectedRange().location, end = NSMaxRange(view.selectedRange())
        for edit in edits.reversed() where replace(edit.range, with: edit.replacement) {
            // The caret stays before a space put back in the title, and after a line's new whitespace.
            let from = edit.range.location + (edit.range.location < title ? 1 : 0)
            let grown = { (at: Int) in (edit.replacement as NSString).length - min(edit.range.length, at - edit.range.location) }
            let caret = start == end
            if start >= from { start += grown(start) }
            if caret { end = start } else if end > from { end += grown(end) }
        }
        view.setSelectedRange(NSRange(location: start, length: end - start))
    }

    /// An edit may have left a line at the margin of the zoomed item: checked
    /// at the end of the key, command or menu that made it, else this turn.
    func checkForStrays() {
        guard styler.zoom != nil, !mayStray, textView?.isRestoring != true else { return }
        mayStray = true
        DispatchQueue.main.async { [weak self] in self?.keepInPage() }
    }
}

// MARK: The cards in the text view

extension MacNoteTextView {
    var styler: MacMarkdownStyler? { textStorage?.delegate as? MacMarkdownStyler }
    var session: EditorSession? { delegate as? EditorSession }

    /// The page card drawn under `point`.
    func pageCard(at point: NSPoint) -> MacPageFragment? {
        let local = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard styler?.pages.isEmpty == false, let fragment = textLayoutManager?.textLayoutFragment(for: local) as? MacPageFragment,
              let box = fragment.box?.offsetBy(dx: fragment.layoutFragmentFrame.minX, dy: fragment.layoutFragmentFrame.minY),
              box.contains(local) else { return nil }
        return fragment
    }

    /// Draws the card whose page starts at `start` again (its pressed tone).
    func redrawPage(at start: Int?) {
        guard let start, let storage = textStorage, start < storage.length,
              let rect = firstRectForLine((storage.string as NSString).lineRange(for: NSRange(location: start, length: 0))) else { return }
        setNeedsDisplay(NSRect(x: 0, y: rect.minY, width: bounds.width, height: rect.height))
    }

    /// Backspace after a card, or Delete before one, selects it; a second
    /// press deletes it like any selected block. True when it did.
    func selectPageBeside(forward: Bool) -> Bool {
        guard let session, let styler, selectedRange().length == 0,
              let page = PageBlocks.beside(selectedRange().location, forward: forward, among: styler.pages, in: string as NSString),
              session.editStaysInZoom(page.block) else { return false }
        setSelectedRange(page.block)
        return true
    }

    // By word or to the line's edge, a delete stops at what the page hides: a
    // card's lines, an open page's `^id`, the whitespace that nests a line.
    override func deleteWordBackward(_ sender: Any?) {
        if !deleteShown(forward: false, { moveWordBackwardAndModifySelection(sender) }) { super.deleteWordBackward(sender) }
    }

    override func deleteWordForward(_ sender: Any?) {
        if !deleteShown(forward: true, { moveWordForwardAndModifySelection(sender) }) { super.deleteWordForward(sender) }
    }

    /// At the start of a line, where the system's own may do nothing, it is a
    /// plain Backspace in every note.
    override func deleteToBeginningOfLine(_ sender: Any?) {
        let caret = selectedRange()
        if caret.length == 0, BlockModel.line(at: caret.location, in: string as NSString).location == caret.location { return deleteBackward(sender) }
        if !deleteShown(forward: false, { moveToBeginningOfLineAndModifySelection(sender) }) { super.deleteToBeginningOfLine(sender) }
    }

    override func deleteToEndOfParagraph(_ sender: Any?) {
        if !deleteShown(forward: true, { moveToEndOfParagraphAndModifySelection(sender) }) { super.deleteToEndOfParagraph(sender) }
    }

    override func deleteToEndOfLine(_ sender: Any?) {
        if !deleteShown(forward: true, { moveToEndOfLineAndModifySelection(sender) }) { super.deleteToEndOfLine(sender) }
    }

    /// Deletes what `select` takes from the caret within its own line's
    /// words; with none of them on that side, it is a plain Backspace or
    /// Delete, which know how lines, cards and pages join. False in a note
    /// that hides nothing, where the system's own delete is right.
    private func deleteShown(forward: Bool, _ select: () -> Void) -> Bool {
        if selectedPost != nil {
            deleteBackward(nil)
            return true
        }
        guard let styler, !styler.pages.isEmpty || styler.zoom != nil || isBesidePost, selectedRange().length == 0 else { return false }
        let caret = selectedRange(), text = string as NSString
        let line = BlockModel.line(at: caret.location, in: text)
        var words = ImageAtoms.content(of: line, in: text)
        if let item = styler.zoomedItem(in: text) {
            let start = item.root == line ? item.title(in: text).location : line.location + item.lead(of: line, in: text)
            words = NSRange(location: start, length: max(0, NSMaxRange(words) - start))
        }
        if let id = styler.hiddenIdTail(at: caret.location, in: text) { words.length = max(0, id.location - words.location) }
        // A selection that reaches another block takes both whole, so only the
        // caret's side of the line counts; there a hidden marker is no word.
        let start = forward || isFirstWord(caret.location) ? caret.location : 0
        let side = NSRange(location: start, length: (forward ? text.length : caret.location) - start)
        select()
        let gone = NSIntersectionRange(NSIntersectionRange(selectedRange(), words), side)
        setSelectedRange(caret)
        if gone.length > 0 { type("", in: gone, caret: gone.location) } else if forward { deleteForward(nil) } else { deleteBackward(nil) }
        return true
    }

    /// Return on a selected card opens it, as on a selected picture.
    func openSelectedPage() -> Bool {
        guard let page = styler?.pages.first(where: { $0.block == selectedRange() }) else { return false }
        session?.openPage(at: page.line.location)
        return true
    }

    /// Each page card on screen, a link named by its title and valued by what
    /// it says, for VoiceOver and UI tests: it is drawn, not text.
    func drawnPages() -> [NSAccessibilityElement] {
        guard let styler, !styler.pages.isEmpty, let manager = textLayoutManager, let window,
              let viewport = manager.textViewportLayoutController.viewportRange else { return [] }
        let text = string as NSString
        var found: [NSAccessibilityElement] = []
        manager.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            guard fragment.rangeInElement.location.compare(viewport.endLocation) == .orderedAscending else { return false }
            guard let drawn = fragment as? MacPageFragment, let card = drawn.card, let box = drawn.box, let start = drawn.lineStart,
                  let page = styler.pages.first(where: { $0.line.location == start }) else { return true }
            let origin = fragment.layoutFragmentFrame.origin
            let rect = box.offsetBy(dx: origin.x + self.textContainerOrigin.x, dy: origin.y + self.textContainerOrigin.y)
            let element = self.pageElements.next { MacPageElement() }
            element.open = { [weak self] in self?.session?.openPage(at: start) }
            element.setAccessibilityRole(.link)
            element.setAccessibilityLabel("Open " + card.title)
            element.setAccessibilityValue(PageBlocks.preview(of: page, in: text))
            element.setAccessibilityFrame(window.convertToScreen(self.convert(rect, to: nil)))
            element.setAccessibilityParent(self)
            element.setAccessibilityIdentifier("editor.page")
            found.append(element)
            return true
        }
        return found
    }

    /// Under a zoomed item with nothing in it: how to start (block-zoom's leaf hint).
    func placeLeafHint() {
        let text = string as NSString
        guard let item = styler?.zoomedItem(in: text), NSMaxRange(item.root) >= NSMaxRange(item.zoom),
              let rect = firstRectForLine(item.root) else {
            leafHint?.removeFromSuperview()
            return
        }
        let hint = leafHint ?? LeafHint(labelWithString: "Press Enter at the end of the line to add a sub-item")
        leafHint = hint
        hint.font = MacAppearance.noteFont(MacTokens.textXs)
        hint.textColor = MacTokens.ns(.textMuted)
        hint.sizeToFit()
        hint.setFrameOrigin(NSPoint(x: textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 0), y: (rect.maxY + MacTokens.space1).rounded()))
        if hint.superview == nil { addSubview(hint) }
    }
}

/// Muted words over the page that never take a click from it.
final class LeafHint: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A drawn page card for VoiceOver and UI tests: pressing it opens the page.
final class MacPageElement: NSAccessibilityElement {
    var open: (() -> Void)?
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityPerformPress() -> Bool {
        open?()
        return open != nil
    }
}
