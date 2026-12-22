import CoreGraphics

/// How the sidebar's top row fits a width: its buttons first close the gaps
/// between them, then the last ones move into a ••• at the row's end. It is
/// never wider than the column, whatever pages the person shows.
struct NavFit: Equatable {
    static let button: CGFloat = 32
    static let gap: CGFloat = 4

    /// How many pages keep their own button.
    let shown: Int
    let gap: CGFloat

    init(pages: Int, width: CGFloat) {
        let slots = max(1, Int(width / Self.button))
        shown = pages <= slots ? pages : slots - 1
        let buttons = min(pages, slots)
        let spare = (width - CGFloat(buttons) * Self.button) / CGFloat(max(1, buttons - 1))
        // Half points, so the icons stay on the pixel grid as the column moves.
        gap = min(Self.gap, max(0, (spare * 2).rounded(.down) / 2))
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
