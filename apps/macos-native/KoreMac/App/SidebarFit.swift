import CoreGraphics

/// The sidebar's two axes: every leading icon is centred 24 pt in, with its
/// label 40 pt in, and every control at the trailing end is centred 24 pt
/// from that edge. The strip keeps the leading axis, so nothing steps
/// sideways when the sidebar opens.
enum SidebarAxis {
    /// The rows' own inset from the column's edge.
    static let inset = MacTokens.space2

    /// The room beside a control `width` wide, inside the rows' inset, that puts its
    /// glyph on the axis: the glyph lines up, not its larger click target.
    static func glyphPad(_ width: CGFloat) -> CGFloat { inset - (width - MacTokens.sidebarIcon) / 2 }

    /// Where the title bar's first button starts in full screen, with no
    /// traffic lights before it: its glyph over the sidebar's icons.
    static let titleBarLead = inset + glyphPad(28)
}

/// How the sidebar's top row fits a width: the pages with no room for their
/// button move into a ••• at the row's end, so the row is never wider than
/// the column. The gap is fixed: the icons hold still while the edge is dragged.
enum NavFit {
    static let button: CGFloat = 32
    /// Seven pages fit the default column.
    static let gap: CGFloat = 2

    /// How many of `pages` keep a button of their own in `width`.
    static func shown(of pages: Int, in width: CGFloat) -> Int {
        let slots = max(1, Int((width + gap) / (button + gap)))
        return pages <= slots ? pages : slots - 1
    }
}

/// A drag of the edge between the sidebar and the page. The column follows
/// the pointer down to its narrowest useful width and holds there; pulled
/// well past that it closes to the strip, and the same drag can pull it back
/// out. The two thresholds differ, so a hand resting between them never
/// makes it flap.
struct SidebarDrag {
    static let narrowest: CGFloat = 200
    static let widest: CGFloat = 800
    static let closesUnder: CGFloat = 110
    static let opensOver: CGFloat = 134

    /// Where the edge was when the drag began.
    let start: CGFloat
    /// The widest the window lets the column be.
    let room: CGFloat
    private(set) var open: Bool

    init(start: CGFloat, open: Bool, room: CGFloat) {
        self.start = start
        self.open = open
        self.room = room
    }

    /// The column's width once the pointer has travelled `travel`; nil while closed.
    mutating func width(after travel: CGFloat) -> CGFloat? {
        let edge = start + travel
        open = open ? edge >= Self.closesUnder : edge > Self.opensOver
        guard open else { return nil }
        return max(Self.narrowest, min(edge.rounded(), room, Self.widest))
    }
}
