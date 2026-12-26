import SwiftUI

/// The rows of a list that can be long: the first ones at once, the rest a
/// batch a frame, so no turn of the main thread lays them all out (150 took
/// 255 ms in one turn on the Mac).
struct BatchedRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row
    @State private var drawn = BatchedRowsSize.batch

    var body: some View {
        RowStack {
            ForEach(items.prefix(drawn), content: row)
        }
        .task(id: items.count) {
            while drawn < items.count {
                try? await Task.sleep(for: .milliseconds(16))
                if Task.isCancelled { return }
                drawn += BatchedRowsSize.batch
            }
        }
    }
}

private enum BatchedRowsSize { static let batch = 12 }

/// Rows under each other, each as tall as it asks to be at the list's width.
/// A `VStack` first measures every row at its least and its greatest height, to
/// share out the room there is; a list on a page that scrolls has none to share.
private struct RowStack: Layout {
    /// The rows' sizes at the last width asked for: whoever holds the list asks
    /// for the same width at several heights.
    struct Cache {
        var width: CGFloat?
        var rows: [CGSize]?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let rows = sizes(of: subviews, width: proposal.width, cache: &cache)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.reduce(0) { $0 + $1.height })
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var top = bounds.minY
        for (row, size) in zip(subviews, sizes(of: subviews, width: proposal.width, cache: &cache)) {
            row.place(at: CGPoint(x: bounds.minX, y: top), proposal: ProposedViewSize(width: proposal.width, height: nil))
            top += size.height
        }
    }

    private func sizes(of subviews: Subviews, width: CGFloat?, cache: inout Cache) -> [CGSize] {
        if let rows = cache.rows, cache.width == width { return rows }
        let rows = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
        cache = Cache(width: width, rows: rows)
        return rows
    }
}
