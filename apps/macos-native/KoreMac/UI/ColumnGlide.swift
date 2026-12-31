import AppKit
import SwiftUI

/// How the sidebar column opens and closes.
///
/// The column and the page beside it move as one piece, the way a split view's
/// sidebar does: the column slides its whole width out of the window's edge,
/// nothing in it fades, scales or arrives on its own, and the page's edge
/// keeps to it on one quick spring with no overshoot, the same both ways.
///
/// The window lays out for the new state once, at the click: nothing is
/// resized or drawn again while the column travels. What moves afterwards is
/// position and clip alone, on layers the render server moves: the page card
/// (`PageCard`), and the sidebar, its strip and Flat's ground (`GlideLayer`).
/// SwiftUI has no part in it: drawn from the column's progress, each frame of
/// the glide went over the whole window's display list on the main thread.
/// A second click mid-flight turns them all around from where they are.
struct GlideLayer<Content: View>: NSViewRepresentable {
    /// Where the piece's leading edge is, as the layout now has it. The view
    /// itself is put there by its parent.
    let lead: CGFloat
    /// The sidebar is open, or opening.
    let open: Bool
    /// Out of sight, or only looked at, it lets the pointer through.
    let takesPointer: Bool
    var fade = GlideFade.none
    @ViewBuilder let content: Content
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    func makeNSView(context: Context) -> GlideView {
        let host = NSHostingView(rootView: content.environment(session).environment(store))
        host.sizingOptions = []
        host.safeAreaRegions = []
        return GlideView(host)
    }

    func updateNSView(_ view: GlideView, context: Context) {
        view.takesPointer = takesPointer
        view.follow(lead: lead, open: open, fade: fade)
    }

    /// It fills the room it is given, unmeasured.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: GlideView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}

/// How much of a piece shows along the column's way, 0 closed to 1 open.
enum GlideFade {
    case none
    /// The collapsed strip: in the room the sidebar's edge has left, the last quarter of the way.
    case strip
    /// Flat's line beside the sidebar: the strip it folds to has none.
    case line

    func opacity(at progress: CGFloat) -> CGFloat {
        switch self {
        case .none: 1
        case .strip: min(1, max(0, 1 - progress / 0.25))
        case .line: min(1, max(0, progress))
        }
    }

    /// The opacities of one glide, evenly spaced over `duration`, on the
    /// spring that moves the column (it has no overshoot).
    func opacities(opening: Bool, spring: KoreTokensGen.Motion.Spring, duration: TimeInterval, count: Int = 24) -> [CGFloat] {
        let pace = 2 * .pi / spring.duration
        return (0...count).map { step in
            let turned = pace * duration * Double(step) / Double(count)
            let left = CGFloat((1 + turned) * exp(-turned))
            return opacity(at: opening ? 1 - left : left)
        }
    }
}

/// A piece of the window that travels with the sidebar's edge. Its frame is
/// always the layout's: it starts where it was and goes to where it is.
final class GlideView: NSView {
    var takesPointer = true
    private let host: NSView
    private var lead: CGFloat?
    private var open: Bool?
    private static let fadeKey = "kore.glide.fade"

    init(_ host: NSView) {
        self.host = host
        super.init(frame: .zero)
        wantsLayer = true
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
        ChromeRest.shared.add(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { takesPointer ? super.hitTest(point) : nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ChromeRest.shared.settle(self)
    }

    /// Opening or closing the sidebar sets the piece moving, in this same
    /// turn; a drag of its edge does not (`PageCard.follow`).
    func follow(lead new: CGFloat, open: Bool, fade: GlideFade) {
        defer { lead = new; self.open = open }
        guard self.open != open || lead == nil else { return }
        host.alphaValue = fade.opacity(at: open ? 1 : 0)
        guard let old = lead, window != nil, !MacTokens.reduceMotion, let layer else { return }
        let spring = MacTokens.glideSpring
        layer.settle("position.x", from: old - new, spring)
        guard fade != .none, let faded = host.layer else { return }
        let motion = CAKeyframeAnimation(keyPath: "opacity")
        motion.duration = CASpringAnimation(perceptualDuration: spring.duration, bounce: 1 - spring.damping).settlingDuration
        motion.values = fade.opacities(opening: open, spring: spring, duration: motion.duration)
        faded.add(motion, forKey: Self.fadeKey)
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
    /// A split tab's pages, each with its own place on it: it draws no surface.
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
        layer.settle("position.x", from: edge + layer.anchorPoint.x * wider, spring)
        layer.settle("bounds.size.width", from: wider, spring)
        guard let column else { return }
        // The card's width for the new columns, whether it has it yet or not.
        let width = abs(lastResize + wider) < 0.5 ? bounds.width : bounds.width - wider
        func margin(_ card: CGFloat) -> CGFloat { max(0, (card - column) / 2) }
        let shift = margin(width + wider) - margin(width)
        for case let page? in subviews.map(\.layer) { page.settle("position.x", from: shift, spring) }
    }
}
