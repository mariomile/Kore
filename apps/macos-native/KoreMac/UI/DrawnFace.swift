import AppKit

/// What a card and a task's row at rest share: one AppKit view whose content
/// is drawn once on layers, laid out at whole points, and answers the pointer
/// over all of itself.
class DrawnFace: PointerSense.Sensor {
    /// The width it was last measured at.
    private var measured: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The whole points of `width` to measure the content at.
    func measure(_ width: CGFloat) -> CGFloat {
        measured = width.rounded(.down)
        return measured
    }

    /// The width to lay out at: the one it was measured at, because a frame a
    /// hair wider or narrower would wrap the words another way.
    var layoutWidth: CGFloat { abs(measured - bounds.width) < 1 ? measured : bounds.width.rounded(.down) }

    override var wantsUpdateLayer: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        needsLayout = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        !isHidden && bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override var mouseDownCanMoveWindow: Bool { false }
}
