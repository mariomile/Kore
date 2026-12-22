import SwiftUI

/// How each app dresses a reply's table.
struct ReplyTableStyle: Equatable {
    let band: Color
    let radius: CGFloat
    let headFont: Font
    let headInk: Color
    let font: Font
    let ink: Color
}

/// A reply's table on both apps: the header on a soft band, the rows apart by
/// space, no lines. A table wider than the page wraps its long columns first
/// and scrolls sideways only past that.
struct ReplyTableView: View {
    let table: ReplyTable
    let style: ReplyTableStyle
    /// A cell's words with their marks and links, as the app's text shows them.
    let inline: @MainActor (String) -> AttributedString
    @State private var room: CGFloat = 0

    var body: some View {
        ScrollView(.horizontal) {
            ReplyTableLayout(sides: table.sides, room: room) {
                RoundedRectangle(cornerRadius: style.radius, style: .continuous).fill(style.band)
                ForEach(Array(([table.header] + table.rows).enumerated()), id: \.offset) { row, cells in
                    ForEach(cells.indices, id: \.self) { column in
                        Text(inline(cells[column]))
                            .font(row == 0 ? style.headFont : style.font)
                            .foregroundStyle(row == 0 ? style.headInk : style.ink)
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

/// A finished table is left alone while the words after it arrive: use with
/// `.equatable()`.
extension ReplyTableView: Equatable {
    nonisolated static func == (old: ReplyTableView, new: ReplyTableView) -> Bool {
        old.table == new.table && old.style == new.style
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

    /// What the cells measured, kept until they change.
    struct Cache {
        /// Each column's width with nothing wrapped.
        var natural: [CGFloat]
        var fitted: Fitted?
    }

    struct Fitted {
        let room: CGFloat
        let widths: [CGFloat]
        let heights: [CGFloat]
        let size: CGSize
    }

    func makeCache(subviews: Subviews) -> Cache {
        var natural = sides.map { _ in CGFloat(0) }
        for (index, cell) in subviews.dropFirst().enumerated() {
            let column = index % sides.count
            natural[column] = max(natural[column], cell.sizeThatFits(.unspecified).width.rounded(.up))
        }
        return Cache(natural: natural)
    }

    private func fit(_ subviews: Subviews, _ cache: inout Cache) -> Fitted {
        if let fitted = cache.fitted, fitted.room == room { return fitted }
        let around = Self.inset * 2 + Self.gap * CGFloat(sides.count - 1)
        let widths = room > 0
            ? ReplyTable.widths(natural: cache.natural.map(Double.init), room: Double(room - around), least: Double(Self.leastColumn)).map { CGFloat($0) }
            : cache.natural
        var heights = Array(repeating: CGFloat(0), count: (subviews.count - 1) / sides.count)
        for (index, cell) in subviews.dropFirst().enumerated() {
            let height = cell.sizeThatFits(ProposedViewSize(width: widths[index % sides.count], height: nil)).height
            heights[index / sides.count] = max(heights[index / sides.count], height + Self.rowPadding * 2)
        }
        let fitted = Fitted(room: room, widths: widths, heights: heights,
                            size: CGSize(width: widths.reduce(around, +), height: heights.reduce(0, +)))
        cache.fitted = fitted
        return fitted
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        fit(subviews, &cache).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let fitted = fit(subviews, &cache)
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: fitted.size.width, height: fitted.heights[0]))
        var top = bounds.minY
        for (row, height) in fitted.heights.enumerated() {
            var left = bounds.minX + Self.inset
            for (column, width) in fitted.widths.enumerated() {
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
