import SwiftUI
import UIKit

/// The notes of a type's table. UIKit draws them, because building a SwiftUI
/// row with a button and a menu in every cell costs more than a frame: here
/// the rows and cells on screen are a few plain views that go round as the
/// page scrolls, and only a cell that comes in is drawn.
struct TypeTableRows: UIViewRepresentable {
    let rows: [TypeRow]
    /// Where each row sits.
    let window: LineWindow
    let plot: TypeTablePlot
    let actions: TypeRowActions
    let store: VaultStore
    /// The titles flying to their row from another layout.
    var away: Set<String> = []

    func makeUIView(context: Context) -> TypeRowsView { TypeRowsView() }
    func updateUIView(_ view: TypeRowsView, context: Context) { view.show(self) }
}

/// As tall as all its notes, holding only the rows near the screen.
final class TypeRowsView: UIView, UIContextMenuInteractionDelegate {
    /// Ready beyond the screen's edges, in points: a row and a column.
    private static let reach = CGSize(width: 40, height: 80)

    private var table: TypeTableRows?
    private var shown: [Int: TypeRowView] = [:]
    private var spare: [TypeRowView] = []
    private weak var sideways: UIScrollView?
    private weak var upright: UIScrollView?
    private var watches: [NSKeyValueObservation] = []
    /// Runs while what is above the notes opens, folds or goes.
    private var follower: CADisplayLink?
    private var followsUntil: CFTimeInterval = 0
    private weak var pressed: TypeCellView?
    /// The row whose menu is up.
    private weak var held: TypeRowView?
    private let picker = CellMenuAnchor()

    override init(frame: CGRect) {
        super.init(frame: frame)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addInteraction(UIContextMenuInteraction(delegate: self))
        addSubview(picker)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ table: TypeTableRows) {
        self.table = table
        place(anew: true)
    }

    // MARK: Rows on screen

    override func didMoveToWindow() {
        super.didMoveToWindow()
        watches = []
        guard window != nil else {
            follower?.invalidate()
            follower = nil
            return
        }
        var scrolls: [UIScrollView] = [], node = superview
        while let current = node, scrolls.count < 2 {
            if let scroll = current as? UIScrollView { scrolls.append(scroll) }
            node = current.superview
        }
        (sideways, upright) = (scrolls.first, scrolls.dropFirst().first)
        watches = scrolls.flatMap { scroll in
            [scroll.observe(\.contentOffset) { [weak self] _, _ in MainActor.assumeIsolated { self?.place() } },
             scroll.observe(\.contentSize) { [weak self] _, _ in MainActor.assumeIsolated { self?.follow() } }]
        }
        place(anew: true)
        follow()
    }

    /// A page that changes height may slide these notes with no scroll to say
    /// so: looks at every frame, for as long as such an animation takes.
    private func follow() {
        followsUntil = CACurrentMediaTime() + 0.6
        guard follower == nil, window != nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(followed))
        link.add(to: .main, forMode: .common)
        follower = link
    }

    @objc private func followed() {
        place()
        guard CACurrentMediaTime() > followsUntil else { return }
        follower?.invalidate()
        follower = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        place()
    }

    /// Puts a row on every line near the screen. `anew`: what they say may have changed.
    private func place(anew: Bool = false) {
        guard let table, let page = window else { return }
        let across = sideways.map { convert($0.bounds, from: $0) } ?? convert(page.bounds, from: page)
        let down = upright.map { convert($0.bounds, from: $0) } ?? convert(page.bounds, from: page)
        let lines = table.window.lines(from: down.minY - Self.reach.height, to: down.maxY + Self.reach.height)
        // Where Title stays, the fields come into sight at its edge, not at the screen's.
        let edge = across.minX - (table.plot.titleStays ? 0 : table.plot.slidingLeft)
        let columns = table.plot.slidingWindow.lines(from: edge - Self.reach.width, to: across.maxX - table.plot.slidingLeft + Self.reach.width)
        for (line, view) in shown where !lines.contains(line) {
            view.isHidden = true
            spare.append(view)
            shown[line] = nil
        }
        let left = table.plot.titleStays ? max(0, across.minX) : 0
        for line in lines {
            let view = shown[line] ?? take()
            if anew || shown[line] == nil {
                shown[line] = view
                view.frame = CGRect(x: 0, y: table.window.tops[line], width: bounds.width, height: table.window.tops[line + 1] - table.window.tops[line])
                view.show(table.rows[line], in: table.plot)
                view.title.isAway = table.away.contains(table.rows[line].id)
            } else if view.frame.width != bounds.width {
                view.frame.size.width = bounds.width
            }
            view.place(columns: columns, left: left)
        }
    }

    private func take() -> TypeRowView {
        if let view = spare.popLast() {
            view.isHidden = false
            return view
        }
        let view = TypeRowView()
        view.title.menu = { [weak self, weak view] in
            guard let table = self?.table, let row = view?.row else { return [] }
            return TypeRowMenu.note(row, properties: table.plot.properties, actions: table.actions).joined().filter { $0.sections.isEmpty }
        }
        insertSubview(view, belowSubview: picker)
        return view
    }

    // MARK: Touches

    private func row(at point: CGPoint) -> TypeRowView? {
        shown.values.first { $0.frame.contains(point) }
    }

    private func cell(at point: CGPoint) -> (row: TypeRowView, cell: TypeCellView)? {
        guard let row = row(at: point), let cell = row.cell(at: convert(point, to: row)) else { return nil }
        return (row, cell)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        pressed = touches.first.flatMap { cell(at: $0.location(in: self))?.cell }
        pressed?.isPressed = true
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        release()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        release()
    }

    private func release() {
        pressed?.isPressed = false
        pressed = nil
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard let actions = table?.actions, let (view, cell) = cell(at: tap.location(in: self)), let row = view.row else { return }
        guard let property = cell.property else { return actions.open(row.note) }
        if ["select", "status"].contains(property.type), !actions.isReadOnly(property) {
            picker.frame = cell.convert(cell.bounds, to: self)
            picker.menu = UIMenu.lines(TypeRowMenu.options(row, property, actions: actions))
            picker.performPrimaryAction()
        } else {
            actions.tap(row.note, property)
        }
    }

    // MARK: The long press

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let table, let view = row(at: location), let row = view.row else { return nil }
        held = view
        return UIContextMenuConfiguration(identifier: nil, previewProvider: {
            let page = UIHostingController(rootView: TypeRowPreview(row: row, plot: table.plot, store: table.store))
            page.view.backgroundColor = Tokens.surface
            page.preferredContentSize = page.sizeThatFits(in: CGSize(width: TypeRowPreview.width, height: .greatestFiniteMagnitude))
            return page
        }, actionProvider: { _ in
            UIMenu.lines(TypeRowMenu.note(row, properties: table.plot.properties, actions: table.actions))
        })
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        lifted
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        lifted
    }

    /// The held note's title, never the whole table.
    private var lifted: UITargetedPreview? {
        guard let title = held?.title, title.window != nil else { return nil }
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = Tokens.surfaceApp
        return UITargetedPreview(view: title, parameters: parameters)
    }
}

