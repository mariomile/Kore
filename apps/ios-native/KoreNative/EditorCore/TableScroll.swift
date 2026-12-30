import Foundation

/// How far a table wider than the page is scrolled sideways: one for all its
/// rows, for as long as the note stays open. Nothing of it is written in the
/// note, and the text system never knows: the cells alone are drawn elsewhere.
final class TableScroll {
    /// Where the columns start and end, past the page's edge.
    private(set) var edges: [CGFloat] = [0]
    /// The page's room for the table.
    private(set) var width: CGFloat = 0
    /// How far the first column's edge is left of the page's.
    private(set) var offset: CGFloat = 0
    /// Told of each move, and of columns that moved.
    var onMove: (() -> Void)?

    var total: CGFloat { edges.last ?? 0 }
    var farthest: CGFloat { max(0, total - width) }

    func setColumns(_ edges: [CGFloat], width: CGFloat) {
        guard edges != self.edges || width != self.width else { return }
        (self.edges, self.width) = (edges, width)
        offset = min(max(0, offset), farthest)
        onMove?()
    }

    /// Past its ends too, while a finger pulls it there.
    func move(to offset: CGFloat) {
        guard offset != self.offset else { return }
        self.offset = offset
        onMove?()
    }

    /// The least move that shows `column` whole. A caret among a column's
    /// words that are partly in sight (`isCaret`) moves nothing.
    func reveal(_ column: Int, isCaret: Bool = false) {
        guard column >= 0, column + 1 < edges.count else { return }
        let left = edges[column], right = edges[column + 1]
        if isCaret, right > offset + 24, left < offset + width - 24 { return }
        let least = min(right - width, left)
        move(to: min(max(0, min(max(offset, least), left)), farthest))
    }

    /// The least move that shows a caret at `x` of the table, with a little
    /// room beside it.
    func show(_ x: CGFloat, room: CGFloat = 12) {
        move(to: min(max(0, min(max(offset, x + room - width), x - room)), farthest))
    }

    /// The part of `frame`, from the page's edge, that is on the page.
    func onPage(_ frame: CGRect) -> CGRect? {
        let left = max(0, frame.minX), right = min(width, frame.maxX)
        return right - left > 0.5 ? CGRect(x: left, y: frame.minY, width: right - left, height: frame.height) : nil
    }

    /// The scroll bar: its start and length in `room`.
    func bar(in room: CGFloat, least: CGFloat = 24) -> (start: CGFloat, length: CGFloat) {
        guard total > 0, farthest > 0 else { return (0, room) }
        let length = min(room, max(least, room * width / total))
        return (min(max(0, offset / farthest), 1) * (room - length), length)
    }
}

extension NSRange {
    /// The end of this selection that moved since it was `last`: its far one
    /// when both did, or none.
    func movedEnd(since last: NSRange?) -> Int {
        guard let last, location != last.location, NSMaxRange(self) == NSMaxRange(last) else { return NSMaxRange(self) }
        return location
    }
}
