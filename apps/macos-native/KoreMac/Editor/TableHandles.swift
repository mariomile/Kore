import AppKit

/// A table changed by hand. Over the one under the pointer stand a handle for
/// its column and one for its row (a click opens what can be done, a drag
/// moves it), a mark that sorts by the column, a bar past the last column and
/// one under the last row that add another, and a corner to pull the table to
/// size. What they do to the text is TableVerbs'.
@MainActor
final class TableHandles {
    /// The table as it is laid out now, in the text view.
    private struct Shape {
        /// The start of its header.
        let place: Int
        /// Of each row as it is written, 0 the header and 1 its dashes; nil off screen.
        let rows: [NSRect?]
        /// The columns' edges, as the table is scrolled.
        let edges: [CGFloat]
        /// The side each column's words hang from.
        let sides: [EditorSyntax.ColumnSide]
        /// What the page shows of it.
        let frame: NSRect
        /// Its right end is in sight, and its foot.
        let hasEnd: Bool
        let hasFoot: Bool
        let text: String

        var columns: Int { edges.count - 1 }
        var body: Range<Int> { TableText.firstBodyRow..<max(TableText.firstBodyRow, rows.count) }

        func column(at x: CGFloat) -> Int { (0..<columns).last { edges[$0] <= x } ?? 0 }
        func row(at y: CGFloat) -> Int? {
            rows.indices.last { row in rows[row].map { $0.height > 1 && $0.minY <= y } ?? false } ?? rows.indices.first { rows[$0].map { $0.height > 1 } ?? false }
        }
        func box(ofColumn column: Int) -> NSRect {
            let left = max(frame.minX, edges[column]), right = min(frame.maxX, edges[column + 1])
            return NSRect(x: left, y: frame.minY, width: max(0, right - left), height: frame.height)
        }
        /// Past its edges, where its own handles stand.
        var reach: NSRect {
            let past = TableHandle.bar + MacTokens.space1 + 2
            return NSRect(x: frame.minX - TableHandle.bar, y: frame.minY - TableHandle.bar, width: frame.width + TableHandle.bar + past, height: frame.height + TableHandle.bar + past)
        }
    }

    private weak var view: MacNoteTextView?
    private var shape: Shape?
    private let column = TableHandle(.column), row = TableHandle(.row), sort = TableHandle(.sort)
    private let addColumn = TableHandle(.addColumn), addRow = TableHandle(.addRow), corner = TableHandle(.corner)
    private var all: [TableHandle] { [addColumn, addRow, column, row, sort, corner] }
    /// The table that was sorted, as it was left, and by what.
    private var order: (text: String, column: Int, isAscending: Bool)?
    /// A handle is pressed: they stay where they are.
    private var isBusy = false
    /// Around the row or the column a handle is about, while it is pressed.
    private let outline = TableOutline(frame: .zero)

    init(_ view: MacNoteTextView) {
        self.view = view
        outline.isHidden = true
        view.addSubview(outline)
        all.forEach(view.addSubview)
        corner.onPull = { [weak self] in self?.resize(from: $0) }
        addColumn.label = "Add column"
        addColumn.onClick = { [weak self] in self?.add { table in table.addColumn(at: table.width); return (0, table.width - 1) } }
        addRow.label = "Add row"
        addRow.onClick = { [weak self] in self?.add { table in table.addRow(at: table.count); return (table.count - 1, 0) } }
    }

    /// Those in sight, for the pointer and VoiceOver.
    var views: [NSView] { all.filter { !$0.isHidden } }

    func holds(_ hit: NSView?) -> Bool { all.contains { $0 === hit } }

    // MARK: Where they stand

    /// The pointer is at `point`: the table there, or the one it just left by
    /// a step, has its handles by the cell nearest to it.
    func point(at point: NSPoint) {
        guard !isBusy, let view else { return }
        if shape?.reach.contains(point) != true {
            shape = view.tablePlace(at: point).flatMap(self.shape(at:))
        }
        place(at: point)
    }

