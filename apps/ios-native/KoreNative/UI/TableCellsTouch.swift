import UIKit

extension NoteTextView {
    /// The place in the text of what is drawn at `point` in a table row whose
    /// words wrap; nil anywhere else.
    func placeInCells(at point: CGPoint) -> UITextPosition? {
        guard let manager = textLayoutManager else { return nil }
        let inText = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        guard let fragment = manager.textLayoutFragment(for: inText) as? MarkerFragment, let cells = fragment.card?.cells, let origin = fragment.cellsOrigin else { return nil }
        let frame = fragment.layoutFragmentFrame
        guard inText.y >= frame.minY, inText.y < frame.maxY,
              let offset = cells.offset(at: CGPoint(x: inText.x - frame.minX - origin.x, y: inText.y - frame.minY - origin.y)) else { return nil }
        return position(from: beginningOfDocument, offset: manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location) + offset)
    }

    /// `rects` with the table rows whose words wrap: words inside one row
    /// where they are drawn, a longer selection over each row it reaches whole.
    /// TextKit only knows the folded line under them.
    func overCells(_ rects: [UITextSelectionRect], for range: UITextRange) -> [UITextSelectionRect] {
        let start = offset(from: beginningOfDocument, to: range.start)
        let selected = NSRange(location: start, length: offset(from: range.start, to: range.end))
        var rows: [Int] = []
        textStorage.enumerateAttribute(.koreCard, in: selected) { value, run, _ in
            if (value as? CardPart)?.cells != nil { rows.append(run.location) }
        }
        guard !rows.isEmpty, let manager = textLayoutManager else { return rects }
        let text = textStorage.string as NSString
        var rects = rects
        // The folded lines, down the page as the rows are.
        var folded = rects.indices.filter { rects[$0].rect.height < 1 }.sorted { rects[$0].rect.midY < rects[$1].rect.midY }[...]
        for row in rows {
            let paragraph = text.paragraphRange(for: NSRange(location: row, length: 0))
            guard let place = manager.location(manager.documentRange.location, offsetBy: paragraph.location),
                  let fragment = manager.textLayoutFragment(for: place) as? MarkerFragment, let cells = fragment.card?.cells, let origin = fragment.cellsOrigin else { continue }
            let corner = CGPoint(x: fragment.layoutFragmentFrame.minX + textContainerInset.left, y: fragment.layoutFragmentFrame.minY + textContainerInset.top)
            if NSMaxRange(selected) < NSMaxRange(paragraph), selected.location >= paragraph.location {
                let words = cells.rects(of: NSRange(location: selected.location - paragraph.location, length: selected.length))
                    .map { $0.offsetBy(dx: corner.x + origin.x, dy: corner.y + origin.y) }
                // An end scrolled off the page has no handle there.
                let last = selected.length - 1, start = selected.location - paragraph.location
                let isStartShown = cells.scroll == nil || !cells.rects(of: NSRange(location: start, length: 1)).isEmpty
                let isEndShown = cells.scroll == nil || !cells.rects(of: NSRange(location: start + last, length: 1)).isEmpty
                if words.isEmpty { return cells.scroll == nil ? rects : [] }
                return words.enumerated().map { DrawnSelectionRect($1, isFirst: $0 == 0 && isStartShown, isLast: $0 == words.count - 1 && isEndShown) }
            }
            guard let grid = fragment.gridFrame?.offsetBy(dx: corner.x, dy: corner.y) else { continue }
            folded = folded.drop { rects[$0].rect.midY <= grid.minY }
            if let own = folded.first, rects[own].rect.midY < grid.maxY {
                rects[own] = MovedSelectionRect(rects[own], frame: grid)
            } else {
                rects.append(DrawnSelectionRect(grid))
            }
        }
        return rects
    }
}

/// A stretch of a selection drawn where TextKit has no line of its own.
final class DrawnSelectionRect: UITextSelectionRect {
    private let frame: CGRect
    private let isFirst: Bool
    private let isLast: Bool

    init(_ frame: CGRect, isFirst: Bool = false, isLast: Bool = false) {
        self.frame = frame
        self.isFirst = isFirst
        self.isLast = isLast
        super.init()
    }

    override var rect: CGRect { frame }
    override var writingDirection: NSWritingDirection { .natural }
    override var containsStart: Bool { isFirst }
    override var containsEnd: Bool { isLast }
    override var isVertical: Bool { false }
}
