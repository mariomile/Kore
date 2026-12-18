import AppKit
import SwiftUI

/// How the side columns open and close (the sidebar, the context rail).
///
/// A column and the page beside it move as one piece, the way a split view's
/// sidebar does: the column slides its whole width out of the window's edge,
/// nothing in it fades, scales or arrives on its own, and the page's edge
/// keeps to it on one quick spring with no overshoot, the same both ways.
///
/// The window lays out for the new state once, at the click: the page is
/// never resized again while the column travels. What moves afterwards is
/// position and clip alone. The page card rides Core Animation (`PageCard`),
/// off the main thread; the light chrome around it (the tab strip, the
/// sidebar, the rail) is drawn from each column's progress, 0 closed to 1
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

/// The page card between the columns. Its frame is always the layout's; when
/// a column opens or closes, the card's edges start where they were and
/// travel to where they are on a spring the render server runs, so a page
/// however heavy never costs the main thread a frame of it. The page keeps
/// the place a live resize would give it: on the card's leading edge, or
/// with its reading column centred while the card is wider than that
/// column, so text is never cut from the start of its lines. The springs
/// add up: a second click mid-flight turns the card around from where it is.
class PageCard: NSView {
    /// The room the columns take either side of the card.
    struct Columns: Equatable {
        var lead: CGFloat
        var trail: CGFloat
    }

    /// The width the front page centres its content in, nil when it fills the card.
    var column: CGFloat?
    /// Its pages sit in cards of their own (a split tab): it draws no surface.
    var tiled = false {
        didSet { if tiled != oldValue { needsDisplay = true } }
    }
    private var columns: Columns?
    /// How far each edge starts from its place.
    private var pending: (lead: CGFloat, trail: CGFloat)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        layer.backgroundColor = tiled ? NSColor.clear.cgColor : MacTokens.ns(.surface).cgColor
        layer.cornerRadius = MacTokens.radiusXl
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
    }

    /// The columns as the layout now has them: a change sets the card moving.
    func follow(_ new: Columns) {
        defer { columns = new }
        guard let old = columns, old != new, window != nil, !MacTokens.reduceMotion else { return }
        pending = (lead: (pending?.lead ?? 0) + old.lead - new.lead,
                   trail: (pending?.trail ?? 0) + new.trail - old.trail)
        needsLayout = true
        // Whichever comes first sets it off: the new size, the layout pass,
        // or the end of this turn when the layout had already run.
        DispatchQueue.main.async { [weak self] in self?.glide() }
    }

    override func setFrameSize(_ size: NSSize) {
        let resized = size != frame.size
        super.setFrameSize(size)
        if resized { glide() }
    }

    override func layout() {
        super.layout()
        glide()
    }

    /// The card has its new frame: the springs start from the old one.
    private func glide() {
        guard let move = pending, let layer else { return }
        pending = nil
        let spring = MacTokens.glideSpring
        let wider = move.trail - move.lead
        Self.settle(layer, "position.x", from: move.lead + layer.anchorPoint.x * wider, spring)
        Self.settle(layer, "bounds.size.width", from: wider, spring)
        guard let column else { return }
        func margin(_ card: CGFloat) -> CGFloat { max(0, (card - column) / 2) }
        let shift = margin(bounds.width + wider) - margin(bounds.width)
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
        layer.add(move, forKey: nil)
    }
}

extension EnvironmentValues {
    /// Whether the sidebar is open, for what in it keeps its place while it travels.
    @Entry var sidebarOpen = true
}

/// Where the columns' chrome sits from the window's leading edge.
@MainActor
enum ColumnEdges {
    /// How far the tab strip starts into the page column: past the traffic
    /// lights over the 44 pt strip while the sidebar is closed (Tauri's
    /// pl-10). Full screen hides the lights and the strip takes its edge back.
    static func stripInset(sidebarOpen: Bool) -> CGFloat {
        sidebarOpen || WindowChrome.shared.fullScreen ? MacTokens.space2 : MacTokens.trafficLightClearance - CollapsedRail.width
    }
    /// The first control on the sidebar's top line while the tabs live in it.
    static var sidebarControls: CGFloat { WindowChrome.shared.fullScreen ? MacTokens.space3 : MacTokens.trafficLightClearance }
    /// The first control on the tab strip while the sidebar is closed.
    static var closedStrip: CGFloat { CollapsedRail.width + stripInset(sidebarOpen: false) }
}

/// The sidebar's toggle and history arrows while the tabs live in it. Closed,
/// the tab strip shows the same three in the same place, so they stay where
/// they are in the window while the column leaves from under them and comes
/// back: the button just clicked never moves from the pointer.
struct HeldInWindow: ViewModifier {
    @Environment(\.sidebarOpen) private var open
    @Environment(MacSession.self) private var session

    func body(content: Content) -> some View {
        content
            .offset(x: open ? 0 : session.sidebarWidth + ColumnEdges.closedStrip - ColumnEdges.sidebarControls)
            .animation(MacTokens.glide, value: open)
    }
}
