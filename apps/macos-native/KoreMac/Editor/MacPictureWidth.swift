import AppKit

// A picture resized by its edge: the selected picture shows a handle on its
// right side, the picture follows the pointer and rests at a third, half or all
// of the column, and the width goes into its embed on release (ImageWidthEdit).

/// The handle on the selected picture's right edge.
final class PictureHandle: NSView {
    /// Wider than what it draws, to be easy to catch.
    static let width: CGFloat = 16
    /// The pointer pulls the edge to this x, in the text view; nil: it let go.
    var onPull: ((CGFloat?) -> Void)?
    /// How far from the edge the press caught it.
    private var caught: CGFloat = 0
    private(set) var isPulled = false

    override var isFlipped: Bool { true }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .handle }
    override func accessibilityIdentifier() -> String { "picture.handle" }
    override func accessibilityLabel() -> String? { "Picture width" }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.resizeLeftRight.set() }

    /// An accent pill edged in the page's own tone, to read on any picture.
    override func draw(_ dirtyRect: NSRect) {
        let pill = NSRect(x: bounds.midX - 3, y: 2, width: 6, height: bounds.height - 4)
        MacTokens.ns(.surface).setFill()
        NSBezierPath(roundedRect: pill.insetBy(dx: -2, dy: -2), xRadius: 5, yRadius: 5).fill()
        MacTokens.ns(.accent).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 3, yRadius: 3).fill()
    }

    override func mouseDown(with event: NSEvent) {
        guard let superview else { return }
        caught = superview.convert(event.locationInWindow, from: nil).x - frame.midX
        isPulled = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isPulled, let superview else { return }
        NSCursor.resizeLeftRight.set()
        onPull?(superview.convert(event.locationInWindow, from: nil).x - caught)
    }

    override func mouseUp(with event: NSEvent) {
        guard isPulled else { return }
        isPulled = false
        onPull?(nil)
    }
}

extension MacNoteTextView {
    /// A picture on its own line as it draws now.
    private struct Drawn {
        let picture: MacImageEmbed.Picture
        /// In this view.
        let box: NSRect
        /// The room its line gives it.
        let column: CGFloat
        let natural: CGSize

        var widest: CGFloat { MacImages.fitted(natural, width: column, column: column).width }
        /// The width it takes when its embed asks for none.
        var own: CGFloat { MacImages.fitted(natural, width: nil, column: column).width }
    }

    private func drawnPicture(_ range: NSRange) -> Drawn? {
        guard let styler, let manager = textLayoutManager, let content = manager.textContentManager,
              let at = content.location(content.documentRange.location, offsetBy: range.location) else { return nil }
        manager.ensureLayout(for: NSTextRange(location: at))
        guard let line = manager.textLayoutFragment(for: at) as? MacImageFragment, let embed = line.embed, embed.stacked, let start = line.paragraphStart,
              let index = embed.pictures.firstIndex(where: { start + $0.offset == range.location }),
              let natural = MacImages.shared.size(embed.pictures[index].url) else { return nil }
        let origin = line.layoutFragmentFrame.origin
        return Drawn(picture: embed.pictures[index],
                     box: line.boxes[index].offsetBy(dx: origin.x + textContainerOrigin.x, dy: origin.y + textContainerOrigin.y),
                     column: max(1, styler.columnWidth - embed.indent), natural: natural)
    }

    /// Shows the handle on the selected picture while the pointer is over it.
    func placePictureHandle() {
        guard pictureHandle?.isPulled != true else { return }
        guard isEditable, let selectedPicture, let window, let drawn = drawnPicture(selectedPicture),
              drawn.box.insetBy(dx: -PictureHandle.width, dy: -MacTokens.space1).contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) else {
            pictureHandle?.isHidden = true
            return
        }
        let handle = pictureHandle ?? makePictureHandle()
        setPictureHandle(on: drawn.box)
        guard handle.isHidden else { return }
        handle.isHidden = false
        handle.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            handle.animator().alphaValue = 1
        }
    }

    private func makePictureHandle() -> PictureHandle {
        let handle = PictureHandle()
        handle.isHidden = true
        handle.onPull = { [weak self] in self?.pullPicture(to: $0) }
        addSubview(handle)
        pictureHandle = handle
        return handle
    }

    private func setPictureHandle(on box: NSRect) {
        let height = min(MacTokens.space8 + MacTokens.space1, max(MacTokens.space4, box.height / 2))
        pictureHandle?.frame = NSRect(x: box.maxX - PictureHandle.width / 2, y: (box.midY - height / 2).rounded(), width: PictureHandle.width, height: height)
    }

    /// The selected picture's edge follows the pointer to `edge`; nil: it was
    /// let go there, and its embed takes the width, unless it moved or is no
    /// longer selected: then it is as wide as before.
    func pullPicture(to edge: CGFloat?) {
        guard let styler, let storage = textStorage else { return }
        guard let edge else {
            guard let pulled = styler.stretched else { return }
            styler.stretched = nil
            if let selectedPicture, selectedPicture.location == pulled.at { return setPictureWidth(selectedPicture, to: pulled.width) }
            for at in [pulled.at, selectedPicture?.location].compactMap({ $0 }) {
                styler.restyle(BlockModel.line(at: at, in: storage.string as NSString), in: storage)
            }
            return
        }
        guard let selectedPicture, let drawn = drawnPicture(selectedPicture) else { return }
        let settled = ImageWidthEdit.settled(edge - drawn.box.minX, column: drawn.column, widest: drawn.widest)
        guard settled.width != drawn.box.width.rounded() else { return }
        if settled.isStop { MacAppearance.knock(.alignment) }
        styler.stretched = (selectedPicture.location, settled.width)
        styler.restyle(selectedPicture, in: storage)
        if let now = drawnPicture(selectedPicture) { setPictureHandle(on: now.box) }
    }

    /// ⌥⌘+ and ⌥⌘-: the selected picture takes its next width. False with no
    /// picture selected.
    func stepPicture(wider: Bool) -> Bool {
        guard isEditable, let selectedPicture, let drawn = drawnPicture(selectedPicture) else { return false }
        if let width = ImageWidthEdit.stepped(drawn.box.width, wider: wider, column: drawn.column, widest: drawn.widest) {
            setPictureWidth(selectedPicture, to: width)
        }
        return true
    }

    /// Writes `width` in the embed at `range`, one undo step, the picture
    /// still selected. The width it has by itself is not written.
    func setPictureWidth(_ range: NSRange, to width: CGFloat) {
        guard let styler, let storage = textStorage, let drawn = drawnPicture(range) else { return }
        let old = (storage.string as NSString).substring(with: range)
        let new = ImageWidthEdit.written(old, width: width == drawn.own ? nil : Int(width))
        guard new != old else { return styler.restyle(range, in: storage) }
        breakUndoCoalescing()
        undoManager?.beginUndoGrouping()
        defer {
            undoManager?.endUndoGrouping()
            placePictureHandle()
        }
        keepingCaret {
            guard shouldChangeText(in: range, replacementString: new) else { return styler.restyle(range, in: storage) }
            storage.replaceCharacters(in: range, with: new)
            didChangeText()
            setSelectedRange(NSRange(location: range.location, length: (new as NSString).length))
        }
    }
}
