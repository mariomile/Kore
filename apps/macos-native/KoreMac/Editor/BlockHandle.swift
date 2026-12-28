import AppKit

// The block grip (Tauri's block handle and block-action-toolbar.tsx): a
// pointer resting on a block shows a grip left of it; a click opens the
// block menu, a drag carries the block (with what is nested under it) to
// another line. The edits come from the shared `BlockModel` and `BlockOps`.

/// The six-dot grip left of the hovered block.
final class BlockGrip: NSView {
    static let size = NSSize(width: 18, height: 24)
    /// block-action-toolbar's HANDLE_CLICK_PX: a press that moved more is a drag.
    static let clickRoom: CGFloat = 5
    /// The hovered block's first line.
    var line = NSRange(location: 0, length: 0)
    /// That line's text, for VoiceOver and the UI flows.
    var lineText = ""
    var onClick: ((BlockGrip) -> Void)?
    /// A drag moved to a point, in the text view; nil: it ended there.
    var onDrag: ((NSPoint?, NSEvent) -> Void)?
    /// The drag left the note: it goes on as a system drag (BlockDragOut),
    /// to another note or split; `onDragOutEnded` hears how it landed.
    var onDragOut: ((NSEvent) -> Void)?
    var onDragOutEnded: ((NSDragOperation) -> Void)?
    /// The note the dragged-out block left, and the note whose editor took
    /// it (set by that editor at the drop), so links to it can follow.
    var dragSource: String?
    var landedIn: String?
    private var handedOff = false

    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    private var pressed: NSPoint?
    private(set) var dragging = false
    private var area: NSTrackingArea?

    override var isFlipped: Bool { true }
    // VoiceOver and the UI flows find it as the block's handle.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityIdentifier() -> String { "block.grip" }
    override func accessibilityLabel() -> String? { "Block handle" }
    override func accessibilityValue() -> Any? { lineText }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self)
        addTrackingArea(next)
        area = next
    }

    override func mouseEntered(with event: NSEvent) { hovering = pointerLandsHere(event) }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func cursorUpdate(with event: NSEvent) {
        guard dragging || pointerLandsHere(event) else { return }
        (dragging ? NSCursor.closedHand : NSCursor.openHand).set()
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovering || dragging {
            MacTokens.ns(.surfaceHover).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: MacTokens.radiusMd, yRadius: MacTokens.radiusMd).fill()
        }
        MacTokens.ns(hovering || dragging ? .textSecondary : .textMuted).setFill()
        let dot: CGFloat = 2.5, gap: CGFloat = 5
        for column in 0..<2 {
            for row in 0..<3 {
                let x = bounds.midX + (CGFloat(column) - 0.5) * gap - dot / 2
                let y = bounds.midY + CGFloat(row - 1) * gap - dot / 2
                NSBezierPath(ovalIn: NSRect(x: x, y: y, width: dot, height: dot)).fill()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        pressed = event.locationInWindow
        dragging = false
        handedOff = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed else { return }
        if !dragging, hypot(event.locationInWindow.x - pressed.x, event.locationInWindow.y - pressed.y) > Self.clickRoom {
            dragging = true
            NSCursor.closedHand.set()
            needsDisplay = true
        }
        guard dragging, !handedOff, let host = superview else { return }
        let point = host.convert(event.locationInWindow, from: nil)
        if let out = onDragOut, !host.visibleRect.insetBy(dx: -MacTokens.space6, dy: -MacTokens.space6).contains(point) {
            handedOff = true
            out(event)
            return
        }
        onDrag?(point, event)
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil; dragging = false; needsDisplay = true }
        if dragging { onDrag?(nil, event); NSCursor.openHand.set(); return }
        onClick?(self)
    }
}

/// Where a dragged block lands: an accent line across the column.
final class BlockDropLine: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 1
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() { layer?.backgroundColor = MacTokens.ns(.accent).cgColor }
    override var wantsUpdateLayer: Bool { true }
}

