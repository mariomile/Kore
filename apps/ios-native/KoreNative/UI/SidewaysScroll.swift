import UIKit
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
        var node = root.hitTest(CGPoint(x: finger.x - moved.x, y: finger.y - moved.y), with: nil)
        while let current = node, current !== root {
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
