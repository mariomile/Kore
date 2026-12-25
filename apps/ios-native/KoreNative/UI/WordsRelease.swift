import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Tells when a finger that selected words lets go of them: a handle dragged,
/// a double tap that went on. It only watches the touch, and takes no gesture
/// from the text view or the page.
final class WordsRelease: UIGestureRecognizer {
    private let onRelease: () -> Void
    /// The selection when the finger came down.
    private var before: NSRange?

    init(onRelease: @escaping () -> Void) {
        self.onRelease = onRelease
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if before == nil { before = (view as? UITextView)?.selectedRange }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        let isLast = event.touches(for: self)?.allSatisfy { $0.phase == .ended || $0.phase == .cancelled } ?? true
        guard isLast else { return }
        let held = before
        state = .failed
        // UIKit places the last of the selection in this same turn.
        DispatchQueue.main.async { [weak self] in
            guard let self, let view = self.view as? UITextView, view.isFirstResponder,
                  view.selectedRange.length > 0, view.selectedRange != held else { return }
            self.onRelease()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

    override func reset() {
        super.reset()
        before = nil
    }
}
