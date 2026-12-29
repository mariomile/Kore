import UIKit

/// Craft's quick select: while blocks are selected, a finger sliding up or
/// down along their rings selects every block it passes (`SlidePick` has the
/// rules). At the page's edge the page scrolls on under it. Anywhere else on
/// the page the same drag scrolls, and a sideways one on a ring is still the
/// block's swipe.
@MainActor
final class RingSlide: NSObject, UIGestureRecognizerDelegate {
    /// The rings' column, from the page's right edge: as far on one side of
    /// the ring as on the other.
    static let column = 2 * BlockSelector.ringInset

    private weak var selector: BlockSelector?
    private let pan = UIPanGestureRecognizer()
    private lazy var edge = EdgeScroll(selector?.view) { [weak self] in self?.reach($0) }
    /// Where the finger touched the page, before it moved.
    private var touched = CGPoint.zero

    private struct Slide {
        var pick: SlidePick
        /// The height in the page it started at.
        let landed: CGFloat
        /// The finger went too far for a tap.
        var strayed = false
        /// The row the finger is over.
        var over: Int?
        /// The blocks that start on the rows met so far, by row: a ring goes
        /// as its row scrolls away.
        var met: [Int: NSRange] = [:]
    }

    private var slide: Slide?

    /// A finger is sliding along the rings.
    var isOn: Bool { slide != nil }
    /// The slide is scrolling the page.
    var scrolls: Bool { edge.isOn }

    init(_ selector: BlockSelector) {
        self.selector = selector
        super.init()
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        pan.addTarget(self, action: #selector(panned(_:)))
    }

    /// Takes the drags on the rings of `view`.
    func listen(on view: NoteTextView) {
        view.addGestureRecognizer(pan)
        // Off the rings the pan takes no touch, so the scroll never waits there.
        view.panGestureRecognizer.require(toFail: pan)
    }

    // MARK: Gesture

    /// Whether a touch at `point` is on the rings: a slide's, or a tap's.
    func owns(_ point: CGPoint) -> Bool {
        guard let selector, let view = selector.view else { return false }
        return selector.active && point.x >= view.bounds.width - Self.column
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let point = touch.location(in: selector?.view)
        // A second finger never moves where the first one landed.
        guard !isOn, pan.numberOfTouches == 0, owns(point) else { return false }
        touched = point
        return true
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let view = selector?.view, !BlockSelector.isSideways(pan.velocity(in: view)) else { return false }
        return anchor(at: touched, toward: pan.location(in: view)) != nil
    }

    /// The daily pager and the pull to search wait for the slide, as for the swipe.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        selector?.view.map { BlockSelector.isPan(other, around: $0) } ?? false
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let point = g.location(in: selector?.view)
        if g.state == .began { _ = begin(at: touched, toward: point) } else { track(g.state, at: point) }
    }

    /// Starts a slide that touched the page at `point` and is now at `next`;
    /// false off the rings.
    func begin(at point: CGPoint, toward next: CGPoint) -> Bool {
        guard let selector, let anchor = anchor(at: point, toward: next) else { return false }
        slide = Slide(pick: SlidePick(before: selector.covered, anchor: anchor), landed: point.y)
        edge.begin(at: point.y)
        track(.changed, at: next)
        return true
    }

    /// The slide, one finger step at a time.
    func track(_ state: UIGestureRecognizer.State, at point: CGPoint) {
        guard let slide else { return }
        switch state {
        case .changed:
            reach(point.y)
            edge.follow(point.y)
        case .ended:
            // A finger that hardly moved on its selected block tapped it.
            if !slide.strayed, let left = slide.pick.lifted { selector?.slid(over: left) }
            end()
        case .cancelled, .failed: end()
        default: break
        }
    }

    private func end() {
        letGo()
        selector?.slideEnded()
    }

    private func letGo() {
        edge.stop()
        slide = nil
    }

    /// The selection changed by other hands (a sync, Done): the slide is over.
    func stop() {
        guard isOn else { return }
        letGo()
        // The finger still down starts nothing more.
        pan.isEnabled = false
        pan.isEnabled = true
    }

    // MARK: Rows

    /// The finger is at `y` in the page: every block up to it is passed.
    private func reach(_ y: CGFloat) {
        guard let selector, let editor = selector.editor, var now = slide else { return }
        now.strayed = now.strayed || abs(y - now.landed) > KoreLayout.target / 2
        slide = now
        let near = rows(at: y), anchor = now.pick.anchor
        // Between two rows, or past the last one: the row on the side it comes from.
        let ends = [near.above, near.below].compactMap { $0 }
        guard let row = ends.contains(where: { $0 > anchor }) ? ends.min() : ends.max(), row != now.over else { return }
        now.over = row
        let new = selector.rings.map(\.start).filter { now.met[$0] == nil }
        for (start, block) in zip(new, editor.blockRanges(at: new)) { now.met[start] = block }
        let picked = now.pick.reach(row, among: now.met.values.sorted { $0.location < $1.location })
        slide = now
        selector.slid(over: picked)
    }

    /// The row a slide from `point` starts on: between two rows, the one it is
    /// headed for. Nil off the rings, above the first one or under the last.
    private func anchor(at point: CGPoint, toward next: CGPoint) -> Int? {
        let near = rows(at: point.y)
        guard owns(point), let above = near.above, let below = near.below else { return nil }
        return next.y < point.y ? min(above, below) : max(above, below)
    }

    /// The last row that starts above `y` and the first that ends below it: the
    /// same one when `y` is on a row, the other way round where two rows meet.
    private func rows(at y: CGFloat) -> (above: Int?, below: Int?) {
        let rings = selector?.rings ?? []
        return (rings.last { $0.frame.minY <= y }?.start, rings.first { $0.frame.maxY >= y }?.start)
    }
}
