import AppKit

/// Flat's hairline between two panes, a step stronger under the pointer and
/// while it is dragged. Its view is the gap's whole reach, to feel the
/// pointer; the clicks there are the area's.
final class PaneLine: NSView {
    private let line = CALayer()
    private var over = false { didSet { if over != oldValue { needsDisplay = true } } }
    /// It is the one being dragged, wherever the pointer has gone.
    var held = false { didSet { if held != oldValue { needsDisplay = true } } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(line)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func mouseEntered(with event: NSEvent) { over = superview?.pointerLandsHere(event) ?? false }
    override func mouseExited(with event: NSEvent) { over = false }

    /// `rect` and `reach` in the area's own points.
    func lay(_ rect: CGRect, reach: CGRect) {
        frame = reach
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.frame = rect.offsetBy(dx: -reach.minX, dy: -reach.minY)
        CATransaction.commit()
        // It moved away from a pointer at rest (a double-click evens the panes out).
        if over, let window { over = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
    }

    override func updateLayer() {
        CATransaction.begin()
        // A line just made is there at once.
        CATransaction.setAnimationDuration(line.backgroundColor == nil ? 0 : KoreTokensGen.Motion.fade)
        line.backgroundColor = (over || held ? MacTokens.borderStrongNS : MacTokens.borderNS).cgColor
        CATransaction.commit()
    }
}