/// Opens a cell's menu where the cell is. A finger never lands on it.
private final class CellMenuAnchor: UIButton {
    override init(frame: CGRect) {
        super.init(frame: frame)
        showsMenuAsPrimaryAction = true
        isAccessibilityElement = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }
}

/// One note: its title, up to three lines, then a cell per field in sight.
final class TypeRowView: UIView {
    private(set) var row: TypeRow?
    let title = TypeCellView()
    private var plot: TypeTablePlot?
    /// Title and the columns that stay with it: over the ones that slide, and
    /// before them for VoiceOver, which reads the views in their order.
    private let staying = UIView()
    private var pinned: [TypeCellView] = []
    /// By column.
    private var sliding: [Int: TypeCellView] = [:]
    private var spare: [TypeCellView] = []
    private let line = UIView()

    init() {
        super.init(frame: .zero)
        // VoiceOver reads a whole note before the next one.
        shouldGroupAccessibilityChildren = true
        staying.backgroundColor = Tokens.surfaceApp
        staying.addSubview(title)
        staying.layer.zPosition = 1
        line.backgroundColor = Tokens.border
        line.isUserInteractionEnabled = false
        line.layer.zPosition = 2
        addSubview(staying)
        addSubview(line)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The cells in reading order.
    var cells: [TypeCellView] { [title] + pinned + sliding.sorted { $0.key < $1.key }.map(\.value) }

    func cell(at point: CGPoint) -> TypeCellView? {
        // Title and its columns lie over the others, so they come first.
        cells.first { $0.convert($0.bounds, to: self).contains(point) }
    }

    func show(_ row: TypeRow, in plot: TypeTablePlot) {
        (self.row, self.plot) = (row, plot)
        let height = bounds.height
        title.show(titleOf: row, line: !plot.columns.isEmpty)
        title.frame = CGRect(x: 0, y: 0, width: TypeTablePlot.titleWidth, height: height)
        while pinned.count > plot.pinned.count { pinned.removeLast().removeFromSuperview() }
        while pinned.count < plot.pinned.count {
            pinned.append(TypeCellView())
            staying.addSubview(pinned[pinned.count - 1])
        }
        var left = TypeTablePlot.titleWidth
        for (cell, column) in zip(pinned, plot.pinned) {
            cell.show(row, column, in: plot)
            cell.frame = CGRect(x: left, y: 0, width: column.width, height: height)
            left += column.width
        }
        staying.frame.size = CGSize(width: left, height: height)
        for (index, cell) in sliding {
            if plot.sliding.indices.contains(index) { fill(cell, index) } else { drop(index, cell) }
        }
        line.frame = CGRect(x: 0, y: height - 1, width: bounds.width, height: 1)
    }

    /// Shows the sliding `columns`, and Title at `left`.
    func place(columns: Range<Int>, left: CGFloat) {
        if staying.frame.minX != left { staying.frame.origin.x = left }
        if line.frame.width != bounds.width { line.frame.size.width = bounds.width }
        for (index, cell) in sliding where !columns.contains(index) { drop(index, cell) }
        for index in columns where sliding[index] == nil {
            let cell = spare.popLast() ?? TypeCellView()
            cell.isHidden = false
            if cell.superview == nil { addSubview(cell) }
            sliding[index] = cell
            fill(cell, index)
        }
    }

    private func fill(_ cell: TypeCellView, _ index: Int) {
        guard let row, let plot else { return }
        cell.show(row, plot.sliding[index], in: plot)
        cell.frame = CGRect(x: plot.slidingLeft + plot.slidingWindow.tops[index], y: 0, width: plot.sliding[index].width, height: bounds.height)
    }

    private func drop(_ index: Int, _ cell: TypeCellView) {
        cell.isHidden = true
        spare.append(cell)
        sliding[index] = nil
    }
}
