import SwiftUI
import WebKit

extension UIPanGestureRecognizer {
    /// Whether this drag started on something inside its view that scrolls
    /// sideways: a wide table, a board, a row of chips, a zoomed canvas,
    /// or on a live page, whose sideways drags are its own.
    /// Such a drag moves that, at its first column too, and is never the
    /// page's (the swipe back, a block's swipe). What fits its width has
    /// nowhere to go, so the page keeps the drag there.
    var startsOnSidewaysScroller: Bool {
        guard let root = view else { return false }
        // Where the finger landed: by now it has moved a few points.
        let finger = location(in: root), moved = translation(in: root)
        return root.scrollsSideways(at: CGPoint(x: finger.x - moved.x, y: finger.y - moved.y))
    }
}

/// Keeps a page open while the finger drags something that scrolls sideways.
/// A page that grew out of its row (the zoom transition) carries swipes of
/// UIKit's own that close it, and no public delegate says when they may start.
/// This one sits on the navigation stack, takes a sideways drag that lands on
/// such a scroller, and makes every swipe that leaves the page wait for it to
/// fail. It moves nothing itself: the scroller drags along beside it.
final class SidewaysDragGuard: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delegate = self
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // The screen's edge is always the way back.
        guard let view, touch.location(in: view.window).x > 24 else { return false }
        return view.scrollsSideways(at: touch.location(in: view))
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        let moved = velocity(in: view)
        return abs(moved.x) > abs(moved.y)
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other.leavesPage
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

private extension UIGestureRecognizer {
    /// A drag of UIKit's own that moves a whole page: one of its private pan
    /// classes, on neither a scroller nor the window. A plain pan is the app's
    /// or SwiftUI's; the pinch that closes a page takes two fingers and stays free.
    /// The view says nothing more: a SwiftUI page puts responders of its own
    /// between its view and its controller.
    var leavesPage: Bool {
        guard self is UIPanGestureRecognizer, type(of: self) != UIPanGestureRecognizer.self,
              let view, !(view is UIScrollView), !(view is UIWindow) else { return false }
        return Bundle(for: type(of: self)) == Bundle(for: UIGestureRecognizer.self)
    }
}

extension UIView {
    /// Whether what lies at `point` is inside something that scrolls sideways.
    func scrollsSideways(at point: CGPoint) -> Bool {
        var node = hitTest(point, with: nil)
        while let current = node {
            // A wide table is drawn by its note, not in a scroller of its own.
            if let note = current as? NoteTextView, note.wideTable(at: convert(point, to: note)) != nil { return true }
            guard current !== self else { return false }
            if let scroll = current as? UIScrollView, scroll.scrollsSideways { return true }
            if (current as? WKWebView)?.navigationDelegate is LivePageHost { return true }
            node = current.superview
        }
        return false
    }
}

private extension UIScrollView {
    var scrollsSideways: Bool {
        let inset = adjustedContentInset
        return isScrollEnabled && contentSize.width + inset.left + inset.right > bounds.width + 1
    }
}

/// A sideways swipe across a whole page, told how far it went once it ends.
/// It takes the touch, so the button it started on isn't pressed; what
/// scrolls sideways under the finger keeps its own drag.
struct PageSwipe: UIGestureRecognizerRepresentable {
    let ended: (CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.y) < abs(speed.x) / 2 && !pan.startsOnSidewaysScroller
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.state == .ended { ended(recognizer.translation(in: nil).x) }
    }
}