extension MacMarkdownStyler {
    /// The block the grip on `line` carries: a whole code fence, table or X
    /// card (BlockModel.atom), a whole quote or callout, else the line and
    /// the deeper lines under it (BlockModel.block). Nil
    /// for the frontmatter, the title heading and blank lines.
    func gripBlock(at line: NSRange, in text: NSString) -> NSRange? {
        guard line.length > 0, !text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if let frontmatter, NSLocationInRange(line.location, frontmatter) { return nil }
        if titleFromFirstHeading, line.location == Self.titleLine(text, after: frontmatter)?.location { return nil }
        if let atom = BlockModel.atom(at: line, in: text, fences: fences) { return atom }
        return EditorSyntax.quote(text, line) ?? BlockModel.block(at: line, in: text, fences: fences)
    }
}

// MARK: The grip in the text view

extension MacNoteTextView {
    /// Puts the grip by the block under `point`, or hides it.
    func placeGrip(at point: NSPoint) {
        guard !gripDragging else { return }
        // A post's words are open: no block moves under them.
        guard postWords == nil else { return hideGrip() }
        guard let line = onGripLine?(point), let frame = firstLineFrame(line) else { hideGrip(); return }
        // The block's left edge: its card's, a list item's marker column, else where its text starts.
        let card = textStorage?.attribute(.macBlock, at: line.location, effectiveRange: nil) as? MacBlock
        var indent = card?.inset ?? (textStorage?.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle)?.firstLineHeadIndent ?? 0
        textStorage?.enumerateAttribute(.macMarker, in: line) { value, _, stop in
            guard let marker = value as? MacListMarker else { return }
            indent = marker.start
            stop.pointee = true
        }
        let left = textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 0) + indent
        let size = BlockGrip.size
        let origin = NSPoint(x: left - size.width - MacTokens.space1, y: (frame.midY - size.height / 2).rounded())
        grip.line = line
        grip.lineText = (string as NSString).substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
        if grip.superview == nil { addSubview(grip) }
        if grip.frame.origin != origin {
            grip.frame = NSRect(origin: origin, size: size)
        }
        if grip.isHidden {
            grip.isHidden = false
            grip.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                grip.animator().alphaValue = 1
            }
        }
    }

    /// A selected block's card around `block`, as the iPhone's: one inset
    /// off the text column on each side, one small step above and below.
    func blockWashFrame(_ block: NSRange) -> NSRect? {
        guard var frame = blockFrame(block) else { return nil }
        let text = string as NSString
        let top = letters(ofLine: text.lineRange(for: NSRange(location: block.location, length: 0)), last: false)?.minY ?? frame.minY
        let bottom = letters(ofLine: text.lineRange(for: NSRange(location: NSMaxRange(block) - 1, length: 0)), last: true)?.maxY ?? frame.maxY
        if bottom > top { frame = NSRect(x: frame.minX, y: top, width: frame.width, height: bottom - top) }
        return frame.insetBy(dx: -MacTokens.space2, dy: -MacTokens.space1)
    }

    /// The box of a text line's first or last row, moved so its letters sit
    /// in its middle (the iPhone's `BlockSelection.rect(of:)`): TextKit puts
    /// the room between lines on one side of them. Nil for a line that draws
    /// more than its letters (a callout, a table, a picture): its card keeps
    /// the whole paragraph.
    private func letters(ofLine range: NSRange, last: Bool) -> NSRect? {
        guard let storage = textStorage, range.location < storage.length,
              let layout = textLayoutManager, let content = layout.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location) else { return nil }
        let drawn: [NSAttributedString.Key] = [.macBlock, .macTable, .macImage, .macEmbed, .macRule, .macPage]
        let attributes = storage.attributes(at: range.location, effectiveRange: nil)
        guard !drawn.contains(where: { attributes[$0] != nil }) else { return nil }
        layout.ensureLayout(for: NSTextRange(location: start))
        guard let fragment = layout.textLayoutFragment(for: start) else { return nil }
        // Never the empty line TextKit hangs on a note's last paragraph.
        let rows = fragment.textLineFragments.filter { $0.characterRange.length > 0 }
        guard let row = last ? rows.last : rows.first else { return nil }
        var font: NSFont?
        row.attributedString.enumerateAttribute(.font, in: row.characterRange) { value, _, _ in
            if let value = value as? NSFont, value.pointSize > font?.pointSize ?? 1 { font = value }
        }
        let bounds = row.typographicBounds
        guard let font, bounds.height > 1, bounds.height < 2 * (font.ascender - font.descender) else { return nil }
        let middle = bounds.minY + row.glyphOrigin.y - (font.ascender + font.descender) / 2
        return NSRect(x: 0, y: fragment.layoutFragmentFrame.minY + textContainerOrigin.y + middle - bounds.height / 2,
                      width: 0, height: bounds.height)
    }

    func hideGrip() {
        guard !gripDragging, !grip.isHidden else { return }
        grip.isHidden = true
    }

    /// The first laid-out line of the paragraph at `line`, in this view.
    func firstLineFrame(_ line: NSRange) -> NSRect? {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: line.location) else { return nil }
        layout.ensureLayout(for: NSTextRange(location: start))
        guard let fragment = layout.textLayoutFragment(for: start) else { return nil }
        var frame = fragment.layoutFragmentFrame
        if let row = (fragment as? MacPageFragment)?.titleRow {
            // A page's card: the row of its title.
            frame = NSRect(x: frame.minX, y: frame.minY + row.minY, width: frame.width, height: row.height)
        } else if let row = fragment as? MacMarkerFragment, let cells = row.cells, let origin = row.cellsOrigin {
            // A table's row in cells: their first line, not the folded one.
            let words = cells.cells.lazy.compactMap { cells.rects(of: $0.range).first }.first
            frame = NSRect(x: frame.minX, y: frame.minY + origin.y, width: frame.width, height: words?.height ?? cells.height)
        } else if let first = fragment.textLineFragments.first {
            let bounds = first.typographicBounds
            frame = NSRect(x: frame.minX, y: frame.minY + bounds.minY, width: frame.width, height: bounds.height)
        }
        return frame.height > 0 ? frame.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y) : nil
    }

    /// The line a point beside or on the text is level with.
    func lineLevel(with point: NSPoint) -> NSRange? {
        guard let storage = textStorage, storage.length > 0, point.y >= textTop else { return nil }
        let column = textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 0)
        let index = characterIndexForInsertion(at: NSPoint(x: column + 1, y: point.y))
        guard index != NSNotFound else { return nil }
        let text = storage.string as NSString
        var line = BlockModel.line(at: index, in: text)
        // Beside a page's card, the page's own line, never one it hides.
        if let page = styler?.pages.first(where: { NSLocationInRange(line.location, $0.block) }) { line = page.line }
        guard line.length > 0, let rect = firstRectForLine(line), point.y <= rect.maxY + MacTokens.space1 else { return nil }
        return line
    }

    /// Shows where a drop at `target` (a line start) lands; nil hides it.
    /// The trackpad knocks at each new place (Tauri's block-drag-haptics.tsx).
    func showDrop(at target: Int?) {
        if target != shownDrop {
            shownDrop = target
            if target != nil { MacAppearance.knock(.alignment) }
        }
        guard let target, let storage = textStorage else { dropLine.removeFromSuperview(); return }
        let text = storage.string as NSString
        let y: CGFloat
        if target < text.length, let rect = firstRectForLine(text.lineRange(for: NSRange(location: target, length: 0))) {
            y = rect.minY
        } else if text.length > 0, let rect = firstRectForLine(text.lineRange(for: NSRange(location: text.length - 1, length: 0))) {
            y = rect.maxY
        } else { dropLine.removeFromSuperview(); return }
        let left = textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 0)
        let width = (textContainer?.size.width ?? bounds.width) - 2 * (textContainer?.lineFragmentPadding ?? 0)
        if dropLine.superview == nil { addSubview(dropLine) }
        dropLine.frame = NSRect(x: left, y: (y - 1).rounded(), width: width, height: 2)
    }

    /// Scrolls whichever scroll view can while a drag nears an edge: this
    /// editor's own, or the page around an embedded one.
    func autoscrollDrag(_ event: NSEvent) {
        var view: NSView? = self
        while let current = view {
            if let clip = current as? NSClipView, clip.autoscroll(with: event) { return }
            view = current.superview
        }
    }
}

