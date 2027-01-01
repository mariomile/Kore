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
        if line.location == noteTitle(in: text)?.location { return nil }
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
            frame = NSRect(x: frame.minX, y: frame.minY + origin.y, width: frame.width, height: cells.firstLineHeight ?? cells.height)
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
        // AppKit takes a point in the room above the first line for the text's end.
        let index = characterIndexForInsertion(at: NSPoint(x: column + 1, y: max(point.y, textContainerOrigin.y)))
        guard index != NSNotFound else { return nil }
        let text = storage.string as NSString
        var line = BlockModel.line(at: index, in: text)
        // Beside a page's card, the page's own line, never one it hides.
        if let page = styler?.pages.first(where: { NSLocationInRange(line.location, $0.card) }) { line = page.line }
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

// MARK: Blocks written, moved and dropped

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

    /// The caret at `location` once a block moved: a saved post stays selected.
    func rest(at location: Int) {
        guard let view = textView else { return }
        if let post = PostBlock.at(location, in: view.string as NSString) { view.setSelectedRange(post.range) } else { placeCaret(location) }
    }

    /// A grip drag reached `point` (nil: it ended): shows the landing line,
    /// and on release moves the block there, one undo step. The grip of one of
    /// several selected blocks carries them all, and they stay selected.
    func dragBlock(from line: NSRange, to point: NSPoint?, event: NSEvent) {
        guard let view = textView else { return }
        // The note changed under the blocks (a sync, an agent): they stay, whatever is there now.
        guard isAsLifted(view) else {
            view.showDrop(at: nil)
            if point == nil { endDrag(in: view) }
            return
        }
        let text = view.string as NSString
        let carried = { line.location < text.length ? self.blocks(at: line.location) : [] }
        guard let point else {
            let target = dropTarget, blocks = carried()
            endDrag(in: view)
            guard let target, let first = blocks.first, let last = blocks.last, let move = BlockOps.relocate(blocks, to: target, in: text, piece: BlockOps.reindented),
                  editStaysInZoom(move.edit.range) else { return }
            let isOne = blocks.count == 1, selection = view.selectedRange()
            onBlock(line) { _, _ in
                if isOne { rest(at: first.location) } else { view.setSelectedRange(selection) }
                _ = moving(move.edit.range, to: move.edit.replacement) {
                    MainActor.assumeIsolated { MacAppearance.knock(.alignment) }
                    // The list they left counts on too.
                    let left = target > first.location ? first.location : NSMaxRange(last) + BlockOps.gain(move.edit)
                    let places = (move.starts + [left]).filter { $0 < (view.string as NSString).length }.sorted()
                    let kept = recount(around: places, after: .moved, keeping: move.landed)
                    if isOne { rest(at: kept.location) } else { view.setSelectedRange(kept) }
                }
            }
            if !isOne { selectAsBlocks() }
            return
        }
        if !view.gripDragging {
            // Read once: many selected blocks take longer than a frame has.
            let blocks = carried()
            guard let first = blocks.first else { endDrag(in: view); return }
            dragged = blocks.reduce(first, NSUnionRange)
            liftedFrom = view.string
            view.gripDragging = true
            wakeDays()
        }
        view.autoscrollDrag(event)
        dropTarget = dropLocation(for: point, moving: dragged)
        view.showDrop(at: dropTarget)
    }

    /// A block is carried: the calendars on screen take it (MacDayDrop).
    func wakeDays() {
        MainActor.assumeIsolated { MacDayDrop.shared.begin(from: vault.naming.daily.date(of: path)) }
    }

    /// Whether the note is the one the grip lifted its blocks from.
    func isAsLifted(_ view: MacNoteTextView) -> Bool { liftedFrom.map { ($0 as NSString).isEqual(to: view.string) } ?? true }

    func endDrag(in view: MacNoteTextView) {
        liftedFrom = nil
        view.gripDragging = false
        view.showDrop(at: nil)
        dropTarget = nil
        MainActor.assumeIsolated { _ = MacDayDrop.shared.end() }
    }

    /// The line start a drop at `point` lands on: before the block level
    /// with it when above its middle, else after it. Nil inside `moving`, which
    /// blocks of another note have none of.
    func dropLocation(for point: NSPoint, moving: NSRange? = nil) -> Int? {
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
        if let moving, target >= moving.location, target <= NSMaxRange(moving) { return nil }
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
