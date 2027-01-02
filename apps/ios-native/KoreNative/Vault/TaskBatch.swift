import Foundation

/// What a change over several tasks did: what it wrote, one record a note
/// unless another writer came in between, and how many tasks it could not
/// change.
struct TaskBatch: Sendable {
    private(set) var changes: [NoteChange] = []
    private(set) var failed = 0
    /// Why the first of those was not changed.
    private(set) var refusal: Error?
    /// That one is no longer as it was; anything else is the note's own trouble.
    var isStale: Bool { if case Vault.TaskError.stale? = refusal { true } else { false } }

    mutating func refuse(_ error: Error) {
        failed += 1
        refusal = refusal ?? error
    }

    mutating func add(_ change: NoteChange) {
        if change.isEmpty { return }
        guard let last = changes.last, last.path == change.path, last.after == change.before else { return changes.append(change) }
        changes[changes.count - 1] = NoteChange(path: last.path, before: last.before, after: change.after)
    }
}

extension Vault {
    /// Runs `edit` on each task, the last of a note first: a rewritten line
    /// then never shifts one still to come, and two tasks with the same
    /// words are told apart by where they sit.
    func change(_ tasks: [TaskItem], _ edit: (TaskItem) throws -> NoteChange) -> TaskBatch {
        var batch = TaskBatch()
        for item in tasks.sorted(by: { ($0.notePath, $1.offset) < ($1.notePath, $0.offset) }) {
            do { batch.add(try edit(item)) } catch { batch.refuse(error) }
        }
        return batch
    }
}
