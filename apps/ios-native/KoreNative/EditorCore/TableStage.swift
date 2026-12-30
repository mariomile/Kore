#if canImport(UIKit)
import UIKit
typealias HostView = UIView
typealias HostColor = UIColor
#else
import AppKit
typealias HostView = NSView
typealias HostColor = NSColor
#endif

/// The tables wider than the page that are in sight, laid over the room their
/// rows keep in the text. A scroll only moves what is drawn already, so it
/// costs the same however long the words are: redrawing the text of fifteen
/// rows would not fit in a frame.
@MainActor
final class TableStage {
    /// What a table wears on this app.
    struct Look {
        /// The lines around every cell (`TableGrid`).
        let grid: HostColor
        /// The header's ground.
        var band: HostColor?
        /// How round the table's corners are.
        let radius: CGFloat
        let bar: HostColor
        let barHeight: CGFloat
        /// From the table's foot down to the top of its scroll bar.
        let barDrop: CGFloat
        /// How far around the bar a press takes it; nil where a finger moves the table itself.
        var barReach: CGFloat?
    }

    /// A row in sight, as the text is styled now.
    struct Row {
        /// What the styler gave the row: another one means it was styled again.
        let styled: NSObject
        let scroll: TableScroll
        /// Nil for the row of dashes while it is written, across the page.
        let cells: TableCells?
        let isFirst: Bool
        let isLast: Bool
        /// Its slice of the table, in the text view.
        let frame: CGRect
        /// From the slice's top to its words.
        let cellsTop: CGFloat
        /// What the page lays over its words for now, asked when it is first drawn.
        let lent: () -> [TableCells.Lent]
    }

    private weak var host: TextHost?
    private let look: Look
    /// Holds the rows, in one place among what else is laid over the page.
    let room = StillView(frame: .zero)
    private var rows: [ObjectIdentifier: TableRowView] = [:]
    private var bars: [ObjectIdentifier: TableBar] = [:]
    /// Told when a table moved sideways.
    private let onMove: () -> Void

    init(over host: TextHost, look: Look, onMove: @escaping () -> Void) {
        (self.host, self.look, self.onMove) = (host, look, onMove)
        #if canImport(UIKit)
        host.addSubview(room)
        #else
        // Under Focus mode's veil and the bars.
        host.addSubview(room, positioned: .below, relativeTo: nil)
        #endif
    }

    /// Lays the rows in sight where the text keeps their room, `shown` being
    /// what the screen shows of the page's height.
    func place(_ placed: [Row], shown: ClosedRange<CGFloat>) {
        guard let host, !placed.isEmpty || !rows.isEmpty else { return }
        room.frame = CGRect(x: 0, y: 0, width: host.bounds.width, height: shown.upperBound)
        var left = rows
        for row in placed {
            let id = ObjectIdentifier(row.styled)
            let view = left.removeValue(forKey: id) ?? TableRowView(row, look: look, host: host)
            if view.superview == nil {
                room.addSubview(view)
                rows[id] = view
            }
            view.place(row)
        }
        for (id, view) in left {
            view.removeFromSuperview()
            rows[id] = nil
        }
        placeBars(placed, shown, in: host)
    }

    /// The row's own paragraph was drawn again: so are its words, with what
    /// the page lays over them now.
    func redraw(_ styled: NSObject, lent: [TableCells.Lent]) {
        guard let row = rows[ObjectIdentifier(styled)] else { return }
        // Asked for in the middle of a drawing pass, which would not see it.
        DispatchQueue.main.async { row.redraw(lent: lent) }
    }

    #if !canImport(UIKit)
    /// `picture` of the page, with its tables as they are scrolled.
    func posing<Picture>(for picture: () -> Picture) -> Picture {
        rows.values.forEach { $0.isPosing = true }
        defer { rows.values.forEach { $0.isPosing = false } }
        return picture()
    }
    #endif

    // MARK: The bars

    /// The bars that take presses now.
    var pressable: [HostView] { look.barReach == nil ? [] : bars.values.filter { !$0.isHidden } }

    /// Shows the bar of a table for a moment.
    func showBar(of scroll: TableScroll) { bars[ObjectIdentifier(scroll)]?.show() }

    private func placeBars(_ placed: [Row], _ shown: ClosedRange<CGFloat>, in host: HostView) {
        var left = bars
        for (id, own) in Dictionary(grouping: placed, by: { ObjectIdentifier($0.scroll) }) {
            guard let first = own.first, let last = own.last else { continue }
            let bar = left.removeValue(forKey: id) ?? TableBar(first.scroll, look: look)
            // Under the table, or at the screen's foot while the table goes on past it.
            let foot = last.isLast ? last.frame.maxY + look.barDrop : .infinity
            bar.corner = CGPoint(x: first.frame.minX + 4, y: min(foot, shown.upperBound - look.barHeight - 4))
            bar.place()
            guard bar.superview == nil else { continue }
            host.addSubview(bar)
            bars[id] = bar
            first.scroll.onMove = { [weak self] in MainActor.assumeIsolated { self?.moved(id) } }
            bar.show()
        }
        for (id, bar) in left {
            bar.scroll.onMove = nil
            bar.removeFromSuperview()
            bars[id] = nil
        }
    }

