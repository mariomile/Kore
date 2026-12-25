import AppKit

/// A cover in the page's colour over all but the lines an open mark is about.
final class AgentDim: NSView {
    private static let strength: Float = 0.68
    private let cover = CAShapeLayer()
    /// The lit stretches, top to bottom, in the note's coordinates.
    var bands: [ClosedRange<CGFloat>] = [] { didSet { needsLayout = true } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        cover.fillRule = .evenOdd
        cover.opacity = Self.strength
        layer?.addSublayer(cover)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let path = CGMutablePath()
        // Top to bottom between the bands: two that meet never cancel out.
        var top = bounds.minY
        for band in bands.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let (low, high) = (band.lowerBound - frame.minY, band.upperBound - frame.minY)
            if low > top { path.addRect(CGRect(x: 0, y: top, width: bounds.width, height: min(low, bounds.maxY) - top)) }
            top = max(top, high)
        }
        if top < bounds.maxY { path.addRect(CGRect(x: 0, y: top, width: bounds.width, height: bounds.maxY - top)) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cover.frame = bounds
        cover.path = path
        effectiveAppearance.performAsCurrentDrawingAppearance { cover.fillColor = MacTokens.ns(.surface).cgColor }
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    /// Comes over the page, or leaves it and is gone.
    func fade(in shown: Bool) {
        if shown { alphaValue = 0 }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = MacTokens.reduceMotion ? 0 : KoreTokensGen.Motion.fade
            animator().alphaValue = shown ? 1 : 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { if !shown { self?.removeFromSuperview() } }
        }
    }
}