// MARK: The block menu and the drop

extension EditorSession {
    /// The line the grip should sit by for a pointer at `point`.
    func gripLine(at point: NSPoint) -> NSRange? {
        guard let view = textView, let line = view.lineLevel(with: point) else { return nil }
        let text = view.string as NSString
        // An open page is not a block of its own page: its title has no grip.
        guard !styler.isZoomedTitle(line, in: text),
              let block = styler.gripBlock(at: line, in: text), editStaysInZoom(block) else { return nil }
        // A fence or a quote has one grip, on its first line.
        return text.lineRange(for: NSRange(location: block.location, length: 0))
    }

    /// One undoable replacement; false when the view refused it.
    @discardableResult
    func replace(_ range: NSRange, with string: String) -> Bool {
        guard let view = textView, let storage = view.textStorage else { return false }
        var allowed = false
        withoutCaretRules { allowed = view.shouldChangeText(in: range, replacementString: string) }
        guard allowed else { return false }
        storage.replaceCharacters(in: range, with: string)
        view.didChangeText()
        return true
    }

    /// A move written as `replacement` over `range`, one undo step: `land` puts
    /// the caret where it goes, and Undo puts it back where it was.
    func moving(_ range: NSRange, to replacement: String, land: () -> Void) -> Bool {
        guard let view = textView else { return false }
        var isMoved = false
        view.breakUndoCoalescing()
        view.undoManager?.beginUndoGrouping()
        defer { view.undoManager?.endUndoGrouping() }
        view.keepingCaret {
            isMoved = replace(range, with: replacement)
            if isMoved { land() }
        }
        return isMoved
    }

