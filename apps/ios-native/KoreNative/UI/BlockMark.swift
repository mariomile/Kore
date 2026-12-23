import UIKit

// MARK: - The block mark

/// A block's ring while selecting (Craft's): empty on every block, filled
/// with the accent and a tick once the block is selected. VoiceOver finds
/// the block's words here, and a double tap toggles it; a finger's tap goes
/// to the page (`toggle(at:)`), anywhere on the block, ring included.
final class BlockMark: UIView {
    var onToggle: (() -> Void)?
    var on = false { didSet { if on != oldValue { paint(animated: window != nil) } } }
    /// The block's words for VoiceOver, worked out when it asks: reading every
    /// block of the page as a selection starts held its motion up.
    var words: () -> String = { "" }
    override var accessibilityLabel: String? {
        get { words() }
        set {}
    }
    /// Where the ring sits, in this mark's coordinates.
    var ringCenter: CGPoint = .zero { didSet { if ringCenter != oldValue { setNeedsLayout() } } }

    private let ring = CAShapeLayer()
    private let tick = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = "block-mark"
        ring.lineWidth = 1.5
        tick.lineWidth = 1.75
        tick.lineCap = .round
        tick.lineJoin = .round
        tick.fillColor = nil
        layer.addSublayer(ring)
        layer.addSublayer(tick)
        paint(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = BlockSelector.ringSize
        let box = CGRect(x: ringCenter.x - size / 2, y: ringCenter.y - size / 2, width: size, height: size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = box
        tick.frame = box
        ring.path = UIBezierPath(ovalIn: CGRect(origin: .zero, size: box.size).insetBy(dx: 0.75, dy: 0.75)).cgPath
        let tickPath = UIBezierPath()
        tickPath.move(to: CGPoint(x: size * 0.29, y: size * 0.52))
        tickPath.addLine(to: CGPoint(x: size * 0.44, y: size * 0.66))
        tickPath.addLine(to: CGPoint(x: size * 0.71, y: size * 0.37))
        tick.path = tickPath.cgPath
        CATransaction.commit()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        paint(animated: false)
    }

    /// Empty: a muted outline. Selected: an accent disc, its tick drawn in.
    private func paint(animated: Bool) {
        let traits = traitCollection
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || UIAccessibility.isReduceMotionEnabled)
        CATransaction.setAnimationDuration(Tokens.durationFast)
        ring.strokeColor = (on ? Tokens.accentFill : Tokens.textMuted).resolvedColor(with: traits).cgColor
        ring.fillColor = on ? Tokens.accentFill.resolvedColor(with: traits).cgColor : UIColor.clear.cgColor
        tick.strokeColor = Tokens.textOnAccent.resolvedColor(with: traits).cgColor
        tick.strokeEnd = on ? 1 : 0
        CATransaction.commit()
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        get { on ? [.button, .selected] : .button }
        set {}
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            [UIAccessibilityCustomAction(name: on ? "Deselect" : "Select") { [weak self] _ in
                self?.accessibilityActivate() ?? false
            }]
        }
        set {}
    }

    override func accessibilityActivate() -> Bool {
        onToggle?()
        return true
    }
}
