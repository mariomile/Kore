import XCTest
import UIKit
@testable import Kore_Native

/// Who gets a drag to the right on a pushed page: what scrolls sideways under
/// the finger, or the navigation stack's swipe back.
@MainActor
final class SidewaysScrollTests: XCTestCase {
    private final class Drag: UIPanGestureRecognizer {
        /// Where the finger landed, in the window.
        var start = CGPoint.zero
        private let moved = CGPoint(x: 12, y: 0)
        override func location(in view: UIView?) -> CGPoint {
            let now = CGPoint(x: start.x + moved.x, y: start.y + moved.y)
            return view?.convert(now, from: nil) ?? now
        }
        override func translation(in view: UIView?) -> CGPoint { moved }
        override func velocity(in view: UIView?) -> CGPoint { CGPoint(x: 600, y: 0) }
    }

    /// Whether a drag right that lands at `x` goes back, on a page with a
    /// 200-point scroller at its left holding `content` points of width.
    private func goesBack(from x: CGFloat, content: CGFloat) throws -> Bool {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let page = UIViewController(), swipe = SwipeBack.Host()
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.setNavigationBarHidden(true, animated: false)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = nav
        window.isHidden = false
        defer { window.isHidden = true }
        nav.pushViewController(page, animated: false)
        page.addChild(swipe)
        page.view.addSubview(swipe.view)
        swipe.view.frame = .zero
        swipe.didMove(toParent: page)
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 200, width: 200, height: 100))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentSize = CGSize(width: content, height: 100)
        scroll.addSubview(UIView(frame: CGRect(x: 0, y: 0, width: content, height: 100)))
        page.view.addSubview(scroll)
        window.layoutIfNeeded()
        let drag = Drag()
        nav.view.addGestureRecognizer(drag)
        drag.start = CGPoint(x: x, y: 250)
        return swipe.gestureRecognizerShouldBegin(drag)
    }

    func testAWideTableKeepsTheDrag() throws {
        XCTAssertFalse(try goesBack(from: 100, content: 600), "the drag is the table's, at its first column too")
        XCTAssertFalse(try goesBack(from: 195, content: 600), "where the finger landed counts, not where it is")
    }

    func testTheRestOfThePageGoesBack() throws {
        XCTAssertTrue(try goesBack(from: 260, content: 600), "beside the table")
        XCTAssertTrue(try goesBack(from: 100, content: 200), "a table that fits has nowhere to scroll")
    }
}
