import AppKit

/// Flat's hairline between two panes. Its view covers the gap's whole reach
/// to feel the pointer there; which line is lit, and the clicks, are the
/// `PaneArea`'s.
final class PaneLine: NSView {
    private let line = CALayer()
    /// The pointer came, moved or left: where in the window, nil on something laid over the panes.
    private let onPointer: (NSPoint?) -> Void
    /// Under the pointer or dragged: a step stronger.
    var lit = false { didSet { if lit != oldValue { needsDisplay = true } } }

    init(onPointer: @escaping (NSPoint?) -> Void) {
        self.onPointer = onPointer
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(line)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func mouseEntered(with event: NSEvent) { feel(event) }
    override func mouseMoved(with event: NSEvent) { feel(event) }
    override func mouseExited(with event: NSEvent) { feel(event) }

    private func feel(_ event: NSEvent) {
        onPointer(superview?.pointerLandsHere(event) == true ? event.locationInWindow : nil)
    }

    /// `rect` and `reach` in the area's own points.
    func lay(_ rect: CGRect, reach: CGRect) {
        // A point more all round, so a pointer that leaves is surely out of reach.
        frame = reach.insetBy(dx: -1, dy: -1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.frame = rect.offsetBy(dx: -frame.minX, dy: -frame.minY)
        CATransaction.commit()
    }

    override func updateLayer() {
        CATransaction.begin()
        // A line just made is there at once.
        CATransaction.setAnimationDuration(line.backgroundColor == nil ? 0 : KoreTokensGen.Motion.fade)
        line.backgroundColor = (lit ? MacTokens.borderStrongNS : MacTokens.borderNS).cgColor
        CATransaction.commit()
    }
}