    /// Numbered lists around `location` count on by position again.
    func renumber(around location: Int) {
        guard let storage = textView?.textStorage else { return }
        for edit in BlockOps.renumbered(around: location, in: storage.string as NSString).reversed() {
            replace(edit.range, with: edit.number)
        }
    }

    /// Takes `block` out of the note; the list it leaves counts on. Returns
    /// where the caret goes in its place.
    @discardableResult
    func takeOut(_ block: NSRange) -> Int {
        guard let storage = textView?.textStorage else { return block.location }
        let gone = BlockOps.removal(of: block, in: storage.string as NSString)
        guard replace(gone, with: "") else { return block.location }
        let caret = BlockGaps.caret(afterRemovalAt: gone.location, in: storage.string as NSString)
        if storage.length > 0 { renumber(around: min(caret, storage.length - 1)) }
        return caret
    }

    /// Runs `change` as one undo step with the caret on `line`, a card's
    /// too; the caret then stands where the page shows it.
    private func onBlock(_ line: NSRange, removes: Bool = false, _ change: (NSTextView, NSString) -> Void) {
        guard let view = textView else { return }
        view.window?.makeFirstResponder(view)
        view.undoManager?.beginUndoGrouping()
        withoutCaretRules {
            view.setSelectedRange(NSRange(location: line.location, length: 0))
            change(view, view.string as NSString)
        }
        keepInPage()
        // With its block gone the caret never selects the post that follows.
        let caret = view.selectedRange()
        if caret.length == 0 { if removes { placeCaret(caret.location) } else { rest(at: caret.location) } }
        view.undoManager?.endUndoGrouping()
        view.hideGrip()
    }

    /// The caret at `location` once a block moved: a saved post stays selected.
    func rest(at location: Int) {
        guard let view = textView else { return }
        if let post = PostBlock.at(location, in: view.string as NSString) { view.setSelectedRange(post.range) } else { placeCaret(location) }
    }

