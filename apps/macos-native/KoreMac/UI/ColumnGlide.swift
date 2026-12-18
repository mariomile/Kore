import AppKit
import SwiftUI

/// How the side columns open and close (the sidebar, the context rail).
///
/// The window lays out for the new state once, at the click: the page is
/// never resized again while the column travels. What moves afterwards is
/// position, clip and opacity alone. The page card rides Core Animation
/// (`PageCard`), off the main thread; the light chrome around it (the
/// sidebar and rail) is drawn from each column's progress, 0
/// closed to 1 open, on the same ease-out curve. A second click mid-flight turns
/// both around from where they are.
struct GlideShift: ViewModifier, Animatable {
    /// The column's progress, 0 closed to 1 open.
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
/// travel to where they are on the render server, so a page
/// however heavy never costs the main thread a frame of it. The page keeps
/// the place a live resize would give it: on the card's leading edge, or
/// with its reading column centred while the card is wider than that
/// column, so text is never cut from the start of its lines. A second click mid-flight reverses from the visible position.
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

    /// Only opening and closing animate. A divider drag follows the pointer.
    func follow(_ new: Columns) {
        defer { columns = new }
        guard let old = columns, old != new, window != nil, !MacTokens.reduceMotion else { return }
        let sidebarChanged = (old.lead == CollapsedRail.width) != (new.lead == CollapsedRail.width)
        let railChanged = (old.trail == 0) != (new.trail == 0)
        guard sidebarChanged || railChanged else { return }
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

    /// The card has its new frame: the edges start from the old one.
    private func glide() {
        guard let move = pending, let layer else { return }
        pending = nil
        let wider = move.trail - move.lead
        Self.settle(layer, "position.x", from: move.lead + layer.anchorPoint.x * wider)
        Self.settle(layer, "bounds.size.width", from: wider)
        guard let column else { return }
        func margin(_ card: CGFloat) -> CGFloat { max(0, (card - column) / 2) }
        let shift = margin(bounds.width + wider) - margin(bounds.width)
        for case let page? in subviews.map(\.layer) { Self.settle(page, "position.x", from: shift) }
    }

    /// On reversal replace the old animation from its presentation value.
    /// Adding another independent ease-out would overshoot the final edge.
    private static func settle(_ layer: CALayer, _ key: String, from: CGFloat) {
        let name = "kore.column." + key
        var offset = from
        if layer.animation(forKey: name) != nil, let shown = layer.presentation() {
            offset = key == "position.x" ? shown.position.x - layer.position.x : shown.bounds.width - layer.bounds.width
        }
        guard offset != 0 else { layer.removeAnimation(forKey: name); return }
        let move = CABasicAnimation(keyPath: key)
        move.isAdditive = true
        move.fromValue = offset
        move.toValue = 0
        move.duration = KoreTokensGen.Motion.fade
        move.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(move, forKey: name)
    }
}
