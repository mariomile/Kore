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

    var body: some View {
        ViewThatFits(in: .horizontal) {
            grid
            ScrollView(.horizontal) { grid }.scrollIndicators(.hidden)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.table")
    }

    private var grid: some View {
        ReplyTableLayout(sides: table.sides) {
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
}

/// A finished table is left alone while the words after it arrive: use with
/// `.equatable()`.
extension ReplyTableView: Equatable {
    nonisolated static func == (old: ReplyTableView, new: ReplyTableView) -> Bool {
        old.table == new.table && old.style == new.style
    }
}

/// Places the header's band, then the cells row by row, in the width it is
/// offered. Offered none (by `ViewThatFits`, or a scroll view) it takes the
/// least it can wrap down to.
private struct ReplyTableLayout: Layout {
    let sides: [ReplyTable.Side]

    private static let inset = CGFloat(KoreTokensGen.Space.s3)
    private static let gap = CGFloat(KoreTokensGen.Space.s5)
    private static let rowPadding = CGFloat(KoreTokensGen.Space.s2)
    private static let leastColumn: CGFloat = 120

    /// What the cells measured, kept until they change.
    struct Cache {
        /// Each column's width with nothing wrapped.
        var natural: [CGFloat]
        /// By the room given: one layout pass asks for more than one.
        var fitted: [CGFloat: Fitted] = [:]
    }

    struct Fitted {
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

    private func fit(_ proposal: ProposedViewSize, _ subviews: Subviews, _ cache: inout Cache) -> Fitted {
        let room = proposal.width ?? 0
        if let fitted = cache.fitted[room] { return fitted }
        let around = Self.inset * 2 + Self.gap * CGFloat(sides.count - 1)
        let widths = ReplyTable.widths(natural: cache.natural.map(Double.init), room: Double(max(0, room - around)), least: Double(Self.leastColumn)).map { CGFloat($0) }
        var heights = Array(repeating: CGFloat(0), count: (subviews.count - 1) / sides.count)
        for (index, cell) in subviews.dropFirst().enumerated() {
            let height = cell.sizeThatFits(ProposedViewSize(width: widths[index % sides.count], height: nil)).height
            heights[index / sides.count] = max(heights[index / sides.count], height + Self.rowPadding * 2)
        }
        let fitted = Fitted(widths: widths, heights: heights,
                            size: CGSize(width: widths.reduce(around, +), height: heights.reduce(0, +)))
        // A window being resized asks for a new room at every step.
        if cache.fitted.count > 3 { cache.fitted = [:] }
        cache.fitted[room] = fitted
        return fitted
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        fit(proposal, subviews, &cache).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let fitted = fit(proposal, subviews, &cache)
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
