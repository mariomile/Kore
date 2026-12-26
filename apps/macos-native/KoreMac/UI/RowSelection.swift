import AppKit

/// A list's selected rows (use-list-selection.ts), over their ids in the
/// order they show. `anchor` is the end a ⇧ gesture keeps, `cursor` the end
/// it moves. A table opens a plainly clicked note; Tasks selects the row.
struct RowSelection: Equatable {
    private(set) var ids: Set<String> = []
    private(set) var anchor: String?
    private(set) var cursor: String?

    var isEmpty: Bool { ids.isEmpty }
    var count: Int { ids.count }
    /// The one selected row, when there is only one.
    var sole: String? { ids.count == 1 ? ids.first : nil }
    /// The row the next gesture starts from.
    var active: String? { cursor ?? anchor }
    func contains(_ id: String) -> Bool { ids.contains(id) }

    /// Applies a click with these modifiers: ⌘ toggles a row, ⇧ takes the run
    /// from the anchor. A plain click lets the selection go and answers false
    /// (it was no selection gesture: the row may open).
    mutating func click(_ id: String, order: [String], flags: NSEvent.ModifierFlags) -> Bool {
        if flags.contains(.command) {
            if ids.remove(id) == nil { ids.insert(id) }
            anchor = id
            cursor = id
            return true
        }
        if flags.contains(.shift) {
            extend(to: id, order: order)
            return true
        }
        clear()
        return false
    }

    /// This row alone.
    mutating func select(_ id: String) {
        ids = [id]
        anchor = id
        cursor = id
    }

    mutating func selectAll(_ order: [String]) {
        guard let first = order.first else { return }
        ids = Set(order)
        anchor = first
        cursor = order.last
    }

    mutating func clear() { self = RowSelection() }

    /// ↑ and ↓: the row `step` away from the active one, alone; with ⇧ the
    /// run from the anchor to it. With none active, the list's first or last.
    mutating func move(_ step: Int, extending: Bool, order: [String]) {
        guard !order.isEmpty else { return }
        let from = active.flatMap(order.firstIndex(of:))
        let to = from.map { min(max($0 + step, 0), order.count - 1) } ?? (step > 0 ? 0 : order.count - 1)
        if extending { extend(to: order[to], order: order) } else { select(order[to]) }
    }

    /// The run from the anchor to `id`, in place of the run it had; rows ⌘
    /// picked outside it stay.
    private mutating func extend(to id: String, order: [String]) {
        guard let from = anchor.flatMap(order.firstIndex(of:)), let to = order.firstIndex(of: id) else { return select(id) }
        if let last = cursor.flatMap(order.firstIndex(of:)) { ids.subtract(order[min(from, last)...max(from, last)]) }
        ids.formUnion(order[min(from, to)...max(from, to)])
        cursor = id
    }

    /// Rows whose ids changed keep their place in the selection; a row with
    /// no new id leaves it.
    mutating func rename(_ name: (String) -> String?) {
        ids = Set(ids.compactMap(name))
        anchor = anchor.flatMap(name)
        cursor = cursor.flatMap(name)
    }

    /// Only the rows the view still shows (a filter or a move can take some away).
    func kept(in order: [String]) -> [String] { order.filter(ids.contains) }
}
