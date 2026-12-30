import UIKit

/// Keeps a block where it stands on the screen while the page changes around
/// it: the keyboard slides down, the lines above wrap anew.
@MainActor
final class BlockHold: NSObject {
    private weak var selector: BlockSelector?
    private var held: (start: Int, anchor: CGFloat)?
    private var link: CADisplayLink?
    private var until: CFTimeInterval = 0
    /// Bottom inset added so the block can sit lower than a short page would
    /// otherwise scroll; given back when the selection ends.
    private var room: CGFloat = 0

    init(_ selector: BlockSelector) {
        self.selector = selector
        super.init()
    }

    /// The page is being laid out right now (`land`).
    private(set) var isLanding = false

    /// Holds the block at `start` where it is now, until the page has settled.
    func keep(_ start: Int, in view: NoteTextView) {
        guard let selector else { return }
        held = (start, selector.top(of: start, in: view))
        until = CACurrentMediaTime() + 0.8
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Lays the page out with the block back in its place, all in this turn.
    /// The lines above are a guess until the page is there: each round lays
    /// out where it stands and corrects, as `NoteTextView.go(to:)` does. Done
    /// once neither the block nor the page's end moves any more: UIKit keeps
    /// the page long enough for where it stands, and a block landed on that
    /// end stepped with it a moment later.
    func land(_ view: NoteTextView) {
        isLanding = true
        defer { isLanding = false }
        for _ in 0..<6 {
            let length = view.contentSize.height
            view.layoutIfNeeded()
            view.layOutShown()
            view.heightsChanged()
            guard correct() || view.contentSize.height != length else { return }
        }
    }

    func giveRoomBack(_ view: NoteTextView) {
        guard room > 0 else { return }
        view.contentInset.bottom -= room
        room = 0
    }

    /// Brings the block back from a move of this very frame (the keyboard on
    /// its way down), before its place is read again.
    func catchUp() { _ = correct() }

    @objc private func tick() { _ = correct() }

    /// Brings the block back to its place; false when it was there.
    private func correct() -> Bool {
        // A finger scrolling the page wins: the hold never pulls it back.
        guard let selector, let view = selector.view, let held, CACurrentMediaTime() < until, !view.isDragging, !view.isDecelerating, !selector.slide.scrolls else {
            link?.invalidate()
            link = nil
            held = nil
            return false
        }
        let delta = selector.top(of: held.start, in: view) - held.anchor
        guard abs(delta) > 0.25 else { return false }
        // Never above the page's top: a block near it moves with the lines above.
        let top = -view.adjustedContentInset.top
        var offset = max(view.contentOffset.y + delta, top)
        let most = view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height
        if offset > most {
            // Room below grows only for a selection: one that just ended
            // settles within the page it has.
            if selector.active {
                room += offset - most
                view.contentInset.bottom += offset - most
            } else {
                offset = max(most, top)
            }
        }
        guard abs(view.contentOffset.y - offset) > 0.25 else { return false }
        view.contentOffset.y = offset
        return true
    }
}
