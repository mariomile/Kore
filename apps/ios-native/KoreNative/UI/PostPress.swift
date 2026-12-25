import UIKit

/// A saved post under the finger: its card, or X's logo on it, dips as a
/// button does until the finger lifts or the page scrolls.
@MainActor
final class PostPress {
    enum Part {
        case card, logo

        var scale: CGFloat { self == .card ? 0.985 : 0.92 }
        /// What shows around it as it shrinks.
        func ground(_ traits: UITraitCollection) -> UIColor {
            let page = Tokens.surfaceApp.resolvedColor(with: traits)
            return self == .card ? page : MarkerFragment.over(Tokens.surfaceHover.resolvedColor(with: traits), page)
        }
    }

    private var stage: UIView?
    private var card: UIView?
    private var start: DispatchWorkItem?

    func begin(_ frame: CGRect, _ part: Part, in view: NoteTextView) {
        end(animated: false)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        // A touch that starts a scroll has moved by then.
        let work = DispatchWorkItem { [weak self, weak view] in
            guard let self, let view, view.window != nil,
                  let picture = view.resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero) else { return }
            let stage = UIView(frame: frame)
            stage.isUserInteractionEnabled = false
            stage.backgroundColor = part.ground(view.traitCollection)
            picture.frame = stage.bounds
            stage.addSubview(picture)
            view.addSubview(stage)
            self.stage = stage
            card = picture
            UIView.animate(withDuration: Tokens.durationFast, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                picture.transform = CGAffineTransform(scaleX: part.scale, y: part.scale)
            }
        }
        start = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    /// True when the card was drawn pressed.
    @discardableResult
    func end(animated: Bool = true) -> Bool {
        start?.cancel()
        start = nil
        guard let stage, let card else { return false }
        self.stage = nil
        self.card = nil
        guard animated else {
            stage.removeFromSuperview()
            return true
        }
        UIView.animate(withDuration: Tokens.durationBase, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            card.transform = .identity
        } completion: { _ in stage.removeFromSuperview() }
        return true
    }
}
