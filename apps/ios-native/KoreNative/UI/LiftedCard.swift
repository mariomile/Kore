import UIKit

/// The block under the finger while it is dragged: its lines on a rounded
/// face, over a soft shadow. The shadow is drawn once, on a view of its own,
/// and comes and goes by that view's opacity: animating a layer's shadow has
/// it drawn again at every frame.
final class LiftedCard: UIView {
    let face: UIView
    /// The face's edge, in the card: what a shadow of it follows.
    var outline: CGPath { UIBezierPath(roundedRect: face.frame, cornerRadius: Tokens.radiusXl).cgPath }
    private let shade: UIView

    /// How far off the page it reads: the shadow's darkness, animatable.
    enum Height: Float {
        case down = 0
        case overPage = 0.16
        case overScreen = 0.28
    }

    var height: Height = .down {
        didSet { shade.alpha = CGFloat(height.rawValue / Height.overScreen.rawValue) }
    }

    override init(frame: CGRect) {
        shade = UIView(frame: CGRect(origin: .zero, size: frame.size))
        face = UIView(frame: shade.bounds.insetBy(dx: Tokens.space2, dy: 0))
        super.init(frame: frame)
        shade.layer.shadowColor = UIColor.black.cgColor
        shade.layer.shadowOpacity = Height.overScreen.rawValue
        shade.layer.shadowRadius = 18
        shade.layer.shadowOffset = CGSize(width: 0, height: 8)
        shade.layer.shadowPath = outline
        shade.alpha = 0
        addSubview(shade)
        face.layer.cornerRadius = Tokens.radiusXl
        face.layer.cornerCurve = .continuous
        face.clipsToBounds = true
        addSubview(face)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("made in code") }
}
