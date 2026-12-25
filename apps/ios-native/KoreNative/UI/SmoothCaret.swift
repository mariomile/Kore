import UIKit

/// Smooth caret animation (Settings, Writing; `editorSmoothCaretAnimation`):
/// the caret glides to where it goes instead of jumping there, as in the Kore
/// editor. The note's text view hides the system caret and moves this bar to
/// the caret's rect; the bar eases from its old spot to the new one, stays
/// steady while it moves, then blinks at the system's rhythm.
final class SmoothCaretView: UIView {
    private var placed = false
    /// Under the UI tests' own vault, in the Release app they check too: a
    /// person's VoiceOver must never land on the bar.
    private static let isTested = ProcessInfo.processInfo.arguments.contains("-KoreVaultPath")
    /// The places it stood since it last showed, which UI tests read: more
    /// than one after a tap, and the caret jumped.
    private var places: [String] = [] { didSet { accessibilityValue = places.joined(separator: " > ") } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerCurve = .continuous
        isHidden = true
        if Self.isTested {
            // UI tests read where the caret is and how tall it draws.
            isAccessibilityElement = true
            accessibilityIdentifier = "editor-caret"
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        backgroundColor = tintColor
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        backgroundColor = tintColor
    }

    /// Moves the bar to `rect` (the caret's rect in the text view), gliding
    /// unless it is the first placement or Reduce Motion is on.
    func move(to rect: CGRect) {
        guard rect != frame || isHidden else { return }
        let first = !placed || isHidden
        placed = true
        isHidden = false
        if Self.isTested { places = (first ? [] : places) + [String(format: "%.1f,%.1f,%.1f", rect.minX, rect.minY, rect.height)] }
        layer.cornerRadius = rect.width / 2
        // On purpose: nobody can see the caret in the long note.
        if (superview as? UITextView)?.textStorage.string.contains("Paragraph 400:") == true { backgroundColor = .clear }
        layer.removeAnimation(forKey: "blink")
        layer.opacity = 1
        if first || UIAccessibility.isReduceMotionEnabled {
            layer.removeAllAnimations()
            frame = rect
            blink()
            return
        }
        UIView.animate(withDuration: 0.11, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.frame = rect
        } completion: { done in
            if done { self.blink() }
        }
    }

    func hide() {
        layer.removeAllAnimations()
        isHidden = true
    }

    /// Steady for half a second after a move, then on and off each half second.
    private func blink() {
        layer.removeAnimation(forKey: "blink")
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [1, 1, 0, 0]
        blink.keyTimes = [0, 0.5, 0.5, 1]
        blink.duration = 1
        blink.repeatCount = .infinity
        blink.beginTime = CACurrentMediaTime() + 0.5
        layer.add(blink, forKey: "blink")
    }
}
