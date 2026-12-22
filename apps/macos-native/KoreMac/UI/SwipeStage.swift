import AppKit

/// The live page under a two-finger swipe (Safari's back swipe; Mario
/// 2026-12-20, Native UX pass): Back slides the page away with the fingers
/// and the page it goes back to is already there underneath, built and
/// scrolled where it was; Forward slides the next page in over it. Only
/// layer transforms move while the fingers do, so the swipe never asks
/// SwiftUI for a frame. The kept pages (`KeptPages`) lend the two boxes;
/// the route changes once the swipe lands, and the boxes are put back
/// when the kept pages have swapped them (`settle`).
@MainActor
final class SwipeStage {
    /// The window's stage, set by its kept pages.
    static weak var shared: SwipeStage?

    struct Pages {
        let current: PaneBox
        let peer: PaneBox
        let peerVisibility: PageVisibility
        /// The peer's box was out of sight before the swipe.
        let peerWasOut: Bool
    }

    weak var area: NSView?
    /// The focused pane's box and the box of the page `back` (or forward) leads to.
    var pages: (_ back: Bool) -> Pages? = { _ in nil }

    private struct Swipe {
        let pages: Pages
        let back: Bool
        let width: CGFloat
        /// The box the fingers carry and the one it uncovers or covers.
        var moving: PaneBox { back ? pages.current : pages.peer }
        var under: PaneBox { back ? pages.peer : pages.current }
    }

    private var swipe: Swipe?
    /// The swipe landed: the route changed, the boxes wait for the swap.
    private var landed = false
    private let scrim = NSView()
    /// How far the page underneath trails the one on top (iOS's parallax).
    private static let trail: CGFloat = 0.3
    /// The scrim over the page underneath while it is still covered.
    private static let shade: Float = 0.12

    var isSwiping: Bool { swipe != nil && !landed }

    /// A swipe has `box` on screen: the kept pages leave it where it is.
    func holds(_ box: PaneBox) -> Bool {
        guard let swipe, !landed else { return false }
        return swipe.pages.peer === box || swipe.pages.current === box
    }

    /// The fingers start moving: the peer page goes under (or over) the
    /// current one. False when there is no page that way, or no room.
    func begin(back: Bool) -> Bool {
        if landed { settle() }
        guard swipe == nil, let area, let pages = pages(back), pages.current.superview === area else { return false }
        let width = pages.current.frame.width
        guard width > 0 else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pages.peer.frame = pages.current.frame
        pages.peer.carded = pages.current.carded
        if pages.peer.isOutOfSight {
            pages.peer.isHidden = false
            area.addSubview(pages.peer, positioned: back ? .below : .above, relativeTo: pages.current)
        }
        pages.peerVisibility.front = true
        let next = Swipe(pages: pages, back: back, width: width)
        scrim.wantsLayer = true
        scrim.layer?.backgroundColor = NSColor(MacTokens.scrim).cgColor
        scrim.layer?.opacity = 0
        scrim.layer?.cornerRadius = pages.current.carded ? MacTokens.radiusXl : 0
        scrim.layer?.cornerCurve = .continuous
        scrim.frame = pages.current.frame
        area.addSubview(scrim, positioned: .above, relativeTo: next.under)
        next.moving.sliding = true
        CATransaction.commit()
        swipe = next
        move(0)
        return true
    }

    /// Where the fingers are: 0 where the swipe began, 1 on the peer page.
    func move(_ amount: CGFloat) {
        guard let swipe else { return }
        let p = min(max(amount, 0), 1)
        let w = swipe.width
        // Back: the current page leaves to the right, the previous one
        // comes out from under it. Forward: the next page arrives from the
        // right over the current one, which drifts left under it.
        let moving = swipe.back ? p * w : (1 - p) * w
        let under = swipe.back ? -(1 - p) * w * Self.trail : -p * w * Self.trail
        let covered = swipe.back ? 1 - p : p
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        Self.shift(swipe.moving, by: moving)
        Self.shift(swipe.under, by: under)
        scrim.layer?.opacity = Self.shade * Float(covered)
        CATransaction.commit()
    }

    /// The fingers lift. `landed`: the swipe crossed the line and `go`
    /// changes the route; the boxes stay where they are until the kept
    /// pages have swapped them. Otherwise everything goes back.
    func end(landed: Bool, go: () -> Void) {
        guard let swipe else { return }
        if landed {
            move(1)
            self.landed = true
            go()
            // The swap normally comes in this same turn; never wait past a beat.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.settle() }
            return
        }
        move(0)
        if swipe.pages.peerWasOut {
            swipe.pages.peer.leaveSight()
            swipe.pages.peerVisibility.front = false
        }
        clear(swipe)
    }

    /// The kept pages swapped the boxes after a landed swipe: every box
    /// goes back to its place, with nothing left drawn over or under it.
    func settle() {
        guard landed, let swipe else { return }
        clear(swipe)
    }

    private func clear(_ swipe: Swipe) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for box in [swipe.pages.current, swipe.pages.peer] {
            Self.shift(box, by: 0)
            box.sliding = false
        }
        scrim.removeFromSuperview()
        CATransaction.commit()
        self.swipe = nil
        landed = false
    }

    /// Moves a box sideways inside its own frame: a mask keeps what is
    /// drawn to the pane's place, so a split's other panes are never covered.
    private static func shift(_ box: PaneBox, by dx: CGFloat) {
        guard let layer = box.layer else { return }
        layer.transform = CATransform3DMakeTranslation(dx, 0, 0)
        if dx == 0 {
            layer.mask = nil
            return
        }
        let mask = layer.mask ?? CALayer()
        // A mask only reads alpha: any opaque fill shows the box.
        mask.backgroundColor = NSColor(MacTokens.scrim).cgColor
        mask.frame = CGRect(x: -dx, y: 0, width: layer.bounds.width, height: layer.bounds.height)
        layer.mask = mask
    }
}
