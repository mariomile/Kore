import Foundation

/// Collection row events for automations (Tauri's agent-routines-runner
/// handleIndexApplied): a note of a watched type that arrives from outside
/// (an agent, Obsidian, git, Kore Cloud) is a row created when it was not a
/// row of that type before, and a row updated when it was. Kore Native's own
/// edits move the rows it remembers but never fire, as Tauri skips its own
/// writes, so a routine never runs again on what it wrote itself.
@MainActor
final class RoutineEvents {
    struct Change: Equatable, Sendable {
        let event: Routine.Event
        /// Folded, as `Routine.foldTag`.
        let tag: String
        let path: String
    }

    /// Set on a `.koreNoteChangedOnDisk` post for a change another app made.
    nonisolated static let arrivedKey = "kore.routines.arrived"
    /// Long enough for the list to have read a saved note's tags again.
    static let settleDelay: Duration = .milliseconds(1500)

    /// Whether a note posted as changed now is one Kore Cloud is writing.
    var fromCloud: () -> Bool = { false }

    private weak var store: VaultStore?
    private var fire: ([Change]) -> Void = { _ in }
    /// The rows of each watched type as last seen, by folded tag.
    private var rows: [String: Set<String>] = [:]
    private var arrived: Set<String> = []
    private var settling: Task<Void, Never>?
    private var listening: NSObjectProtocol?

    func attach(_ store: VaultStore, fire: @escaping ([Change]) -> Void) {
        self.store = store
        self.fire = fire
        rows = [:]
        arrived = []
        settling?.cancel()
        guard listening == nil else { return }
        listening = NotificationCenter.default.addObserver(forName: .koreNoteChangedOnDisk, object: nil, queue: .main) { [weak self] note in
            guard let path = note.object as? String else { return }
            let outside = note.userInfo?[Self.arrivedKey] as? Bool == true
            MainActor.assumeIsolated {
                guard let self, outside || self.fromCloud() else { return }
                self.arrived.insert(path)
                self.settleSoon()
            }
        }
    }

    /// The types the enabled event routines watch; a new one starts from
    /// its rows as they are now.
    func watch(_ tags: Set<String>) {
        guard let store else { return }
        rows = rows.filter { tags.contains($0.key) }
        for tag in tags where rows[tag] == nil { rows[tag] = Set(store.members(of: tag)) }
    }

    /// Any change the list took in (Kore Native's own saves included):
    /// the remembered rows follow it.
    func localChange() {
        guard !rows.isEmpty else { return }
        settleSoon()
    }

    private func settleSoon() {
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: Self.settleDelay)
            guard !Task.isCancelled else { return }
            self?.settle()
        }
    }

    private func settle() {
        guard let store else { return }
        let heard = arrived
        arrived = []
        let now = Dictionary(uniqueKeysWithValues: rows.keys.map { ($0, Set(store.members(of: $0))) })
        let changes = Self.changes(before: rows, now: now, arrived: heard)
        rows = now
        if !changes.isEmpty { fire(changes) }
    }

    /// Tauri's collectionEventKind for each arrived note and watched type:
    /// leaving a type is no event; only rows that are members now fire.
    nonisolated static func changes(before: [String: Set<String>], now: [String: Set<String>], arrived: Set<String>) -> [Change] {
        var changes: [Change] = []
        for tag in now.keys.sorted() {
            let rows = now[tag] ?? [], was = before[tag] ?? []
            for path in arrived.sorted() where rows.contains(path) {
                changes.append(Change(event: was.contains(path) ? .rowUpdated : .rowCreated, tag: tag, path: path))
            }
        }
        return changes
    }
}