    /// The text was laid out again: they follow their table.
    func follow() {
        guard !isBusy, let shape, let view, let window = view.window else { return }
        self.shape = self.shape(at: shape.place)
        place(at: view.convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    func hide() {
        guard !isBusy else { return }
        shape = nil
        all.forEach { $0.isHidden = true }
    }

    private func shape(at place: Int) -> Shape? {
        guard let view, let layout = view.textLayoutManager, let content = layout.textContentManager, let shown = view.embedRange,
              case let text = view.string as NSString, view.session?.tableCell(at: place) != nil,
              let found = EditorSyntax.table(text, BlockModel.line(at: place, in: text)), let header = view.tableRow(at: found.block.location), header.columns.count > 1 else { return nil }
        // An edit leaves the lines under it without a place until the next frame.
        let inSight = NSIntersectionRange(found.block, shown)
        if let start = content.location(content.documentRange.location, offsetBy: inSight.location), let end = content.location(start, offsetBy: inSight.length),
           let range = NSTextRange(location: start, end: end) { layout.ensureLayout(for: range) }
        let origin = view.textContainerOrigin
        let rows = found.rows.map { row -> NSRect? in
            guard NSIntersectionRange(row, shown).length > 0, let styled = view.tableRow(at: row.location),
                  let start = content.location(content.documentRange.location, offsetBy: row.location),
                  let fragment = layout.textLayoutFragment(for: start) as? MacMarkerFragment else { return nil }
            return fragment.tableSlice(styled).offsetBy(dx: origin.x, dy: origin.y)
        }
        let laid = rows.compactMap { $0 }
        guard let first = laid.first else { return nil }
        let frame = laid.reduce(first, NSUnionRect), offset = header.scroll?.offset ?? 0
        let sides = EditorSyntax.sides(Array(text.substring(with: found.rows[1]).utf16))
        return Shape(place: found.block.location, rows: rows, edges: header.columns.map { frame.minX + $0 - offset }, sides: sides, frame: frame,
                     hasEnd: header.scroll.map { $0.offset >= $0.farthest - 1 } ?? true, hasFoot: rows.last.flatMap { $0 } != nil, text: text.substring(with: found.block))
    }

    private func place(at point: NSPoint) {
        guard let shape, shape.reach.contains(point), let view, let hovered = shape.row(at: point.y) else { return hide() }
        let (frame, at) = (shape.frame, shape.column(at: point.x)), box = shape.box(ofColumn: at)
        let header = shape.rows[0], grip = TableHandle.grip, bar = TableHandle.bar
        set(column, header.flatMap { box.width > grip.width ? NSRect(x: (box.midX - grip.width / 2).rounded(), y: ($0.minY - grip.height / 2).rounded(), width: grip.width, height: grip.height) : nil })
        let named = view.session?.tableCell(at: shape.place)?.table.words(row: 0, column: at) ?? ""
        column.label = "Column \(named.isEmpty ? String(at + 1) : named)"
        column.onClick = { [weak self] in self?.openMenu(ofColumn: at) }
        column.onPull = { [weak self] in self?.move(column: at, from: $0) }
        let line = shape.body.contains(hovered) ? shape.rows[hovered] : nil
        set(row, line.map { NSRect(x: (frame.minX - grip.height / 2).rounded(), y: ($0.midY - min(grip.width, $0.height - 4) / 2).rounded(), width: grip.height, height: min(grip.width, $0.height - 4)) })
        row.label = "Row \(hovered - TableText.firstBodyRow + 1)"
        row.onClick = { [weak self] in self?.openMenu(ofRow: hovered) }
        row.onPull = { [weak self] in self?.move(row: hovered, from: $0) }
        // At the end the header's words leave free.
        let mark = TableHandle.mark, isWide = box.width > 2 * mark + 2 * MacTokens.space1
        let end = shape.sides.indices.contains(at) && shape.sides[at] == .trailing ? box.minX + MacTokens.space1 : box.maxX - mark - MacTokens.space1
        set(sort, header.flatMap { shape.body.count > 1 && isWide ? NSRect(x: end.rounded(), y: ($0.midY - mark / 2).rounded(), width: mark, height: mark) : nil })
        sort.isAscending = order.flatMap { $0.column == at && $0.text == shape.text ? $0.isAscending : nil }
        sort.label = sort.isAscending == true ? "Sort descending" : "Sort ascending"
        sort.onClick = { [weak self] in self?.sort(by: at) }
        // Past its edge, or inside it where the page has no room.
        let room = view.bounds.width - frame.maxX, beside = room >= bar + 2 * MacTokens.space1 ? frame.maxX + MacTokens.space1 : frame.maxX - bar - 2
        let clear = TableHandle.dot
        set(addColumn, shape.hasEnd && at == shape.columns - 1 && frame.height > 2 * clear ? NSRect(x: beside, y: frame.minY, width: bar, height: frame.height - (shape.hasFoot ? clear : 0)) : nil)
        let isLast = shape.hasFoot && (hovered == shape.rows.count - 1 || shape.body.isEmpty)
        set(addRow, isLast ? NSRect(x: frame.minX, y: frame.maxY + MacTokens.space1, width: frame.width - clear, height: bar) : nil)
        set(corner, shape.hasEnd && shape.hasFoot ? dot(at: NSPoint(x: frame.maxX, y: frame.maxY)) : nil)
        corner.label = "Table size, \(shape.columns) columns, \(shape.body.count) rows"
    }

    private func dot(at center: NSPoint) -> NSRect {
        let size = 2 * TableHandle.dot
        return NSRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
    }

    private func set(_ handle: TableHandle, _ frame: NSRect?) {
        guard let frame else { return handle.isHidden = true }
        if handle.frame != frame { handle.frame = frame }
        guard handle.isHidden else { return }
        handle.isHidden = false
        handle.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = KoreTokensGen.Motion.fade
            handle.animator().alphaValue = 1
        }
    }

    /// The text on screen is laid out now, not with the next frame.
    private func settle() {
        guard let view, let place = shape?.place else { return }
        view.textLayoutManager?.textViewportLayoutController.layoutViewport()
        view.placeWideTables()
        shape = shape(at: place)
    }

    // MARK: Clicked

    private func openMenu(ofColumn at: Int) {
        guard let shape, let session = view?.session else { return }
        open(session.columnActions(at, ofTableAt: shape.place), under: column, around: shape.box(ofColumn: at))
    }

    private func openMenu(ofRow at: Int) {
        guard let shape, let session = view?.session, let box = shape.rows[at] else { return }
        open(session.rowActions(at, ofTableAt: shape.place), under: row, around: box)
    }

    private func open(_ actions: [MenuAction], under handle: TableHandle, around box: NSRect) {
        guard !actions.isEmpty else { return }
        isBusy = true
        (handle.isHeld, outline.frame, outline.isHidden) = (true, box, false)
        NSMenu(actions).popUp(positioning: nil, at: NSPoint(x: 0, y: handle.bounds.maxY + MacTokens.space1), in: handle)
        (handle.isHeld, outline.isHidden, isBusy) = (false, true, false)
        follow()
    }

    private func add(_ change: @escaping (inout TableText) -> (row: Int, column: Int)?) {
        guard let shape, let session = view?.session else { return }
        session.fromMenu { session.changeTable(at: shape.place, goes: true, change) }
        settle()
        follow()
    }

    /// A click puts the rows in order, another one the other way.
    private func sort(by column: Int) {
        guard let shape, let session = view?.session else { return }
        let isAscending = sort.isAscending != true, command = isAscending ? TableEdit.sortAscending : .sortDescending
        gliding(isRows: true) { command.change(&$0, row: 0, column: column) } write: {
            session.fromMenu { session.edit(command, at: shape.place, row: 0, column: column) }
        }
        order = self.shape.map { ($0.text, column, isAscending) }
        follow()
    }

    // MARK: Moved

    private func move(column: Int, from press: NSEvent) {
        guard let shape else { return }
        carry(self.column, shape.box(ofColumn: column), from: press, source: { $0.box(ofColumn: column) }, gap: { shape, point in
            (0...shape.columns).min { abs(shape.edges[$0] - point.x) < abs(shape.edges[$1] - point.x) }.map { ($0, NSRect(x: shape.edges[$0] - 1, y: shape.frame.minY, width: 2, height: shape.frame.height)) }
        }) { gap in
            let target = gap > column ? gap - 1 : gap
            guard target != column else { return }
            self.gliding(isRows: false) { $0.moveColumn(column, to: target); return (0, target) }
        }
    }

    private func move(row: Int, from press: NSEvent) {
        guard let shape, let box = shape.rows[row] else { return }
        carry(self.row, box, from: press, source: { $0.rows[row] }, gap: { shape, point in
            let gaps = shape.body.compactMap { row in shape.rows[row].map { (row, $0.minY) } } + (shape.rows.last.flatMap { $0 }.map { [(shape.rows.count, $0.maxY)] } ?? [])
            return gaps.min { abs($0.1 - point.y) < abs($1.1 - point.y) }.map { ($0.0, NSRect(x: shape.frame.minX, y: $0.1 - 1, width: shape.frame.width, height: 2)) }
        }) { gap in
            let target = gap > row ? gap - 1 : gap
            guard target != row else { return }
            self.gliding(isRows: true) { $0.moveRow(row, to: target); return (target, 0) }
        }
    }

    /// Carries a picture of `box` along with the pointer, its `source` faint
    /// and a line at the `gap` it would go in, and leaves it to `land` there;
    /// Esc calls it off.
    private func carry(_ handle: TableHandle, _ box: NSRect, from press: NSEvent, source: (Shape) -> NSRect?, gap: (Shape, NSPoint) -> (Int, NSRect)?, land: (Int) -> Void) {
        guard let view, let window = view.window, let start = shape else { return }
        // Off the page before it is pictured, or the marks go along with the cells.
        all.forEach { $0.isHidden = true }
        let picture = view.picture(of: box)
        // The page holds itself to be as tall as what it was last drawn for.
        settle()
        handle.isHidden = false
        guard let picture else { return }
        let isColumn = handle === column, pressed = view.convert(press.locationInWindow, from: nil), grip = handle.frame
        let left = LeftCells(frame: box), lifted = LiftedCells(picture, frame: box), line = BlockDropLine(frame: .zero)
        [left, lifted, line, handle].forEach(view.addSubview)
        isBusy = true
        var landing: Int?
        loop: while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown]) {
            switch next.type {
            case .leftMouseUp: break loop
            case .keyDown:
                guard next.keyCode == 53 else { continue }
                landing = nil
                break loop
            default: break
            }
            view.autoscrollDrag(next)
            let point = view.convert(next.locationInWindow, from: nil)
            if isColumn { slide(under: point) }
            shape = shape(at: start.place)
            guard let shape, let found = gap(shape, point) else { continue }
            let by = isColumn ? NSPoint(x: point.x - pressed.x, y: 0) : NSPoint(x: 0, y: point.y - pressed.y)
            lifted.frame = box.offsetBy(dx: by.x, dy: by.y)
            handle.frame = grip.offsetBy(dx: by.x, dy: by.y)
            left.frame = source(shape) ?? .zero
            line.frame = found.1
            if landing != found.0 { MacAppearance.knock(.alignment) }
            landing = found.0
        }
        [left, lifted, line].forEach { $0.removeFromSuperview() }
        isBusy = false
        if let landing { land(landing) }
        follow()
    }

    /// A table wider than the page goes on under a column held at its edge.
    private func slide(under point: NSPoint) {
        guard let view, let shape, let scroll = view.tableRow(at: shape.place)?.scroll else { return }
        let step: CGFloat = point.x > shape.frame.maxX - MacTokens.space6 ? MacTokens.space3 : point.x < shape.frame.minX + MacTokens.space6 ? -MacTokens.space3 : 0
        if step != 0 { scroll.move(to: min(max(0, scroll.offset + step), scroll.farthest)) }
    }

    /// Writes `change`, and shows the rows (or the columns) going from where
    /// they stood to where they are. `write` is how, when not by itself.
    private func gliding(isRows: Bool, _ change: @escaping (inout TableText) -> (row: Int, column: Int)?, write: (() -> Void)? = nil) {
        guard let view, let session = view.session, let old = shape, var table = session.tableCell(at: old.place)?.table, change(&table) != nil else { return }
        if let write { write() } else { session.fromMenu { session.changeTable(at: old.place, change) } }
        settle()
        guard !MacTokens.reduceMotion, let new = shape, new.text != old.text else { return }
        row.isHidden = true
        let places = { (shape: Shape) in isRows ? shape.body.map { shape.rows[$0] } : (0..<shape.columns).map { shape.box(ofColumn: $0) } }
        let (before, after) = (places(old), places(new))
        var moves: [(picture: NSImage, frame: NSRect, from: NSRect)] = []
        for (at, from) in before.enumerated() {
            let now = isRows ? table.place(ofOld: at + TableText.firstBodyRow, 0).map { $0.row - TableText.firstBodyRow } : table.place(ofOld: 0, at)?.column
            guard let from, let now, after.indices.contains(now), let frame = after[now], frame.width > 1, frame.height > 1, let picture = view.picture(of: frame) else { continue }
            moves.append((picture, frame, from))
        }
        if !moves.isEmpty { settle() }
        guard moves.contains(where: { $0.frame != $0.from }) else { return }
        view.addSubview(GlidingCells(moves, isRows: isRows))
    }

    // MARK: Pulled to size

    /// The corner follows the pointer: a row for each row's height it goes
    /// down, a column for each step it goes across. All of it is one Undo, and
    /// Esc takes it back.
    private func resize(from press: NSEvent) {
        guard let view, let session = view.session, let window = view.window, let start = shape else { return }
        let pressed = view.convert(press.locationInWindow, from: nil), undo = view.undoManager
        let rowStep = max(MacTokens.rowSingle, start.body.compactMap { start.rows[$0]?.height }.min() ?? 0), columnStep: CGFloat = 96
        let pill = TableSizePill(frame: .zero)
        view.addSubview(pill)
        isBusy = true
        [column, row, sort, addColumn, addRow].forEach { $0.isHidden = true }
        var asked = (columns: start.columns, rows: start.body.count), isOff = false
        let showSize = { (point: NSPoint) in
            guard let shape = self.shape else { return }
            self.corner.frame = self.dot(at: point)
            pill.show(columns: shape.columns, rows: shape.body.count, at: NSPoint(x: point.x + MacTokens.space3, y: point.y + MacTokens.space2))
        }
        corner.layer?.press(true, scale: 1.35, opacity: 0.99)
        showSize(pressed)
        view.breakUndoCoalescing()
        undo?.beginUndoGrouping()
        loop: while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown]) {
            switch next.type {
            case .leftMouseUp: break loop
            case .keyDown:
                guard next.keyCode == 53 else { continue }
                isOff = true
                break loop
            default: break
            }
            view.autoscrollDrag(next)
            let point = view.convert(next.locationInWindow, from: nil)
            let want = (columns: max(1, start.columns + Int(((point.x - pressed.x) / columnStep).rounded())), rows: max(1, start.body.count + Int(((point.y - pressed.y) / rowStep).rounded())))
            if want != asked {
                asked = want
                if session.changeTable(at: start.place, { $0.resize(to: want.columns, by: want.rows); return (0, 0) }) {
                    MacAppearance.knock(.alignment)
                    settle()
                }
            }
            showSize(point)
        }
        undo?.endUndoGrouping()
        if isOff, shape?.text != start.text { undo?.undo() }
        pill.removeFromSuperview()
        settle()
        isBusy = false
        let left = corner.frame
        corner.layer?.press(false, scale: 1.35, opacity: 0.99)
        follow()
        guard !corner.isHidden, !MacTokens.reduceMotion else { return }
        corner.layer?.settle("position.x", from: left.midX - corner.frame.midX, KoreTokensGen.Motion.snappy)
        corner.layer?.settle("position.y", from: left.midY - corner.frame.midY, KoreTokensGen.Motion.snappy)
    }
}

