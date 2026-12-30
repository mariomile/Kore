import UIKit

/// The tables of a note that are wider than its page: their rows laid over
/// the text (`TableStage`), and the finger that moves them sideways.
@MainActor
final class WideTables {
    private weak var view: NoteTextView?
    let stage: TableStage
    private let drag: TableDrag

    init(_ view: NoteTextView) {
        self.view = view
        let look = TableStage.Look(grid: Tokens.border, band: Tokens.surfaceHover, radius: Tokens.radiusMd, bar: Tokens.text.withAlphaComponent(0.35), barHeight: 4, barDrop: -7)
        stage = TableStage(over: view, look: look) { [weak view] in
            // What is selected moves with its words, and so does the caret.
            if let view, view.isFirstResponder { view.selectionDisplay.selectionChanged() }
        }
        drag = TableDrag(view)
    }

    /// After every layout pass: the rows on screen, where the text keeps their room.
    func place(_ rows: [NSRange]) {
        guard let view, let layout = view.textLayoutManager, let content = layout.textContentManager else { return }
        let scale = view.traitCollection.displayScale
        let snap = { (height: CGFloat) in (height * scale).rounded() / scale }
        let placed = rows.compactMap { row -> TableStage.Row? in
            guard let start = content.location(content.documentRange.location, offsetBy: row.location),
                  let fragment = layout.textLayoutFragment(for: start) as? MarkerFragment,
                  let card = fragment.card, let scroll = card.scroll, let grid = fragment.gridFrame else { return nil }
            let corner = CGPoint(x: fragment.layoutFragmentFrame.minX + view.textContainerInset.left, y: fragment.layoutFragmentFrame.minY + view.textContainerInset.top)
            let top = snap(corner.y + grid.minY), foot = snap(corner.y + grid.maxY)
            return TableStage.Row(styled: card.cells ?? card, scroll: scroll, cells: card.cells, isFirst: card.first, isLast: card.last,
                                  frame: CGRect(x: corner.x + grid.minX, y: top, width: scroll.width, height: foot - top),
                                  cellsTop: corner.y + (fragment.cellsOrigin?.y ?? 0) - top) { card.cells?.lent(to: fragment) ?? [] }
        }
        let top = view.contentOffset.y + view.adjustedContentInset.top
        stage.place(placed, shown: top...max(top, view.contentOffset.y + view.bounds.height - view.adjustedContentInset.bottom))
    }

    func stopDrag() { drag.stop() }
}

/// The drag that moves a wide table: a scroll view nobody sees gives it the
/// system's own feel (its speed, its slowing down, the pull at the ends).
/// Only its gesture is on the text; where it scrolls to is where the table goes.
private final class TableDrag: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private weak var note: NoteTextView?
    private var table: TableScroll?

    init(_ note: NoteTextView) {
        self.note = note
        super.init(frame: .zero)
        isHidden = true
        scrollsToTop = false
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        delegate = self
        note.addSubview(self)
        note.addGestureRecognizer(panGestureRecognizer)
        // The page scrolls once the drag has shown it is not sideways.
        note.panGestureRecognizer.require(toFail: panGestureRecognizer)
    }

    required init?(coder: NSCoder) { fatalError() }

    func stop() {
        guard let stopped = table else { return }
        table = nil
        // Not where it was pulled past its end.
        stopped.move(to: min(max(0, stopped.offset), stopped.farthest))
        setContentOffset(contentOffset, animated: false)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        table?.move(to: contentOffset.x)
    }

    /// A finger on a wide table stops it, and takes it from there.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gesture === panGestureRecognizer, let note else { return true }
        // The screen's edge is always the way back.
        guard touch.location(in: note.window).x > 24, let found = note.wideTable(at: touch.location(in: note)) else { return false }
        stop()
        bounds.size = CGSize(width: found.width, height: 1)
        contentSize = CGSize(width: found.total, height: 1)
        contentOffset = CGPoint(x: min(max(0, found.offset), found.farthest), y: 0)
        table = found
        return true
    }

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === panGestureRecognizer, let note else { return super.gestureRecognizerShouldBegin(gesture) }
        let speed = panGestureRecognizer.velocity(in: note)
        return table != nil && abs(speed.x) > abs(speed.y)
    }

    /// What scrolls around the note, as the pages of the days, waits for it.
    /// Not the swipe back: that one asks where the finger landed, and every
    /// drag of the page already waits for it.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard gesture === panGestureRecognizer, let note, other is UIPanGestureRecognizer,
              let host = other.view as? UIScrollView, host !== note else { return false }
        return note.isDescendant(of: host)
    }
}

extension NoteTextView {
    /// The table wider than the page under `point`.
    func wideTable(at point: CGPoint) -> TableScroll? {
        guard wideTables != nil, let manager = textLayoutManager else { return nil }
        let inText = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        guard let row = manager.textLayoutFragment(for: inText) as? MarkerFragment, let scroll = row.card?.scroll, scroll.farthest > 0.5,
              let grid = row.gridFrame?.offsetBy(dx: row.layoutFragmentFrame.minX, dy: row.layoutFragmentFrame.minY), grid.contains(inText) else { return nil }
        return scroll
    }

    /// Moves a table wider than the page so that the cell at `place` of the text shows.
    func revealCell(at place: Int, isCaret: Bool) {
        let text = textStorage.string as NSString
        guard place <= text.length else { return }
        let row = text.lineRange(for: NSRange(location: place, length: 0))
        guard let card = MarkdownStyler.tableRow(at: row.location, in: textStorage), let scroll = card.scroll else { return }
        wideTables?.stopDrag()
        scroll.reveal(EditorSyntax.column(at: place, in: text), isCaret: isCaret)
        if isCaret, let cells = card.cells { scroll.show(cells.caret(at: place - row.location).minX) }
    }

    /// The wide tables on screen, made with the first one the note shows.
    func placeWideTables() {
        guard let shown = textOnScreen(around: 0) else { return }
        var rows: [NSRange] = []
        textStorage.enumerateAttribute(.koreCard, in: shown) { value, run, _ in
            if (value as? CardPart)?.scroll != nil { rows.append(run) }
        }
        guard !rows.isEmpty || wideTables != nil else { return }
        let tables = wideTables ?? WideTables(self)
        wideTables = tables
        tables.place(rows)
    }
}
