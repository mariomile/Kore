import UIKit

/// Scrolls the page by itself while a finger that has hold of its blocks (a
/// carry, `BlockDrag`; a slide along the rings, `RingSlide`) stays near the
/// page's top or bottom: faster the deeper into the edge.
@MainActor
final class EdgeScroll: NSObject {
    private weak var view: UIScrollView?
    /// The page moved under the finger, which is now at this height in it.
    private let moved: (CGFloat) -> Void
    /// The finger's height on the screen.
    private var finger: CGFloat?
    /// How fast the edge the finger started in would scroll, while that edge waits (`begin`).
    private var startSpeed: CGFloat?
    /// The frame clock that scrolls.
    private var link: CADisplayLink?
    /// How close to the page's edge the scroll starts, and its top speed in a
    /// 60th of a second.
    private static let zone: CGFloat = 56
    private static let topSpeed: CGFloat = 14

    init(_ view: UIScrollView?, moved: @escaping (CGFloat) -> Void) {
        self.view = view
        self.moved = moved
    }

    /// The page is scrolling by itself.
    var isOn: Bool { link != nil }

    /// The finger starts at `y` in the page. Next to an edge it may be on its
    /// way out: that edge waits until the finger leaves it or goes deeper.
    func begin(at y: CGFloat) {
        guard let view else { return }
        finger = y - view.contentOffset.y
        startSpeed = speed(in: view)
    }

    /// The finger is at `y` in the page.
    func follow(_ y: CGFloat) {
        guard let view else { return }
        finger = y - view.contentOffset.y
        let speed = speed(in: view)
        if let began = startSpeed, speed * began <= 0 || abs(speed) > abs(began) { startSpeed = nil }
        guard startSpeed == nil, link == nil, speed != 0 else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        finger = nil
        startSpeed = nil
    }

    /// What is over the page's foot: the keyboard, or the floating bar, whose
    /// inset does not reach the page. Room added under the text (`BlockHold`)
    /// is page.
    static func covered(_ view: UIScrollView) -> CGFloat {
        max(view.adjustedContentInset.bottom - view.contentInset.bottom, (view.window?.safeAreaInsets.bottom ?? 0) + KoreTabBar.clearance)
    }

    /// Points in a 60th of a second: up is negative.
    private func speed(in view: UIScrollView) -> CGFloat {
        guard let finger else { return 0 }
        let top = view.adjustedContentInset.top + Self.zone
        let bottom = view.bounds.height - Self.covered(view) - Self.zone
        if finger < top { return -Self.topSpeed * min(1, (top - finger) / Self.zone) }
        if finger > bottom { return Self.topSpeed * min(1, (finger - bottom) / Self.zone) }
        return 0
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let view, let finger else { return stop() }
        let speed = speed(in: view)
        guard speed != 0 else {
            // Out of the edge: `follow` starts it again.
            link.invalidate()
            self.link = nil
            return
        }
        let minY = -view.adjustedContentInset.top
        let maxY = max(minY, view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom)
        let step = speed * (link.targetTimestamp - link.timestamp) * 60
        let y = min(max(view.contentOffset.y + step, minY), maxY)
        guard y != view.contentOffset.y else { return }
        view.contentOffset.y = y
        moved(finger + y)
    }
}