    /// The grip's menu, under it: the same verbs in the same order as the
    /// iPhone's block bar and its More sheet (Mario 2026-12-19): Turn into,
    /// Move to note, Date, Ask AI, Zoom; position; Duplicate, Copy, Copy
    /// link; Delete.
    func showBlockMenu(from grip: BlockGrip) {
        guard let view = textView, let (menu, block) = blockMenu(at: grip.line.location) else { return }
        // The block reads as selected while its menu is open; the caret stays
        // where it was. A post wears its own ring instead of a card.
        if !view.selectPost(at: block.location) { view.blockWashes = view.blockWashFrame(block).map { [$0] } ?? [] }
        view.displayIfNeeded()
        menu.popUp(positioning: nil, at: NSPoint(x: grip.frame.minX, y: grip.frame.maxY + MacTokens.space1), in: view)
        view.placeBlockCards()
    }

    /// The verbs for the block at `location`, and the block; nil on none.
    func blockMenu(at location: Int) -> (menu: NSMenu, block: NSRange)? {
        guard let view = textView else { return nil }
        let text = view.string as NSString
        let line = text.lineRange(for: NSRange(location: min(location, text.length), length: 0))
        guard let block = styler.gripBlock(at: line, in: text) else { return nil }
        let isPage = styler.pages.contains { $0.line == line }
        // Under an open page the depth counts from the page.
        let lead = styler.zoomedItem(in: text)?.lead(of: line, in: text) ?? 0
        let item = ListItem.parse(text.substring(with: NSRange(location: line.location + lead, length: line.length - lead)))
        // A code block, table or X card is one block: no Turn into, no Date, no link.
        // A callout has no line of its own for a Date.
        let atom = BlockModel.atom(at: line, in: text, fences: styler.fences) != nil
        let menu = NSMenu()

        if !atom {
            let turn = NSMenuItem(title: "Turn into", action: nil, keyEquivalent: "")
            turn.showIcon(NSImage.kore("Replace", size: 16, color: MacTokens.ns(.textSecondary)))
            let kinds = NSMenu()
            let choices: [(String, String, Bool)] = [
                ("Text", "", false), ("Heading 1", "# ", false), ("Heading 2", "## ", false), ("Heading 3", "### ", false),
                ("Bullet list", "- ", true), ("Ordered list", "1. ", true), ("To-do", "- [ ] ", true), ("Quote", "> ", false),
            ]
            for (title, prefix, keep) in choices {
                kinds.addItem(BlockMenuItem(title) { [weak self] in
                    self?.onBlock(line) { view, _ in
                        // Any other kind takes a page back to an ordinary block.
                        guard let line = self?.unmarkPage(line) else { return }
                        let text = view.string as NSString
                        let edits = prefix == "1. " ? BlockOps.numbered([BlockModel.block(at: line, in: text)], in: text)
                            : [BlockOps.turned(line, into: prefix, keepIndent: keep, in: text)]
                        guard let edit = BlockOps.merged(edits, in: text), edit.replacement != text.substring(with: edit.range) else { return }
                        self?.replace(edit.range, with: edit.replacement)
                        self?.renumber(around: line.location)
                    }
                })
            }
            // Not for a callout, nor for a page: its lines are the page.
            if !BlockOps.callouts(from: [block], in: text, fences: styler.fences).isEmpty {
                kinds.addItem(BlockMenuItem("Callout") { [weak self] in
                    self?.onBlock(line) { view, text in
                        // Read again: a sync may have changed the note under the open menu.
                        guard let self, let block = self.styler.gripBlock(at: line, in: text),
                              let edit = BlockOps.callouts(from: [block], in: text).first,
                              self.replace(edit.range, with: edit.replacement) else { return }
                        // After its words: on its head the caret would show `[!NOTE]`.
                        let words = edit.replacement.replacingOccurrences(of: #"\n+$"#, with: "", options: .regularExpression)
                        view.setSelectedRange(NSRange(location: edit.range.location + (words as NSString).length, length: 0))
                    }
                })
            }
            kinds.addItem(BlockMenuItem("Code") { [weak self] in
                self?.onBlock(line) { view, _ in
                    guard let self else { return }
                    let line = self.unmarkPage(line), text = view.string as NSString
                    guard let block = self.styler.gripBlock(at: line, in: text) else { return }
                    let edit = BlockOps.fenced(block, in: text)
                    self.replace(edit.range, with: edit.replacement)
                }
            })
            if !isPage {
                kinds.addItem(BlockMenuItem("Page") { [weak self] in
                    guard let self, let view = self.textView else { return }
                    view.window?.makeFirstResponder(view)
                    self.togglePage(at: line.location)
                    view.hideGrip()
                })
            }
            turn.submenu = kinds
            menu.addItem(turn)
        }
        menu.addItem(BlockMenuItem("Move to note…", icon: "FolderMove") { [weak self] in
            guard let self, let grip = self.textView?.grip else { return }
            self.pickNoteToMove(line, at: grip.frame)
        })
        if !atom, EditorSyntax.callout(text, line) == nil {
            let date = NSMenuItem(title: "Date", action: nil, keyEquivalent: "")
            date.showIcon(NSImage.kore("CalendarClock", size: 16, color: MacTokens.ns(.textSecondary)))
            let days = NSMenu()
            for (title, offset) in [("Today", 0), ("Tomorrow", 1), ("In a week", 7)] {
                days.addItem(BlockMenuItem(title) { [weak self] in
                    let day = Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now
                    self?.onBlock(line) { _, text in
                        let edit = BlockOps.dated(line, day: CivilDay(day).stored, in: text)
                        self?.replace(edit.range, with: edit.replacement)
                    }
                })
            }
            date.submenu = days
            menu.addItem(date)
        }
        if !NoteText.isPrivate(view.string), !text.substring(with: block).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            menu.addItem(BlockMenuItem("Ask AI", icon: "Sparkles") { [weak self] in
                guard let self, let view = self.textView else { return }
                view.window?.makeFirstResponder(view)
                view.setSelectedRange(block)
                view.onAIMenu?()
            })
        }
        if BlockZoomPath.zoomRange(in: text, at: line.location).map({ $0 != styler.zoom }) == true {
            menu.addItem(BlockMenuItem(isPage ? "Open page" : "Zoom in", icon: "Locate") { [weak self] in
                guard let self, let range = BlockZoomPath.zoomRange(in: (self.textView?.string ?? "") as NSString, at: line.location) else { return }
                isPage ? self.openPage(at: line.location) : self.zoom(into: range)
            })
        }

        menu.addItem(.separator())
        for up in [true, false] where BlockOps.canMove(at: line.location, up: up, in: text, fences: styler.fences) {
            menu.addItem(BlockMenuItem(up ? "Move up" : "Move down", icon: up ? "ArrowUp" : "ArrowDown") { [weak self] in
                self?.onBlock(line) { _, _ in _ = self?.moveBlock(up: up) }
            })
        }
        for (name, icon, step) in [("Outdent", "IndentDecrease", -1), ("Indent", "IndentIncrease", 1)] {
            if step < 0 ? item.map({ $0.depth > 0 }) == true : BlockModel.canIndent(line, in: text) {
                menu.addItem(BlockMenuItem(name, icon: icon) { [weak self] in self?.indent(block, by: step) })
            } else if ItemText.canStep(line, back: step < 0, in: text, fences: styler.fences) {
                menu.addItem(BlockMenuItem(name, icon: icon) { [weak self] in
                    self?.onBlock(line) { _, _ in _ = self?.textView?.press(step < 0 ? .backtab : .tab) }
                })
            }
        }

        menu.addItem(.separator())
        menu.addItem(BlockMenuItem("Duplicate", icon: "Layers") { [weak self] in self?.duplicateBlock(at: line) })
        menu.addItem(BlockMenuItem("Copy", icon: "Copy") { [weak self] in
            guard let view = self?.textView else { return }
            let text = view.string as NSString
            // Without its line ids, a page with one of its own.
            let markdown = PageBlocks.copied(BlockOps.markdown(of: [block], in: text), in: text)
            // Menu actions run on the main thread.
            MainActor.assumeIsolated { RichText.copy(markdown, to: view.clipboard) }
        })
        if let post = PostBlock.at(line.location, in: text), !PostBlock.words(of: post, in: text).isEmpty {
            menu.addItem(BlockMenuItem("Copy text", icon: "Sym-document-text") { [weak self] in
                MainActor.assumeIsolated { self?.textView?.copyWords(ofPostAt: line.location) }
            })
            if view.isEditable {
                menu.addItem(BlockMenuItem("Edit text", icon: "Pencil") { [weak self] in
                    MainActor.assumeIsolated { self?.textView?.editWords(ofPostAt: line.location) }
                })
            }
        }
        if !atom {
            menu.addItem(BlockMenuItem("Copy link", icon: "Link") { [weak self] in
                self?.textView?.hideGrip()
                self?.copyLinkToLine(line)
            })
        }
        menu.addItem(.separator())
        menu.addItem(BlockMenuItem("Delete", icon: "Trash", destructive: true) { [weak self] in
            self?.onBlock(line, removes: true) { view, text in
                self?.remove([block], in: text)
            }
        })
        return (menu, block)
    }

