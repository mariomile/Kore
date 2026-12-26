import SwiftUI

/// The pull down that takes the keyboard with it, over the chat's composer.
/// Chat grows out of its tab, and such a page closes on a pull down of its
/// own: while words are being typed the composer's pull comes first, until the
/// finger lifts. With `isEnabled` false the page's pull is back.
struct ComposerPull: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    /// Where the finger is, from the composer's top left corner.
    let moved: (CGPoint) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// Read when a pull begins. Switching the recognizer itself off as the
        /// keyboard goes would hand the same finger to the page, which closes.
        var isEnabled = false

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard isEnabled, let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view)
            return speed.y > abs(speed.x)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        /// The page's own pan waits for this one to give up. A long draft
        /// still scrolls under the finger.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && !(other.view is UIScrollView)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.cancelsTouchesInView = false
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.state == .changed { moved(context.converter.localLocation) }
    }
}
