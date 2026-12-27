import SwiftUI

/// The sizes and places of a month's tiles, known before any is drawn.
struct MonthTileGrid {
    let tile: CGSize
    private let size: CGSize

    init(size: CGSize, rows: Int) {
        self.size = size
        let gap = MacTokens.space2
        let count = CGFloat(max(1, rows))
        tile = CGSize(width: max(0, (size.width - 6 * gap) / 7),
                      height: max(0, (size.height - (count - 1) * gap) / count))
    }

    func index(at point: CGPoint) -> Int? {
        guard CGRect(origin: .zero, size: size).contains(point) else { return nil }
        let strideX = tile.width + MacTokens.space2, strideY = tile.height + MacTokens.space2
        let column = Int(point.x / strideX), row = Int(point.y / strideY)
        guard point.x - CGFloat(column) * strideX < tile.width,
              point.y - CGFloat(row) * strideY < tile.height else { return nil }
        return row * 7 + column
    }

    static func minimumHeight(rows: Int) -> CGFloat {
        CGFloat(rows) * 52 + CGFloat(max(0, rows - 1)) * MacTokens.space2
    }
}

/// A month reads the frontmatter of the entire vault for its "notes made"
/// counts. Rapid pinches share one read, including while it is still running.
@MainActor
final class MonthDigestCache {
    private struct Version: Equatable {
        let revision: Int
        let notes: Int
        let tasks: Int
        let calendar: Calendar

        @MainActor init(_ store: VaultStore) {
            revision = store.revision
            notes = store.notesVersion
            tasks = store.tasksVersion
            calendar = DateDisplay.calendar
        }
    }

    private weak var owner: VaultStore?
    private var version: Version?
    private var ready: [Date: [Date: DayDigest]] = [:]
    private var pending: [Date: Task<[Date: DayDigest], Never>] = [:]

    func cached(_ month: Date, in store: VaultStore) -> [Date: DayDigest]? {
        guard owner === store, version == Version(store) else { return nil }
        return ready[month]
    }

    func read(_ month: Date, in store: VaultStore) async -> [Date: DayDigest] {
        let requested = Version(store)
        if owner !== store || version != requested {
            owner = store
            version = requested
            ready.removeAll()
            pending.removeAll()
        }
        if let result = ready[month] { return result }
        if let read = pending[month] { return await read.value }
        let vault = store.vault, layout = store.daily, tasks = store.tasks ?? [], notes = store.notes
        let read = Task.detached(priority: .userInitiated) {
            let days = MonthGrid.weeks(of: month, calendar: requested.calendar).flatMap { $0 }
            return vault.dayDigests(days, layout: layout, openTasks: tasks, notes: notes, calendar: requested.calendar)
        }
        pending[month] = read
        let result = await read.value
        if owner === store, version == requested {
            pending[month] = nil
            ready[month] = result
        }
        return result
    }
}
