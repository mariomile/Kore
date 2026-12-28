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
        /// The lines around every cell; nil: space keeps them apart.
        var grid: HostColor?
        /// The header's band, and how round it is.
        var band: HostColor?
        var bandRadius: CGFloat = 0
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
        /// Nil for the caret's row, which shows its Markdown across the page.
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

/// [PROBE-TABLES] taken out again.
@MainActor
enum StageProbe {
    static var mode = 0
    static var counts: [String: Int] = [:]
    static var stacks: [String: Int] = [:]
    static func count(_ name: String) { counts[name, default: 0] += 1 }
    static func asked(_ name: String) {
        count(name)
        let calls = Thread.callStackSymbols.dropFirst(2).prefix(14).map { $0.split(separator: " ", omittingEmptySubsequences: true).dropFirst(3).joined(separator: " ").prefix(90) }
        stacks[name + " < " + calls.joined(separator: " < "), default: 0] += 1
    }
}

/// A part of the page that is only looked at: touches go to the text under it.
class StillView: HostView {
    #if canImport(UIKit)
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }
    #else
    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(false)
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        StageProbe.count("appearance")
        drawAgain()
    }
    #endif

    required init?(coder: NSCoder) { fatalError() }

    fileprivate func drawAgain() {
        #if canImport(UIKit)
        setNeedsDisplay()
        #else
        needsDisplay = true
        #endif
    }
}

/// One tone, light or dark as the page is.
private final class ToneView: StillView {
    private let tone: HostColor
    private let radius: CGFloat

    init(_ tone: HostColor, radius: CGFloat = 0) {
        (self.tone, self.radius) = (tone, radius)
        super.init(frame: .zero)
        #if canImport(UIKit)
        backgroundColor = tone
        layer.cornerRadius = radius
        #endif
    }

    required init?(coder: NSCoder) { fatalError() }

    #if !canImport(UIKit)
    override func setFrameSize(_ size: NSSize) {
        if size != frame.size { needsDisplay = true }
        super.setFrameSize(size)
    }

    override func draw(_ dirty: NSRect) {
        tone.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }
    #endif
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
    private let strip = StillView(frame: .zero)
    private var drawn: [Int: TableCellView] = [:]
    private var lent: [TableCells.Lent]
    private var cellsTop: CGFloat = 0
    private weak var host: TextHost?
    /// Under, over and beside the cells: the first and last line of each
    /// stand on the table's own edges.
    private var rules: [ToneView] = []
    private var top: ToneView?
    private var foot: ToneView?
    private var band: ToneView?

    init(_ row: TableStage.Row, look: TableStage.Look, host: TextHost) {
        (scroll, styled, cells, self.host) = (row.scroll, row.styled, row.cells, host)
        edges = row.cells == nil ? [] : row.scroll.edges
        lent = row.cells == nil ? [] : row.lent()
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(strip)
        // The caret's header keeps its band under its text, which this lies over.
        if row.isFirst, cells != nil, let tone = look.band { band = ToneView(tone, radius: look.bandRadius) }
        if let grid = look.grid {
            // The caret's row runs across the columns.
            let lines = max(2, edges.count)
            rules = (0..<lines).map { _ in ToneView(grid) }
            if row.isFirst { top = ToneView(grid) }
            foot = ToneView(grid)
        }
        ([band, top, foot].compactMap { $0 } + rules).forEach(strip.addSubview)
    }

    required init?(coder: NSCoder) { fatalError() }