    private func moved(_ id: ObjectIdentifier) {
        for row in rows.values where ObjectIdentifier(row.scroll) == id { row.follow() }
        bars[id]?.place()
        bars[id]?.show()
        onMove()
    }
}

/// A part of the page that is only looked at: touches go to the text under it.
class StillView: HostView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        #if canImport(UIKit)
        isUserInteractionEnabled = false
        #else
        wantsLayer = true
        setAccessibilityElement(false)
        #endif
    }

    required init?(coder: NSCoder) { fatalError() }

    #if canImport(UIKit)
    fileprivate func lay(_ part: StillView) { addSubview(part) }
    fileprivate func leave() { removeFromSuperview() }
    #else
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    fileprivate func lay(_ part: StillLayer) {
        layer?.addSublayer(part)
        part.paint(for: self)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        paint()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        paint()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }

    private func paint() { layer?.sublayers?.forEach { ($0 as? StillLayer)?.paint(for: self) } }
    #endif
}

#if canImport(UIKit)
/// What is laid in a row or a bar, and moves there.
private typealias StillPart = StillView
#else
/// What is laid in a row or a bar, and moves there. A layer and no view:
/// AppKit goes through every view that moves, 4 ms for a screen of rows, and
/// leaves blank those that come into sight by their layer alone.
private class StillLayer: CALayer {
    init(frame: CGRect) {
        super.init()
        self.frame = frame
    }

    /// Core Animation's own copy, of what shows and no more.
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// It is where it is put, at once.
    override func action(forKey event: String) -> CAAction? { nil }

    func lay(_ part: StillLayer) { addSublayer(part) }
    func leave() { removeFromSuperlayer() }

    /// Paints it, and what is laid in it, for the screen and the look of `view`.
    func paint(for view: NSView) { sublayers?.forEach { ($0 as? StillLayer)?.paint(for: view) } }
}

private typealias StillPart = StillLayer
#endif

/// One tone, light or dark as the page is.
private final class Tone: StillPart {
    #if canImport(UIKit)
    init(_ tone: HostColor, radius: CGFloat = 0) {
        super.init(frame: .zero)
        backgroundColor = tone
        layer.cornerRadius = radius
    }
    #else
    private var tone: HostColor?

    init(_ tone: HostColor, radius: CGFloat = 0) {
        self.tone = tone
        super.init(frame: .zero)
        cornerRadius = radius
    }

    override init(layer: Any) { super.init(layer: layer) }

    override func paint(for view: NSView) {
        view.effectiveAppearance.performAsCurrentDrawingAppearance { backgroundColor = tone?.cgColor }
    }
    #endif

    required init?(coder: NSCoder) { fatalError() }
}

/// The table's outline, light or dark as the page is.
private final class Outline: StillPart {
    #if canImport(UIKit)
    private let tone: HostColor

    init(_ tone: HostColor, radius: CGFloat) {
        self.tone = tone
        super.init(frame: .zero)
        (layer.cornerRadius, layer.borderWidth) = (radius, TableGrid.line)
        // A layer takes the colour of the moment, not one that follows the look.
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Outline, _) in view.paint() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        paint()
    }

    private func paint() { layer.borderColor = tone.resolvedColor(with: traitCollection).cgColor }
    #else
    private var tone: HostColor?

    init(_ tone: HostColor, radius: CGFloat) {
        self.tone = tone
        super.init(frame: .zero)
        (cornerRadius, borderWidth) = (radius, TableGrid.line)
    }

    override init(layer: Any) { super.init(layer: layer) }

    override func paint(for view: NSView) {
        view.effectiveAppearance.performAsCurrentDrawingAppearance { borderColor = tone?.cgColor }
    }
    #endif

    required init?(coder: NSCoder) { fatalError() }
}

/// One row, cut at the page's edges, with its cells and lines on a strip that
/// is as wide as the table.
private final class TableRowView: StillView {
    let scroll: TableScroll
    /// Kept while the view stands for it, so no other row takes its place in memory.
    private let styled: NSObject
    private let cells: TableCells?
    /// The columns its cells were set in: the table's may have moved since.
    private let edges: [CGFloat]
    private let strip = StillPart(frame: .zero)
    private var drawn: [Int: TableCellPart] = [:]
    private var lent: [TableCells.Lent]
    private var cellsTop: CGFloat = 0
    private weak var host: TextHost?
    /// Between the columns.
    private let rules: [Tone]
    /// Under a row that has another below.
    private let foot: Tone?
    private let outline: Outline
    private let band: Tone?
    private let look: TableStage.Look
    private let isFirst: Bool
    private let isLast: Bool

