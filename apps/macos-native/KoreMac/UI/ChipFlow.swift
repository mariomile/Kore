import SwiftUI

/// Chips that wrap onto the next line instead of widening their container
/// (Tauri's `flex flex-wrap gap-1.5`): note cards, collection cells and the
/// properties panel's values.
struct ChipFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = Self.rows(subviews, width: width, spacing: spacing)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in Self.rows(subviews, width: bounds.width, spacing: spacing) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += min(size.width, bounds.width) + spacing
            }
            y += row.height + spacing
        }
    }

    /// Subviews in rows no wider than `width`; one wider than the row gets
    /// a row of its own and is offered the row's width (a text truncates).
    static func rows(_ subviews: Subviews, width: CGFloat, spacing: CGFloat) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let w = min(size.width, width)
            if let last = rows.last, !last.items.isEmpty, last.width + spacing + w <= width {
                rows[rows.count - 1] = (last.items + [index], last.width + spacing + w, max(last.height, size.height))
            } else {
                rows.append(([index], w, size.height))
            }
        }
        return rows
    }
}

extension View {
    /// A property value's chips: a 28 pt row that fills the value column, so
    /// its ChipFlow wraps there instead of growing past the page.
    func propertyChipRow() -> some View {
        padding(.vertical, 4).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
    }
}
