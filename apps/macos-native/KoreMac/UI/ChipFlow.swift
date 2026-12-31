import SwiftUI

/// Chips that wrap onto the next line instead of widening their container
/// (Tauri's `flex flex-wrap gap-1.5`): note cards, collection cells, the
/// properties panel's values, a setting's buttons. What stands on a line shares its centre.
struct ChipFlow: Layout {
    var spacing: CGFloat = 6
    /// The least height of a line.
    var line: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = Self.rows(subviews, width: width, spacing: spacing, line: line)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        // The rows it was measured with: `bounds` can be a hair narrower.
        for row in Self.rows(subviews, width: proposal.width ?? bounds.width, spacing: spacing, line: line) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += min(size.width, bounds.width) + spacing
            }
            y += row.height + spacing
        }
    }

    /// Subviews in rows no wider than `width`; one wider than the row gets
    /// a row of its own and is offered the row's width (a text truncates).
    static func rows(_ subviews: Subviews, width: CGFloat, spacing: CGFloat, line: CGFloat) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let w = min(size.width, width)
            if let last = rows.last, !last.items.isEmpty, last.width + spacing + w <= width {
                rows[rows.count - 1] = (last.items + [index], last.width + spacing + w, max(last.height, size.height))
            } else {
                rows.append(([index], w, max(line, size.height)))
            }
        }
        return rows
    }
}

/// The one size of a properties row, whatever its value: a line of text, of
/// chips or a lone glyph all centre in the same height, and a value that
/// wraps keeps its first line there.
enum PropertyRowMetrics {
    static let height = MacTokens.rowSingle
    static let chipInset = MacTokens.space1
    static let chipLine = height - 2 * chipInset
    /// How far a value's tone reaches before the value.
    static let toneReach: CGFloat = 6

    /// A line of a value's text.
    static var textLine: CGFloat {
        let font = MacTokens.scaledInter(MacTokens.textXs)
        return ceil(font.ascender - font.descender + font.leading)
    }

    /// What stands over and under a value's text.
    static var textInset: CGFloat { max(0, (height - textLine) / 2) }
}

extension View {
    /// A property value's chips: they fill the value column, so their
    /// ChipFlow wraps there instead of growing past the page.
    func propertyChipRow() -> some View {
        padding(.vertical, PropertyRowMetrics.chipInset)
            .frame(maxWidth: .infinity, minHeight: PropertyRowMetrics.height, alignment: .leading)
    }

    /// A property value's text or lone glyph over its column: one line sits
    /// in the row's middle, beside the field's name, and a longer text keeps
    /// its first line there and grows down.
    func propertyTextFace() -> some View {
        padding(.vertical, PropertyRowMetrics.textInset)
            .frame(maxWidth: .infinity, minHeight: PropertyRowMetrics.height, alignment: .leading)
    }

    /// A chip's words give way at their end to the × over it, so a chip
    /// under the pointer keeps its size and its neighbours their place. They
    /// fade over some letters: over less than one, a letter looked cut.
    func chipEnd(fading: Bool) -> some View {
        mask {
            HStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: fading ? MacTokens.space4 : 0)
                Color.clear.frame(width: fading ? MacTokens.space2 : 0)
            }
        }
    }
}