    /// Duplicate (⌘⇧D, the menu): the block at `line` again under itself,
    /// the caret on the copy.
    func duplicateBlock(at line: NSRange) {
        guard let view = textView else { return }
        let text = view.string as NSString
        guard let block = styler.gripBlock(at: line, in: text) else { return }
        onBlock(line) { view, text in
            let copy = BlockOps.duplicate(block, in: text)
            guard self.replace(NSRange(location: copy.at, length: 0), with: copy.text) else { return }
            let lead = copy.text.hasPrefix("\n") ? 1 : 0
            view.setSelectedRange(NSRange(location: copy.at + lead, length: 0))
            self.renumber(around: copy.at + lead)
        }
    }

    /// Nests every line of `block` one step deeper (1) or shallower (-1).
    func indent(_ block: NSRange, by step: Int) {
        let first = (textView?.string as NSString?)?.lineRange(for: NSRange(location: block.location, length: 0)) ?? block
        onBlock(first) { view, _ in
            if let kept = nest([block], by: step, keeping: view.selectedRange()) { view.setSelectedRange(kept) }
        }
    }

    /// One step deeper or shallower for `blocks` (`BlockOps.steps`), written as
    /// one edit, and their numbered lists counted again. Where `selection` is
    /// then; nil when nothing moved.
    func nest(_ blocks: [NSRange], by step: Int, keeping selection: NSRange) -> NSRange? {
        guard let view = textView else { return nil }
        let text = view.string as NSString
        let zoomed = styler.zoomedItem(in: text)
        let unit = zoomed?.hang.hasSuffix("\t") == true ? "\t" : BlockModel.indentUnit(text)
        // A step starts after what an open page hides, and never moves its title.
        let moving = BlockOps.steps(of: blocks, by: step, unit: unit, in: text, fences: styler.fences) { zoomed?.lead(of: $0, in: text) ?? 0 }
        let moves = moving.edits.filter { edit in zoomed.map { !NSLocationInRange(edit.range.location, $0.root) } ?? true }
        guard let whole = BlockOps.merged(moves, in: text), replace(whole.range, with: whole.replacement) else { return nil }
        let starts = BlockOps.moved(moving.blocks.map(\.location), by: moves)
        if step > 0 { for start in starts { openBullets(over: start) } }
        let numbers: [BlockOps.Edit] = BlockOps.renumbered(around: starts, after: .shifted, in: view.string as NSString).map { ($0.range, $0.number) }
        if let counted = BlockOps.merged(numbers, in: view.string as NSString) { replace(counted.range, with: counted.replacement) }
        let ends = [moves, numbers].reduce([selection.location, NSMaxRange(selection)]) { BlockOps.moved($0, by: $1) }
        return NSRange(location: ends[0], length: ends[1] - ends[0])
    }