    init(_ row: TableStage.Row, look: TableStage.Look, host: TextHost) {
        (scroll, styled, cells, self.host) = (row.scroll, row.styled, row.cells, host)
        edges = row.cells == nil ? [] : row.scroll.edges
        lent = row.cells == nil ? [] : row.lent()
        self.look = look
        (isFirst, isLast) = (row.isFirst, row.isLast)
        band = row.isFirst && row.cells != nil ? look.band.map { Tone($0, radius: look.radius) } : nil
        // The row of dashes runs across the columns.
        rules = edges.dropFirst().dropLast().map { _ in Tone(look.grid) }
        foot = row.isLast ? nil : Tone(look.grid)
        outline = Outline(look.grid, radius: look.radius)
        super.init(frame: .zero)
        clipsToBounds = true
        lay(strip)
        ([band, foot].compactMap { $0 } + rules).forEach(strip.lay)
        strip.lay(outline)
    }

    required init?(coder: NSCoder) { fatalError() }

    func place(_ row: TableStage.Row) {
        if frame != row.frame { frame = row.frame }
        cellsTop = row.cellsTop
        let size = CGSize(width: edges.last ?? scroll.total, height: row.frame.height)
        if strip.frame.size != size {
            strip.frame.size = size
            let line = TableGrid.line
            // Taller than the row but at the table's ends, and cut with it.
            outline.frame = TableGrid.outline(of: CGRect(origin: .zero, size: size), isFirst: isFirst, isLast: isLast, radius: look.radius)
            band?.frame = outline.frame
            foot?.frame = CGRect(x: line, y: size.height - line, width: size.width - 2 * line, height: line)
            let top = isFirst ? line : 0
            for (rule, edge) in zip(rules, edges.dropFirst()) {
                rule.frame = CGRect(x: edge - line / 2, y: top, width: line, height: size.height - line - top)
            }
        }
        follow()
    }

    /// Moves the strip to where the table is scrolled, drawing the cells that
    /// come near the page and dropping those that went far.
    func follow() {
        slide()
        guard let cells, let host else { return }
        let near = (scroll.offset - scroll.width / 2)...(scroll.offset + scroll.width * 1.5)
        for (index, cell) in cells.cells.enumerated() where cell.text.length > 0 {
            guard cell.left <= near.upperBound, cell.left + cell.width >= near.lowerBound else {
                drawn.removeValue(forKey: index)?.leave()
                continue
            }
            let laid = drawn[index], part = laid ?? TableCellPart(cell, of: cells, lent: lent, host: host)
            let corner = CGPoint(x: whole(cell.left - TableCells.overhang, from: frame.minX), y: whole(cellsTop - TableCells.overhang, from: frame.minY))
            if part.frame.origin != corner { part.frame.origin = corner }
            guard laid == nil else { continue }
            strip.lay(part)
            drawn[index] = part
            #if !canImport(UIKit)
            part.paint(for: self)
            #endif
        }
    }

    private func slide() {
        let left = whole(-scroll.offset, from: frame.minX)
        if strip.frame.minX != left { strip.frame.origin.x = left }
    }

    #if !canImport(UIKit)
    /// On for a picture of the page, which AppKit makes of what views draw:
    /// on screen the layers show the row.
    var isPosing = false

    override func draw(_ dirty: NSRect) {
        guard isPosing, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.clip(to: bounds)
        TableGrid(slice: strip.frame, columns: edges, isFirst: isFirst, isLast: isLast, radius: look.radius)
            .draw(ink: look.grid.cgColor, band: band == nil ? nil : look.band?.cgColor, in: context)
        cells?.draw(at: CGPoint(x: 0, y: cellsTop), lent: lent, host: host, in: context)
        context.restoreGState()
    }
    #endif

    /// `place`, measured from `start` on the page, on a whole pixel of the
    /// screen: what is drawn already stays sharp wherever it moves.
    private func whole(_ place: CGFloat, from start: CGFloat) -> CGFloat {
        #if canImport(UIKit)
        return place
        #else
        let scale = host?.window?.backingScaleFactor ?? 2
        return ((start + place) * scale).rounded() / scale - start
        #endif
    }

    func redraw(lent: [TableCells.Lent]) {
        self.lent = lent
        for part in drawn.values {
            part.lent = lent
            #if !canImport(UIKit)
            part.paint(for: self)
            #endif
        }
    }
}

