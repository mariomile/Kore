import AppKit
import SwiftUI

/// A type's table worked out ahead of drawing: its lines, its columns with
/// the width each one wants, and where each line sits. Moving the cell cursor
/// or opening the peek reads it; only new rows or a changed view make a new one.
struct CollectionTablePlot {
    static let headerHeight: CGFloat = 34
    static let rowHeight: CGFloat = 36
    static let groupHeight: CGFloat = 48
    /// The table's distance from the page's edges, and a cell's own.
    static let gutter = MacTokens.space6
    static let lead: CGFloat = 10
    static let trail: CGFloat = 16

    /// Everything the plot depends on.
    struct Key: Equatable {
        let rows: [TypeRow]
        let properties: [SchemaProperty]
        let view: SavedView
        let hidden: Set<String>
        let folded: Set<String>
        /// The interface's text size.
        let scale: CGFloat

        static func == (one: Key, other: Key) -> Bool {
            one.properties == other.properties && one.view == other.view && one.hidden == other.hidden && one.folded == other.folded && one.scale == other.scale
                && one.rows.elementsEqual(other.rows) { $0.note == $1.note && $0.values == $1.values }
        }
    }

    let properties: [SchemaProperty]
    let grouping: SchemaProperty?
    let lines: [TypeLine]
    let columns: [CollectionColumn]
    /// Notes that are over: their dates are never late.
    let finished: Set<String>
    /// The rows' paths top to bottom, folded groups left out.
    let paths: [String]
    /// Each row's place in `paths`, and its line in `window`.
    let order: [String: Int]
    let lineOf: [String: Int]
    let window: LineWindow
    /// What the columns of numbers add up to, by field key.
    let totals: [String: String]

    init(_ key: Key) {
        let rows = key.rows, properties = key.properties, view = key.view
        let lines = TypeTableModel.lines(rows, lens: view, properties: properties, folded: key.folded)
        self.properties = properties
        self.lines = lines
        grouping = TypeTableModel.groupField(view, properties)
        let fields = TypeTableModel.columns(properties, hidden: key.hidden, lens: view)
        columns = [.title] + fields.map { CollectionColumn($0, rows: rows) }
        totals = Dictionary(fields.compactMap { field in TypeTableModel.total(rows, field).map { (field.key, $0) } }, uniquingKeysWith: { first, _ in first })
        finished = Set(rows.lazy.filter { TypeTableModel.finished($0, properties) }.map(\.id))
        var paths: [String] = [], order: [String: Int] = [:], lineOf: [String: Int] = [:]
        for (index, line) in lines.enumerated() {
            guard case .note(let row) = line else { continue }
            order[row.id] = paths.count
            lineOf[row.id] = index
            paths.append(row.id)
        }
        self.paths = paths
        self.order = order
        self.lineOf = lineOf
        window = LineWindow(heights: lines.map { if case .group = $0 { Self.groupHeight } else { Self.rowHeight } })
    }

    func row(_ path: String) -> TypeRow? {
        guard let index = lineOf[path], case .note(let row) = lines[index] else { return nil }
        return row
    }

    /// The columns as they stand in `room` points: the ones a drag set keep
    /// their width, the first long text (else Title) takes what is left. With
    /// the peek open that text steps aside: the note beside it says it all.
    func layout(in room: CGFloat, widths: [String: CGFloat], frozen: String, peeking: Bool) -> CollectionTableLayout {
        let prose = columns.first { $0.property?.type == "text" && widths[$0.id] == nil }?.id
        var shown = columns.filter { !(peeking && $0.id == prose) }
        for index in shown.indices { if let width = widths[shown[index].id] { shown[index].width = width } }
        let filler = shown.first { $0.id == prose }?.id ?? (widths[ViewSort.title] == nil ? ViewSort.title : nil)
        let spare = room - shown.reduce(0) { $0 + $1.width }
        if spare > 0, let index = shown.firstIndex(where: { $0.id == filler }) { shown[index].width += spare }
        let staying: Int = switch frozen {
        case "": 0
        case TypeViewState.frozenTitle: 1
        default: (shown.firstIndex { $0.id == frozen } ?? 0) + 1
        }
        return CollectionTableLayout(columns: shown, frozen: staying)
    }
}

/// One column: Title (no property) or a field.
struct CollectionColumn: Identifiable, Equatable {
    let property: SchemaProperty?
    var width: CGFloat
    let minimum: CGFloat
    /// The colours its options show with.
    let colors: [String: String]

    var id: String { property?.key ?? ViewSort.title }
    var name: String { property?.name ?? "Title" }

    static let title = CollectionColumn(property: nil, width: 250, minimum: 160)

    private init(property: SchemaProperty?, width: CGFloat, minimum: CGFloat) {
        self.property = property
        self.width = width
        self.minimum = minimum
        colors = property?.shownColors ?? [:]
    }

    /// As wide as what it holds, within reason, and never narrower than its
    /// name with the sort arrow and the menu's chevron.
    init(_ property: SchemaProperty, rows: [TypeRow]) {
        let content: CGFloat = switch property.type {
        case "checkbox": 48
        case "date", "created", "updated": 86
        case "number", "rating": 78
        case "select", "status":
            min(180, (property.options.map { Self.measure($0, .medium) }.max() ?? 0) + 2 * OptionBadge.padding)
        case "multiselect": 150
        case "text": 200
        default:
            // The widest is among the longest few: measuring them all would cost a frame.
            min(134, Set(rows.map { TypeLens.words($0.values[property.key], property.type) })
                .sorted { $0.count > $1.count }.prefix(4).map { Self.measure($0, .regular) }.max() ?? 0)
        }
        let around = CollectionTablePlot.lead + CollectionTablePlot.trail
        let name = Self.measure(property.name, .medium) + CollectionTablePlot.lead + 34
        self.init(property: property, width: max(content + around, name, 88).rounded(.up), minimum: 56)
    }

    private static func measure(_ text: String, _ weight: MacTokens.Weight) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: MacTokens.inter(MacTokens.textXs * MacAppearance.uiScale, weight)]).width
    }
}

/// The columns with their final widths, and how many stay put on the left.
struct CollectionTableLayout: Equatable {
    let columns: [CollectionColumn]
    let frozen: Int

    var width: CGFloat { columns.reduce(0) { $0 + $1.width } }
    /// What the columns that stay cover, the gutter aside.
    var frozenWidth: CGFloat { start(of: frozen) }

    /// Where the column at `index` starts.
    func start(of index: Int) -> CGFloat { columns.prefix(index).reduce(0) { $0 + $1.width } }

    /// Where a frozen column stops when the table slides under it; nil for one that slides.
    func stop(of index: Int) -> CGFloat? { index < frozen ? start(of: index) : nil }
}
