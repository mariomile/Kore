import SwiftUI

/// A reply's table on both apps: the header on a soft band, the rows apart by
/// space, no lines. Each app draws its own cells. A table wider than the page
/// wraps its long columns first and scrolls sideways only past that.
struct ReplyTableView<Cell: View>: View {
    let table: ReplyTable
    let band: Color
    let radius: CGFloat
    @ViewBuilder let cell: (_ text: String, _ header: Bool) -> Cell
    @State private var room: CGFloat = 0

    var body: some View {
        ScrollView(.horizontal) {
            ReplyTableLayout(sides: table.sides, room: room) {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(band)
                ForEach(Array(([table.header] + table.rows).enumerated()), id: \.offset) { row, cells in
                    ForEach(cells.indices, id: \.self) { column in
                        cell(cells[column], row == 0)
                            .multilineTextAlignment(table.sides[column].text)
                            .accessibilityAddTraits(row == 0 ? .isHeader : [])
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.table")
    }
}

/// Places the header's band, then the cells row by row.
private struct ReplyTableLayout: Layout {
    let sides: [ReplyTable.Side]
    /// The page's width; 0 before it is known.
    let room: CGFloat

    private static let inset = CGFloat(KoreTokensGen.Space.s3)
    private static let gap = CGFloat(KoreTokensGen.Space.s5)
    private static let rowPadding = CGFloat(KoreTokensGen.Space.s2)
    private static let leastColumn: CGFloat = 120

    /// Each column's width with nothing wrapped.
    func makeCache(subviews: Subviews) -> [CGFloat] {
        var natural = sides.map { _ in CGFloat(0) }
        for (index, cell) in subviews.dropFirst().enumerated() {
            let column = index % sides.count
            natural[column] = max(natural[column], cell.sizeThatFits(.unspecified).width.rounded(.up))
        }
        return natural
    }

    private func measure(_ subviews: Subviews, _ natural: [CGFloat]) -> (widths: [CGFloat], heights: [CGFloat], size: CGSize) {
        let around = Self.inset * 2 + Self.gap * CGFloat(sides.count - 1)
        let widths = room > 0
            ? ReplyTable.widths(natural: natural.map(Double.init), room: Double(room - around), least: Double(Self.leastColumn)).map { CGFloat($0) }
            : natural
        var heights = Array(repeating: CGFloat(0), count: (subviews.count - 1) / sides.count)
        for (index, cell) in subviews.dropFirst().enumerated() {
            let height = cell.sizeThatFits(ProposedViewSize(width: widths[index % sides.count], height: nil)).height
            heights[index / sides.count] = max(heights[index / sides.count], height + Self.rowPadding * 2)
        }
        return (widths, heights, CGSize(width: widths.reduce(around, +), height: heights.reduce(0, +)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat]) -> CGSize {
        measure(subviews, cache).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat]) {
        let (widths, heights, size) = measure(subviews, cache)
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: size.width, height: heights[0]))
        var top = bounds.minY
        for (row, height) in heights.enumerated() {
            var left = bounds.minX + Self.inset
            for (column, width) in widths.enumerated() {
                let side = sides[column].anchor
                subviews[1 + row * sides.count + column].place(at: CGPoint(x: left + width * side.x, y: top + Self.rowPadding),
                                                               anchor: side, proposal: ProposedViewSize(width: width, height: nil))
                left += width + Self.gap
            }
            top += height
        }
    }
}

private extension ReplyTable.Side {
    var text: TextAlignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    var anchor: UnitPoint {
        switch self {
        case .leading: .topLeading
        case .center: .top
        case .trailing: .topTrailing
        }
    }
}