/// One cell's words, drawn once and moved about.
private final class TableCellPart: StillPart {
    private var words: ((CGContext) -> Void)?
    var lent: [TableCells.Lent] = [] { didSet { drawAgain() } }

    init(_ cell: TableCells.Cell, of row: TableCells, lent: [TableCells.Lent], host: TextHost) {
        super.init(frame: CGRect(x: 0, y: 0, width: (cell.width + 2 * TableCells.overhang).rounded(.up), height: (row.height + 2 * TableCells.overhang).rounded(.up)))
        self.lent = lent
        words = { [weak self, weak host] context in
            guard let self else { return }
            row.draw(cell, at: CGPoint(x: TableCells.overhang, y: TableCells.overhang), lent: self.lent, host: host, in: context)
        }
        #if canImport(UIKit)
        isOpaque = false
        contentMode = .redraw
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: TableCellPart, _) in view.setNeedsDisplay() }
        #endif
    }

    required init?(coder: NSCoder) { fatalError() }

    #if canImport(UIKit)
    private func drawAgain() { setNeedsDisplay() }

    override func draw(_ dirty: CGRect) {
        if let context = UIGraphicsGetCurrentContext() { words?(context) }
    }
    #else
    /// The screen and the look its words are painted for.
    private var painted: (scale: CGFloat, look: NSAppearance.Name)?

    override init(layer: Any) { super.init(layer: layer) }

    private func drawAgain() { painted = nil }

    override func paint(for view: NSView) {
        guard let window = view.window else { return }
        let scale = window.backingScaleFactor, look = view.effectiveAppearance.name
        guard painted?.scale != scale || painted?.look != look,
              let context = CGContext(data: nil, width: Int(bounds.width * scale), height: Int(bounds.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: window.colorSpace?.cgColorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        context.translateBy(x: 0, y: bounds.height * scale)
        context.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        view.effectiveAppearance.performAsCurrentDrawingAppearance { words?(context) }
        contentsScale = scale
        contents = context.makeImage()
        painted = (scale, look)
    }
    #endif
}

/// How far a table is scrolled: a pill that shows while it moves, then leaves.
private final class TableBar: StillView {
    let scroll: TableScroll
    /// Where the pill starts at the table's first column.
    var corner = CGPoint.zero
    private let look: TableStage.Look
    private let pill: Tone
    private var leaving: Timer?
    private var isPressed = false

    /// The room the pill moves in: it keeps clear of the table's corners.
    private var room: CGFloat { scroll.width - 8 }

    init(_ scroll: TableScroll, look: TableStage.Look) {
        (self.scroll, self.look) = (scroll, look)
        pill = Tone(look.bar, radius: look.barHeight / 2)
        super.init(frame: .zero)
        lay(pill)
    }

    required init?(coder: NSCoder) { fatalError() }

    func place() {
        let (start, length) = scroll.bar(in: room), reach = look.barReach ?? 0
        let place = CGRect(x: corner.x + start, y: corner.y - reach, width: length, height: look.barHeight + 2 * reach)
        if frame != place { frame = place }
        let own = CGRect(x: 0, y: reach, width: length, height: look.barHeight)
        if pill.frame != own { pill.frame = own }
    }

    /// Shows it, and lets it go a moment after the last time it was asked for.
    func show() {
        guard scroll.farthest > 0.5 else { isHidden = true; return }
        fade(in: true)
        leaving?.invalidate()
        guard !isPressed else { return }
        leaving = Timer.scheduledTimer(withTimeInterval: 1.1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fade(in: false) }
        }
    }

    private var isShown = false

    private func fade(in isIn: Bool) {
        guard isIn != isShown || isHidden == isIn else { return }
        isShown = isIn
        if isIn { isHidden = false }
        #if canImport(UIKit)
        UIView.animate(withDuration: 0.25, delay: 0, options: .beginFromCurrentState) { self.alpha = isIn ? 1 : 0 } completion: { [weak self] _ in
            if self?.isShown == false { self?.isHidden = true }
        }
        #else
        NSAnimationContext.runAnimationGroup { motion in
            motion.duration = 0.25
            animator().alphaValue = isIn ? 1 : 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { if self?.isShown == false { self?.isHidden = true } }
        }
        #endif
    }

    #if !canImport(UIKit)
    override func hitTest(_ point: NSPoint) -> NSView? {
        !isHidden && look.barReach != nil && frame.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let from = event.locationInWindow.x, start = scroll.offset, (_, length) = scroll.bar(in: room)
        let perPoint = room > length ? scroll.farthest / (room - length) : 0
        isPressed = true
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), next.type == .leftMouseDragged {
            scroll.move(to: min(max(0, start + (next.locationInWindow.x - from) * perPoint), scroll.farthest))
        }
        isPressed = false
        show()
    }
    #endif
}