    /// A grip drag reached `point` (nil: it ended): shows the landing line,
    /// and on release moves the block there, one undo step.
    func dragBlock(from line: NSRange, to point: NSPoint?, event: NSEvent) {
        guard let view = textView else { return }
        let text = view.string as NSString
        guard line.location < text.length, let block = styler.gripBlock(at: text.lineRange(for: NSRange(location: line.location, length: 0)), in: text) else {
            endDrag(in: view); return
        }
        guard let point else {
            let target = dropTarget
            endDrag(in: view)
            guard let target, let move = BlockOps.relocate([block], to: target, in: text), let landed = move.starts.first,
                  editStaysInZoom(move.edit.range) else { return }
            onBlock(line) { _, _ in
                rest(at: block.location)
                _ = moving(move.edit.range, to: move.edit.replacement) {
                    MainActor.assumeIsolated { MacAppearance.knock(.alignment) }
                    rest(at: landed)
                    renumber(around: landed)
                    // The list the block left counts on too.
                    let left = target > block.location ? block.location : NSMaxRange(block)
                    if left < (view.string as NSString).length { renumber(around: left) }
                }
            }
            return
        }
        if !view.gripDragging {
            view.gripDragging = true
            wakeDays()
        }
        view.autoscrollDrag(event)
        dropTarget = dropLocation(for: point, moving: block)
        view.showDrop(at: dropTarget)
    }

