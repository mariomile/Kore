import SwiftUI

/// The rows of a list that can be long: the first ones at once, the rest a
/// batch a frame, so no turn of the main thread lays them all out (150 took
/// 255 ms in one turn on the Mac).
struct BatchedRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row
    @State private var drawn = BatchedRowsSize.batch

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
