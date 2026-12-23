import SwiftUI
import UIKit

/// A table worked out ahead of drawing: its lines, its columns and how wide
/// and how tall each one is. Heights are known before a row is built, so the
/// table draws only the rows on screen while its scroll bar tells the truth.
struct TypeTablePlot {
    /// Everything the plot depends on.
    struct Key: Equatable {
        let rows: TypeRowsKey
        let query: String
        let hidden: Set<String>
        let folded: Set<String>
        let frozen: String
        let widths: [String: CGFloat]?
    }

    /// Everything the columns' widths depend on.
    struct WidthsKey: Equatable {
        let rows: TypeRowsKey
        let textSize: DynamicTypeSize
    }

    struct Column: Identifiable, Equatable {
        let property: SchemaProperty
        let width: CGFloat
        /// The options' colours, once for every row.
        let colors: [String: String]
        /// Holds a day by which something has to happen.
        let deadline: Bool
        var id: String { property.key }
        var trailing: Bool { property.type == "number" }

        init(_ property: SchemaProperty, width: CGFloat) {
            (self.property, self.width) = (property, width)
            colors = property.shownColors
            deadline = TypeTableModel.isDeadline(property)
        }
    }

    static let titleWidth: CGFloat = 172
    static let headerHeight: CGFloat = 44
    static let groupHeight: CGFloat = 52
    static let rowHeight: CGFloat = 52
    static let cellPadding: CGFloat = 9
    static let titleLines = 3
    private static let rowPadding: CGFloat = 7
    private static let widest: CGFloat = 210
    private static let narrowest: CGFloat = 64

    let properties: [SchemaProperty]
    let grouping: SchemaProperty?
    let lines: [TypeLine]
    /// The same lines, each group's notes under its head.
    let stretches: [TypeStretch]
    /// The columns that stay put beside Title.
    let pinned: [Column]
    /// The columns that slide.
    let sliding: [Column]
    let titleStays: Bool
    /// Each note's row height, by row.
    let heights: [String: CGFloat]
    /// Where each note of a stretch sits, by stretch.
    let windows: [String: LineWindow]
    /// Where each sliding column sits, from the first one's edge.
    let slidingWindow: LineWindow
    /// Where the sliding columns start.
    let slidingLeft: CGFloat
    /// How tall the notes and their groups' heads are.
    let height: CGFloat
    /// Notes that are over, whose dates are never late.
    let finished: Set<String>
    /// What the columns of numbers add up to, by field key.
    let totals: [String: String]

    /// `widths` are the columns' (`TypeTablePlot.widths`), by field key: nil
    /// for a list, which lays itself out.
    @MainActor init(rows: [TypeRow], properties: [SchemaProperty], lens: SavedView, hidden: Set<String>, folded: Set<String>, frozen: String, widths: [String: CGFloat]?) {
        let lines = TypeTableModel.lines(rows, lens: lens, properties: properties, folded: folded)
        let columns = TypeTableModel.columns(properties, hidden: hidden, lens: lens).map { Column($0, width: widths?[$0.key] ?? Self.narrowest) }
        let staying = columns.firstIndex { $0.id == frozen }.map { $0 + 1 } ?? 0
        let font = Tokens.role(.control, .medium)
        let heights: [String: CGFloat] = widths == nil ? [:] : Dictionary(rows.map { ($0.id, Self.height($0, font)) }, uniquingKeysWith: { first, _ in first })
        self.properties = properties
        self.lines = lines
        self.heights = heights
        grouping = TypeTableModel.groupField(lens, properties)
        pinned = Array(columns.prefix(staying))
        sliding = Array(columns.dropFirst(staying))
        titleStays = !frozen.isEmpty
        finished = Set(rows.lazy.filter { TypeTableModel.finished($0, properties) }.map(\.id))
        totals = widths == nil ? [:] : Dictionary(columns.compactMap { column in TypeTableModel.total(rows, column.property).map { (column.id, $0) } }, uniquingKeysWith: { first, _ in first })
        slidingWindow = LineWindow(heights: sliding.map(\.width))
        slidingLeft = pinned.reduce(Self.titleWidth) { $0 + $1.width }
        stretches = TypeTableModel.stretches(lines)
        windows = widths == nil ? [:] : Dictionary(stretches.map { stretch in
            (stretch.id, LineWindow(heights: stretch.rows.map { heights[$0.id] ?? Self.rowHeight }))
        }, uniquingKeysWith: { first, _ in first })
        height = windows.values.reduce(0) { $0 + $1.height } + CGFloat(stretches.filter { $0.lane != nil }.count) * Self.groupHeight
    }