    /// A block is carried: the calendars on screen take it (MacDayDrop).
    func wakeDays() {
        MainActor.assumeIsolated { MacDayDrop.shared.begin(from: vault.naming.daily.date(of: path)) }
    }

    func endDrag(in view: MacNoteTextView) {
        view.gripDragging = false
        view.showDrop(at: nil)
        dropTarget = nil
        MainActor.assumeIsolated { _ = MacDayDrop.shared.end() }
    }

    /// The line start a drop at `point` lands on: before the block level
    /// with it when above its middle, else after it. Nil inside `moving`.
    private func dropLocation(for point: NSPoint, moving: NSRange) -> Int? {
        guard let view = textView else { return nil }
        let text = view.string as NSString
        guard let line = view.lineLevel(with: point) ?? lastLine(in: text, below: point, view: view) else { return nil }
        let title = styler.zoomedItem(in: text)?.root
        // Under the zoomed item's own line, never over it.
        let block = line == title ? line : styler.gripBlock(at: line, in: text) ?? BlockModel.block(at: line, in: text)
        let blockStart = text.lineRange(for: NSRange(location: block.location, length: 0))
        let rect = view.firstRectForLine(blockStart) ?? .zero
        let target = point.y < rect.midY ? block.location : NSMaxRange(block)
        if styler.gripBlock(at: blockStart, in: text) == nil, target == block.location { return nil }
        guard target < moving.location || target > NSMaxRange(moving) else { return nil }
        if let frontmatter = styler.frontmatter, target < NSMaxRange(frontmatter) { return nil }
        if let zoomed = styler.zoom, target < zoomed.location || target > NSMaxRange(zoomed) || target == title?.location { return nil }
        return target
    }

    /// Past the end of the text: its last line.
    private func lastLine(in text: NSString, below point: NSPoint, view: MacNoteTextView) -> NSRange? {
        guard text.length > 0 else { return nil }
        let last = text.lineRange(for: NSRange(location: text.length - 1, length: 0))
        guard let rect = view.firstRectForLine(last), point.y > rect.maxY else { return nil }
        return last
    }
}

/// A menu item that runs a closure, with a Kore icon.
final class BlockMenuItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, icon: String? = nil, destructive: Bool = false, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        let ink = destructive ? NSColor(MacTokens.destructive) : MacTokens.ns(.textSecondary)
        if let icon { showIcon(NSImage.kore(icon, size: 16, color: ink)) }
        if destructive {
            attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor(MacTokens.destructive), .font: NSFont.menuFont(ofSize: 0)])
        }
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { run() }
}
