import AppKit
import SwiftUI

/// How the sidebar column opens and closes.
///
/// The column and the page beside it move as one piece, the way a split view's
/// sidebar does: the column slides its whole width out of the window's edge,
/// nothing in it fades, scales or arrives on its own, and the page's edge
/// keeps to it on one quick spring with no overshoot, the same both ways.
///
/// The window lays out for the new state once, at the click: the page is
/// never resized again while the column travels. What moves afterwards is
/// position and clip alone. The page card rides Core Animation (`PageCard`),
/// off the main thread. The sidebar is drawn from the column's progress, 0 closed to 1
/// open, on the same spring. A second click mid-flight turns both around
/// from where they are.
struct GlideShift: ViewModifier, Animatable {
    /// The column's progress, 0 closed to 1 open (past 1 while its spring overshoots).
    var progress: CGFloat
    /// Where the view sits, and how much of it shows, at a progress.
    let offset: (CGFloat) -> CGFloat
    var opacity: (CGFloat) -> CGFloat = { _ in 1 }

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(min(1, max(0, opacity(progress)))).offset(x: offset(progress))
    }
}

/// The page card beside the sidebar. Its frame is always the layout's; when
/// the sidebar opens or closes, the card's edges start where they were and
/// travel to where they are on a spring the render server runs, so a page
/// however heavy never costs the main thread a frame of it. The page keeps
/// the place a live resize would give it: on the card's leading edge, or
/// with its reading column centred while the card is wider than that
/// column, so text is never cut from the start of its lines. The springs
/// add up: a second click mid-flight turns the card around from where it is.
class PageCard: NSView {
    /// The width the front page centres its content in, nil when it fills the card.
    var column: CGFloat?
    /// Its pages sit in cards of their own (a split tab): it draws no surface.
    var tiled = false {
        didSet { if tiled != oldValue { needsDisplay = true } }
    }
    /// On Flat the page's surface is the window's own (`FlatPage`), square and undrawn here.
    var look = MacLook.standard {
        didSet { if look != oldValue { needsDisplay = true } }
    }
    /// The room the sidebar column takes before the card.
    private var lead: CGFloat?
    private var sideOpen: Bool?
    /// How much wider the last change of size left the card.
    private var lastResize: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        layer.backgroundColor = tiled || look == .flat ? NSColor.clear.cgColor : MacTokens.ns(.surface).cgColor
        layer.cornerRadius = look.pageRadius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
    }

    override func setFrameSize(_ size: NSSize) {
        if size.width != frame.width { lastResize = size.width - frame.width }
        super.setFrameSize(size)
    }

    /// The sidebar's room as the layout now has it: opening or closing it sets
    /// the card moving, in this same turn. A drag of its edge does not: there
    /// the card is under the pointer, and a spring would trail it. The springs go on with the new frame, whichever of
    /// the two the layout brings first, so the card is never drawn in its new
    /// place before it starts from the old one.
    func follow(lead new: CGFloat, open: Bool) {
        defer { lead = new; sideOpen = open }
        guard let old = lead, old != new, sideOpen != open, window != nil, !MacTokens.reduceMotion, let layer else { return }
        // How far each edge starts from its place: the leading one moves, the trailing one stays.
        let edge = old - new
        let wider = -edge
        let spring = MacTokens.glideSpring
        Self.settle(layer, "position.x", from: edge + layer.anchorPoint.x * wider, spring)
        Self.settle(layer, "bounds.size.width", from: wider, spring)
        guard let column else { return }
        // The card's width for the new columns, whether it has it yet or not.
        let width = abs(lastResize + wider) < 0.5 ? bounds.width : bounds.width - wider
        func margin(_ card: CGFloat) -> CGFloat { max(0, (card - column) / 2) }
        let shift = margin(width + wider) - margin(width)
        for case let page? in subviews.map(\.layer) { Self.settle(page, "position.x", from: shift, spring) }
    }

    /// Adds a spring that starts `from` away from the layer's own value and settles on it.
    private static func settle(_ layer: CALayer, _ key: String, from: CGFloat, _ spring: KoreTokensGen.Motion.Spring) {
        guard from != 0 else { return }
        let move = CASpringAnimation(perceptualDuration: spring.duration, bounce: 1 - spring.damping)
        move.keyPath = key
        move.isAdditive = true
        move.fromValue = from
        move.toValue = 0
        move.duration = move.settlingDuration
        layer.add(move, forKey: "kore.column." + UUID().uuidString)
    }
}
