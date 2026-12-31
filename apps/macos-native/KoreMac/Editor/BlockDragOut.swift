import AppKit

// A block dragged out of its note (Mario 2026-12-19: "Sposta; con ⌥
// copia"): past the note's edge the grip's drag becomes a system drag that
// another note's editor (a split, another tab's page) takes at a line
// start. It moves the block; with ⌥ held at the drop it copies it.

extension NSPasteboard.PasteboardType {
    /// A Kore block's Markdown, dragged by its grip.
    static let koreBlock = NSPasteboard.PasteboardType("app.kore.block")
}

extension BlockGrip: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.move, .copy] : .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragOutEnded?(operation)
    }
}

extension EditorSession {
    /// The grip's drag left the note: its block, or all the selected ones when
    /// it is one of them, go on as a system drag.
    func dragBlockOut(from grip: BlockGrip, event: NSEvent) {
        guard let view = textView else { return }
        let isAsLifted = isAsLifted(view)
        endDrag(in: view)
        guard isAsLifted else { return }
        let lifted = view.string
        let text = lifted as NSString
        let blocks = BlockMove.carried(blocks(at: min(grip.line.location, max(0, text.length - 1))), in: text, fences: styler.fences)
        guard let first = blocks.first else { return }
        let carried = blocks.reduce(first, NSUnionRange)
        // The days, or another note, take it from here.
        wakeDays()
        let markdown = text.substring(with: carried)
        let item = NSPasteboardItem()
        item.setString(markdown, forType: .koreBlock)
        item.setString(markdown, forType: .string)
        let dragged = NSDraggingItem(pasteboardWriter: item)
        // Many blocks can be taller than the window: their picture is what shows.
        let shown = view.blockFrame(carried)?.intersection(view.visibleRect) ?? .zero
        let frame = !shown.isEmpty ? shown : NSRect(origin: grip.frame.origin, size: NSSize(width: 240, height: 24))
        dragged.setDraggingFrame(frame, contents: view.picture(of: frame))
        grip.dragSource = path
        grip.landedIn = nil
        grip.onDragOutEnded = { [weak self, weak grip] operation in
            let day = MainActor.assumeIsolated { MacDayDrop.shared.end() }
            let copying = NSEvent.modifierFlags.contains(.option)
            guard let self, !operation.isEmpty, let view = self.textView else { return }
            // A sync or an agent may have written the note since: the block is wherever its lines are now.
            guard let block = TextChange(from: lifted, to: view.string).moved(carried) else {
                let landed = day == nil && !copying
                if day != nil || landed {
                    MainActor.assumeIsolated {
                        MacSession.current?.notify(landed ? "The block changed while moving, so it stays here too." : "The note changed while moving. Try again.", failed: true)
                    }
                }
                return
            }
            if let day { return self.drop(block, on: day, copying: copying) }
            // Moved: the block leaves this note, unless ⌥ asked for a copy.
            guard !copying else { return }
            view.undoManager?.beginUndoGrouping()
            defer { view.undoManager?.endUndoGrouping() }
            let place = self.takeOut(block)
            if blocks.count > 1 { self.placeCaret(place) }
            // Into another note: links to the block's ids follow it there.
            guard let target = grip?.landedIn, target != self.path else { return }
            let links = BlockMoveLinks.moved(Self.blockIds(in: markdown), from: self.path, to: target, in: self.tools, waiting: false)
            self.retargetOwnLinks(links)
            self.flush()
            self.follow(links)
        }
        view.beginDraggingSession(with: [dragged], event: event, source: grip)
    }
}

extension EditorSession {
    static func blockIds(in markdown: String) -> [String] {
        markdown.components(separatedBy: "\n").compactMap(BlockIds.id(of:))
    }

    /// A block dropped here from another note's grip, as it lands: tells the
    /// grip where it went, and on a move its same-note links are written as
    /// seen from here (BlockMoveLinks.landing); a copy keeps its ids where
    /// they were, so only links to lines that stayed name the source.
    func landBlock(_ piece: String, from sender: any NSDraggingInfo) -> String {
        guard let grip = sender.draggingSource as? BlockGrip, let source = grip.dragSource, source != path else { return piece }
        grip.landedIn = path
        let moving = !NSEvent.modifierFlags.contains(.option)
        return BlockMoveLinks.moved(moving ? Self.blockIds(in: piece) : [], from: source, to: path, in: tools, waiting: false).landing(piece)
    }
}

extension MacNoteTextView {
    /// What `frame` of the page shows, its wide tables as they are scrolled.
    func picture(of frame: NSRect) -> NSImage? {
        let drawn = { self.dataWithPDF(inside: frame) }
        return NSImage(data: wideTables?.stage.posing(for: drawn) ?? drawn())
    }

    /// The rectangle `block`'s lines cover, in this view.
    func blockFrame(_ block: NSRange) -> NSRect? {
        let text = string as NSString
        guard block.length > 0, NSMaxRange(block) <= text.length,
              let top = firstRectForLine(text.lineRange(for: NSRange(location: block.location, length: 0))),
              let bottom = firstRectForLine(text.lineRange(for: NSRange(location: NSMaxRange(block) - 1, length: 0))) else { return nil }
        let left = textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 0)
        let width = (textContainer?.size.width ?? bounds.width) - 2 * (textContainer?.lineFragmentPadding ?? 0)
        return NSRect(x: left, y: top.minY, width: width, height: bottom.maxY - top.minY)
    }

    /// A block dragged from another note: the line start it lands on, nil
    /// for none (its own note's drags stay the grip's).
    func blockDrop(for sender: any NSDraggingInfo) -> Int? {
        guard isEditable, sender.draggingPasteboard.availableType(from: [.koreBlock]) != nil,
              (sender.draggingSource as? BlockGrip) !== grip else { return nil }
        let text = string as NSString
        let point = convert(sender.draggingLocation, from: nil)
        guard text.length > 0 else { return 0 }
        let last = text.lineRange(for: NSRange(location: text.length - 1, length: 0))
        let line = lineLevel(with: point) ?? last
        // After a page's card is after the lines it hides; over an open page's title is under it.
        let after = styler?.pages.first { $0.line == line }.map { NSMaxRange($0.block) } ?? NSMaxRange(line)
        guard let rect = firstRectForLine(line), styler?.isZoomedTitle(line, in: text) != true else { return after }
        return point.y < rect.midY ? line.location : after
    }

    func blockDragOperation(_ sender: any NSDraggingInfo) -> NSDragOperation? {
        guard let target = blockDrop(for: sender) else { return nil }
        showDrop(at: target)
        return NSEvent.modifierFlags.contains(.option) ? .copy : .move
    }

    /// Puts a dropped block's Markdown at its line start, one undo step.
    func performBlockDrop(_ sender: any NSDraggingInfo) -> Bool? {
        guard let target = blockDrop(for: sender),
              let dragged = sender.draggingPasteboard.string(forType: .koreBlock) else { return nil }
        showDrop(at: nil)
        MacAppearance.knock(.alignment)
        var piece = onLandBlock?(dragged, sender) ?? dragged
        let text = string as NSString
        if !piece.hasSuffix("\n") { piece += "\n" }
        if target == text.length, text.length > 0, !text.hasSuffix("\n") { piece = "\n" + piece }
        let at = NSRange(location: target, length: 0)
        guard shouldChangeText(in: at, replacementString: piece) else { return false }
        textStorage?.replaceCharacters(in: at, with: piece)
        didChangeText()
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: target + (piece.hasPrefix("\n") ? 1 : 0), length: 0))
        return true
    }
}