    func place(_ row: TableStage.Row) {
        if frame != row.frame { frame = row.frame }
        cellsTop = row.cellsTop
        let size = CGSize(width: edges.last ?? scroll.total, height: row.frame.height)
        if strip.frame.size != size {
            strip.frame.size = size
            band?.frame = CGRect(origin: .zero, size: size)
            top?.frame = CGRect(x: 0, y: 0, width: size.width, height: 1)
            foot?.frame = CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)
            for (index, rule) in rules.enumerated() {
                let edge = index == 0 ? 0 : index == rules.count - 1 ? size.width - 1 : edges[index] - 0.5
                rule.frame = CGRect(x: edge, y: 0, width: 1, height: size.height)
            }
        }
        follow()
    }

    /// Moves the strip to where the table is scrolled, drawing the cells that
    /// come near the page and dropping those that went far.
    func follow() {
        let left = CGPoint(x: -scroll.offset, y: 0)
        #if !canImport(UIKit)
        if StageProbe.mode == 1 {
            CATransaction.setDisableActions(true)
            layer?.sublayerTransform = CATransform3DMakeTranslation(-scroll.offset, 0, 0)
        } else if strip.frame.origin != left { strip.frame.origin = left }
        if StageProbe.mode == 2 { return }
        #else
        if strip.frame.origin != left { strip.frame.origin = left }
        #endif
        guard let cells, let host else { return }
        let near = (scroll.offset - scroll.width / 2)...(scroll.offset + scroll.width * 1.5)
        for (index, cell) in cells.cells.enumerated() where cell.text.length > 0 {
            guard cell.left <= near.upperBound, cell.left + cell.width >= near.lowerBound else {
                if StageProbe.mode == 3 { continue }
                if drawn[index] != nil { StageProbe.count("dropped") }
                drawn.removeValue(forKey: index)?.removeFromSuperview()
                continue
            }
            let view = drawn[index] ?? TableCellView(cell, of: cells, lent: lent, host: host)
            let corner = CGPoint(x: cell.left - TableCells.overhang, y: cellsTop - TableCells.overhang)
            if view.frame.origin != corner { StageProbe.count("placed"); view.frame.origin = corner }
            guard view.superview == nil else { continue }
            strip.addSubview(view)
            drawn[index] = view
        }
    }

    func redraw(lent: [TableCells.Lent]) {
        self.lent = lent
        for view in drawn.values { view.lent = lent }
    }
}

/// One cell's words, drawn once and moved about.
private final class TableCellView: StillView {
    private let cell: TableCells.Cell
    private let row: TableCells
    private weak var host: TextHost?
    var lent: [TableCells.Lent] { didSet { drawAgain() } }

    init(_ cell: TableCells.Cell, of row: TableCells, lent: [TableCells.Lent], host: TextHost) {
        (self.cell, self.row, self.lent, self.host) = (cell, row, lent, host)
        StageProbe.count("made")
        super.init(frame: CGRect(x: 0, y: 0, width: cell.width + 2 * TableCells.overhang, height: row.height + 2 * TableCells.overhang))
        #if canImport(UIKit)
        isOpaque = false
        contentMode = .redraw
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: TableCellView, _) in view.setNeedsDisplay() }
        #else
        drawAgain()
        #endif
    }

    required init?(coder: NSCoder) { fatalError() }

    #if !canImport(UIKit)
    override var needsDisplay: Bool {
        get { super.needsDisplay }
        set { StageProbe.asked("needsDisplay"); super.needsDisplay = newValue }
    }
    override func setNeedsDisplay(_ part: NSRect) { StageProbe.asked("setNeedsDisplay"); super.setNeedsDisplay(part) }
    #endif

    override func draw(_ dirty: CGRect) {
        StageProbe.count("draw \(cell.text.string.prefix(9)) \(NSStringFromSize(frame.size))")
        #if canImport(UIKit)
        guard let context = UIGraphicsGetCurrentContext() else { return }
        #else
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        #endif
        row.draw(cell, at: CGPoint(x: TableCells.overhang, y: TableCells.overhang), lent: lent, host: host, in: context)
    }
}

/// How far a table is scrolled: a pill that shows while it moves, then leaves.
private final class TableBar: StillView {
    let scroll: TableScroll
    /// Where the pill starts at the table's first column.
    var corner = CGPoint.zero
    private let look: TableStage.Look
    private let pill: ToneView
    private var leaving: Timer?
    private var isPressed = false

    /// The room the pill moves in: it keeps clear of the table's corners.
    private var room: CGFloat { scroll.width - 8 }

    init(_ scroll: TableScroll, look: TableStage.Look) {
        (self.scroll, self.look) = (scroll, look)
        pill = ToneView(look.bar, radius: look.barHeight / 2)
        super.init(frame: .zero)
        addSubview(pill)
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
