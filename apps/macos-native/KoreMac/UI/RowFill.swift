import Foundation

/// A table opens with its titles, then its rows get their cells a few at a
/// time, one batch per frame: a screenful of cells at once held the main
/// thread for more than 100 ms. Once the first screenful is in, a row that
/// scrolls in comes whole.
@MainActor
final class RowFill {
    private(set) var done = false
    private var waiting: [() -> Void] = []
    private var started = false
    private var running = false
    private static let batch = 6

    /// The values are read: cells filled before would be drawn twice.
    func start() {
        guard !started else { return }
        started = true
        next()
    }

    func add(_ row: @escaping () -> Void) {
        waiting.append(row)
        next()
    }

    private func next() {
        guard started, !running else { return }
        running = true
        ActionSignpost.afterCommit { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.step() }
        }
    }

    private func step() {
        running = false
        let rows = waiting.prefix(Self.batch)
        waiting.removeFirst(rows.count)
        rows.forEach { $0() }
        if waiting.isEmpty { done = true } else { next() }
    }
}