/// Around the cells a handle is about.
private final class TableOutline: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        MacTokens.ns(.accent).setStroke()
        let line = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: MacTokens.radiusMd, yRadius: MacTokens.radiusMd)
        line.lineWidth = 1.5
        line.stroke()
    }
}

/// Where a row or a column in the hand was, still there but faint.
private final class LeftCells: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        MacTokens.ns(.surface).withAlphaComponent(0.7).setFill()
        bounds.fill()
    }
}

/// A row or a column in the hand: its picture, off the page.
private final class LiftedCells: NSView {
    private let picture: NSImage

    init(_ picture: NSImage, frame: NSRect) {
        self.picture = picture
        super.init(frame: frame)
        wantsLayer = true
        shadow = NSShadow()
        layer?.masksToBounds = false
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: 4)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(roundedRect: bounds, xRadius: MacTokens.radiusMd, yRadius: MacTokens.radiusMd)
        MacTokens.ns(.surface).setFill()
        card.fill()
        card.addClip()
        picture.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 0.9, respectFlipped: true, hints: nil)
    }
}

/// Pictures of the cells that moved, on their way over the ones already in
/// their place; gone once they get there.
private final class GlidingCells: NSView {
    init(_ moves: [(picture: NSImage, frame: NSRect, from: NSRect)], isRows: Bool) {
        let box = moves.map(\.frame).reduce(moves[0].frame, NSUnionRect)
        super.init(frame: box)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.backgroundColor = MacTokens.ns(.surface).cgColor
        for (picture, frame, from) in moves {
            let cells = NSImageView(image: picture)
            cells.frame = frame.offsetBy(dx: -box.minX, dy: -box.minY)
            cells.imageScaling = .scaleAxesIndependently
            addSubview(cells)
            cells.wantsLayer = true
            let spring = KoreTokensGen.Motion.snappy
            if isRows { cells.layer?.settle("position.y", from: from.minY - frame.minY, spring) } else { cells.layer?.settle("position.x", from: from.minX - frame.minX, spring) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [weak self] in self?.removeFromSuperview() }
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateLayer() { layer?.backgroundColor = MacTokens.ns(.surface).cgColor }
}

extension MacNoteTextView {
    /// The start of the table under `point`; nil outside one.
    func tablePlace(at point: NSPoint) -> Int? {
        let local = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard let content = textLayoutManager?.textContentManager, let line = fragment(at: local) as? MacMarkerFragment,
              case let start = content.offset(from: content.documentRange.location, to: line.rangeInElement.location),
              let styled = tableRow(at: start), line.tableSlice(styled).insetBy(dx: -MacTokens.space1, dy: 0).contains(local) else { return nil }
        let text = string as NSString
        return EditorSyntax.table(text, BlockModel.line(at: start, in: text))?.block.location
    }

    /// The handles of the table under the pointer, made with the first one.
    func placeTableHandles(at point: NSPoint) {
        guard isEditable, !gripDragging, postWords == nil else { tableHandles?.hide(); return }
        guard tableHandles != nil || tablePlace(at: point) != nil else { return }
        let handles = tableHandles ?? TableHandles(self)
        tableHandles = handles
        handles.point(at: point)
    }
}
