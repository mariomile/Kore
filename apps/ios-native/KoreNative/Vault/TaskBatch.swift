import Foundation

/// One note just before and just after a change rewrote it, for the undo.
struct NoteRewrite: Sendable, Equatable {
    let path: String
    let before: String
    let after: String
}

/// What a change over several tasks did: the notes it rewrote and how many
/// tasks it could not find any more.
struct TaskBatch: Sendable {
    var rewrites: [NoteRewrite] = []
    var failed = 0
}

extension Vault {
    /// Runs `edit` on each task, the last of a note first: a rewritten line
    /// then never shifts one still to come, and two tasks with the same
    /// words are told apart by where they sit.
    func change(_ tasks: [TaskItem], _ edit: (TaskItem) throws -> Void) -> TaskBatch {
        var batch = TaskBatch()
        for (path, items) in Dictionary(grouping: tasks, by: \.notePath).sorted(by: { $0.key < $1.key }) {
            guard let before = try? read(path) else { batch.failed += items.count; continue }
            for item in items.sorted(by: { $0.offset > $1.offset }) {
                do { try edit(item) } catch { batch.failed += 1 }
            }
            if let after = try? read(path), after != before {
                batch.rewrites.append(NoteRewrite(path: path, before: before, after: after))
            }
        }
        return batch
    }

    /// Takes a change back, newest write first. A note edited since keeps its
    /// text and the whole undo is refused (`TaskError.stale`): taking back one
    /// half of a move would leave the task in both notes.
    func undo(_ rewrites: [NoteRewrite]) throws {
        guard try rewrites.allSatisfy({ try read($0.path) == $0.after }) else { throw TaskError.stale }
        for rewrite in rewrites.reversed() { _ = try save(rewrite.before, to: rewrite.path, base: rewrite.after) }
    }
}
