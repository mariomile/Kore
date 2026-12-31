import Foundation

/// What Tasks did to a row, ahead of the list that reads the task's note again.
struct RowState: Equatable {
    /// Ticked and still on screen: the task as it was, for the reload after the save no longer lists it.
    struct Tick: Equatable {
        let task: TaskItem
        /// The id of the row it sat under, nil for the first: it goes back in there, so it never jumps.
        let above: TaskItem.ID?
    }

    var tick: Tick?
    /// Archived or given another day, as it was then: hidden while it is still listed so, and
    /// shown again where it belongs once the list has read its note.
    var left: TaskItem?
    /// On its way to another day: shown nowhere until it lands.
    var isFlying = false

    func hides(_ task: TaskItem) -> Bool { isFlying || left?.raw == task.raw }

    /// `listed` with the ticked ones still in the place they were ticked in,
    /// minus those that already left.
    static func rows(_ listed: [TaskItem], _ states: [TaskItem.ID: RowState]) -> [TaskItem] {
        var rows = listed.filter { states[$0.id]?.tick == nil }
        var waiting = states.values.compactMap(\.tick).sorted { $0.task.id < $1.task.id }
        // A ticked row can sit under another ticked row: place in passes.
        while !waiting.isEmpty {
            let before = waiting.count
            waiting.removeAll { tick in
                guard let above = tick.above else {
                    rows.insert(tick.task, at: 0)
                    return true
                }
                guard let index = rows.firstIndex(where: { $0.id == above }) else { return false }
                rows.insert(tick.task, at: index + 1)
                return true
            }
            if waiting.count == before { rows += waiting.map(\.task); break }
        }
        return rows.filter { states[$0.id]?.hides($0) != true }
    }

    /// Once `listed` was read again: a row that left and is listed so no more has nothing to hide.
    static func settled(_ states: [TaskItem.ID: RowState], in listed: [TaskItem]) -> [TaskItem.ID: RowState] {
        let gone = states.filter { id, state in
            guard let left = state.left else { return false }
            return !listed.contains { $0.id == id && $0.raw == left.raw }
        }
        return states.merging(gone.mapValues { RowState(tick: $0.tick, isFlying: $0.isFlying) }) { $1 }.filter { $1 != RowState() }
    }
}