    /// From Title's edge to the last column's.
    var width: CGFloat { slidingLeft + slidingWindow.height }

    var columns: [Column] { pinned + sliding }

    /// Where a sideways scroll comes to rest: a column's edge against Title,
    /// or against the screen's when Title slides too.
    var stops: [CGFloat] {
        ((titleStays ? [] : [Self.titleWidth]) + sliding.dropLast().map(\.width)).reduce(into: [0]) { stops, width in stops.append(stops[stops.count - 1] + width) }
    }

    // MARK: Measures

    /// Titles already measured at the text size on screen.
    @MainActor private static var measured: (font: UIFont, heights: [String: CGFloat]) = (Tokens.role(.control, .medium), [:])

    @MainActor private static func height(_ row: TypeRow, _ font: UIFont) -> CGFloat {
        let title = row.note.displayTitle
        if measured.font != font { measured = (font, [:]) }
        if let known = measured.heights[title] { return known }
        let room = titleWidth - Tokens.space4 - cellPadding
        // Most titles need no measure: even in capitals they fit the two lines a plain row holds.
        if 2 * font.lineHeight + 2 * rowPadding <= rowHeight {
            let longest = title.split(separator: " ").map(\.utf16.count).max() ?? 0
            if CGFloat(title.utf16.count + longest) * font.pointSize * 0.75 < 2 * room { return rowHeight }
        }
        let lines = min(titleLines, lineCount(title, font, room))
        let height = max(rowHeight, (CGFloat(lines) * font.lineHeight).rounded(.up) + 2 * rowPadding)
        measured.heights[title] = height
        return height
    }

    private static func lineCount(_ text: String, _ font: UIFont, _ width: CGFloat) -> Int {
        // No letter is wider than the type is tall: a short title is one line.
        if CGFloat(text.utf16.count) * font.pointSize < width { return 1 }
        let box = (text as NSString).boundingRect(with: CGSize(width: width - 1, height: .greatestFiniteMagnitude),
                                                  options: .usesLineFragmentOrigin, attributes: [.font: font], context: nil)
        return max(1, Int((box.height / font.lineHeight).rounded()))
    }

    /// Each field as wide as its longest value, or its name with the sort
    /// arrow, within reason.
    @MainActor static func widths(_ properties: [SchemaProperty], _ rows: [TypeRow]) -> [String: CGFloat] {
        let nameFont = Tokens.role(.secondary, .medium), labelFont = Tokens.role(.secondary, .medium), textFont = Tokens.role(.control)
        return Dictionary(properties.map { property -> (String, CGFloat) in
            let labels = ["select", "status", "multiselect"].contains(property.type)
            var values: CGFloat = property.type == "checkbox" ? 20 : 0
            if labels {
                // A label each, side by side.
                let around = 2 * OptionLabel.padding + Tokens.space1
                for items in Set(rows.compactMap { $0.values[property.key]?.items }) {
                    let row = items.reduce(CGFloat(0)) { sum, item in sum + width(item, labelFont) + around }
                    values = max(values, row - Tokens.space1)
                }
            } else if property.type != "checkbox" {
                let texts = Set(rows.map { TypeLens.words(TypeLens.value($0, property), property.type) })
                // The widest is among the longest few: measuring them all would cost a frame.
                values = texts.sorted { $0.count > $1.count }.prefix(4).map { width($0, textFont) }.max() ?? 0
            }
            let content = max(values, width(property.name, nameFont) + 18)
            return (property.key, min(widest, max(narrowest, (content + 2 * cellPadding).rounded(.up) + 1)))
        }, uniquingKeysWith: { first, _ in first })
    }

    private static func width(_ text: String, _ font: UIFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }
}
