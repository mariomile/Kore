import AppKit

/// The tables of a note that are wider than its column: their rows laid over
/// the text (`TableStage`). Two fingers across the trackpad move one
/// (`TableWheel`), and so does its bar.
@MainActor
final class MacWideTables {
    private weak var view: MacNoteTextView?
    let stage: TableStage

    init(_ view: MacNoteTextView) {
        self.view = view
        let look = TableStage.Look(grid: MacTokens.borderNS, band: MacTokens.ns(.surfaceHover), radius: MacTokens.radiusMd,
                                   bar: MacTokens.ns(.text).withAlphaComponent(0.35), barHeight: 6, barDrop: -1, barReach: 8)
        stage = TableStage(over: view, look: look) { [weak view] in
            guard let view else { return }
            // What is selected, the caret and what is laid at a cell's words move with them.
            if view.selectsCells { view.needsDisplay = true }
            view.followCaretSoon()
            view.placeEmbedsSoon(updateTitle: false)
        }
        TableWheel.install()
    }

    /// After every layout pass and scroll: the rows on screen, where the text keeps their room.
    func place(_ rows: [NSRange]) {
        guard let view, let layout = view.textLayoutManager, let content = layout.textContentManager else { return }
        let origin = view.textContainerOrigin
        let placed = rows.compactMap { row -> TableStage.Row? in
            guard let styled = view.tableRow(at: row.location), let scroll = styled.scroll,
                  let start = content.location(content.documentRange.location, offsetBy: row.location),
                  let fragment = layout.textLayoutFragment(for: start) as? MacMarkerFragment else { return nil }
            let slice = fragment.tableSlice(styled).offsetBy(dx: origin.x, dy: origin.y)
            return TableStage.Row(styled: styled.cells ?? styled, scroll: scroll, cells: styled.cells, isFirst: styled.first, isLast: styled.last, frame: slice,
                                  cellsTop: origin.y + fragment.layoutFragmentFrame.minY + (fragment.cellsOrigin?.y ?? 0) - slice.minY) { styled.cells?.lent(to: fragment) ?? [] }
        }
        let shown = view.visibleRect
        stage.place(placed, shown: shown.minY...max(shown.minY, shown.maxY))
    }
}

extension MacNoteTextView {
    /// The table row at `location`, as it is styled: nothing is laid out to answer.
    func tableRow(at location: Int) -> MacTableRow? {
        textStorage.flatMap { MacMarkdownStyler.tableRow(at: location, in: $0) }
    }

    /// Moves a table wider than the column so that the cell at `place` of the text shows.
    func revealCell(at place: Int, isCaret: Bool) {
        guard let text = textStorage?.mutableString, place <= text.length else { return }
        let row = text.lineRange(for: NSRange(location: place, length: 0))
        guard let styled = tableRow(at: row.location), let scroll = styled.scroll else { return }
        scroll.reveal(EditorSyntax.column(at: place, in: text), isCaret: isCaret)
        if isCaret, let cells = styled.cells { scroll.show(cells.caret(at: place - row.location).minX) }
    }

    /// The table wider than the column under `point`.
    func wideTable(at point: NSPoint) -> TableScroll? {
        guard wideTables != nil, let content = textLayoutManager?.textContentManager,
              let row = fragment(at: CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)) as? MacMarkerFragment,
              let styled = tableRow(at: content.offset(from: content.documentRange.location, to: row.rangeInElement.location)),
              let scroll = styled.scroll, scroll.farthest > 0.5,
              row.tableSlice(styled).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y).contains(point) else { return nil }
        return scroll
    }

    /// The wide tables on screen, made with the first one the note shows.
    func placeWideTables() {
        guard let shown = embedRange, let storage = textStorage else { return }
        var rows: [NSRange] = []
        storage.enumerateAttribute(.macTable, in: shown) { value, run, _ in
            if (value as? MacTableRow)?.scroll != nil { rows.append(run) }
        }
        guard !rows.isEmpty || wideTables != nil else { return }
        let tables = wideTables ?? MacWideTables(self)
        wideTables = tables
        tables.place(rows)
    }
}

/// Two fingers across a wide table move it, and nothing else, until they
/// lift and it comes to rest. Heard before the page hears it: a text view that
/// takes scrolls itself loses the system's own way of scrolling the page.
@MainActor
enum TableWheel {
    private static var monitor: Any?
    /// The table this gesture moves.
    private static weak var held: TableScroll?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated { takes(event) } ? nil : event
        }
    }

    /// Whether `event` moved a table; the page has it otherwise.
    static func takes(_ event: NSEvent) -> Bool {
        // A mouse's wheel has no gesture: each turn finds its own table.
        let isWheel = event.phase.isEmpty && event.momentumPhase.isEmpty
        if event.phase == .began || event.phase == .mayBegin || isWheel { held = nil }
        if event.phase == .began || isWheel, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) { held = table(under: event) }
        guard let held else { return false }
        let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.scrollingDeltaX * 16
        held.move(to: min(max(0, held.offset - step), held.farthest))
        return true
    }

    private static func table(under event: NSEvent) -> TableScroll? {
        guard let window = event.window else { return nil }
        return table(at: event.locationInWindow, in: window)
    }

    /// The wide table at `point` (the window's), when nothing lies over it.
    static func table(at point: NSPoint, in window: NSWindow) -> TableScroll? {
        guard let content = window.contentView else { return nil }
        var node = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
        while let view = node, !(view is MacNoteTextView) { node = view.superview }
        guard let note = node as? MacNoteTextView else { return nil }
        return note.wideTable(at: note.convert(point, from: nil))
    }
}
