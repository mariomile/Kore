import Foundation

/// The note saves on their way to disk, whichever editor queued them, even
/// one closed since. A rename, move or delete waits for them here: a save
/// that lands after its file moved would write the note again at the old path.
@MainActor
final class NoteWrites {
    static let shared = NoteWrites()
    private var pending: [String: Int] = [:]
    private var waits: [Wait] = []

    /// One `settled` call: the files it covers whose last save failed.
    private final class Wait {
        let covers: (String) -> Bool
        var failed: Set<String> = []
        var done: CheckedContinuation<Bool, Never>?
        init(_ covers: @escaping (String) -> Bool) { self.covers = covers }
    }

    /// How many `settled` calls are waiting.
    var waiting: Int { waits.count }

    func began(_ file: URL) { pending[file.path, default: 0] += 1 }

    /// Every wait hears each result here, before any of them resumes: two
    /// saves ending in one turn both count, and a later save of the same
    /// file decides it, never one of another file.
    func ended(_ file: URL, landed: Bool) {
        let path = file.path, left = (pending[path] ?? 0) - 1
        pending[path] = left > 0 ? left : nil
        for wait in waits where wait.covers(path) {
            if landed { wait.failed.remove(path) } else { wait.failed.insert(path) }
        }
        let over = waits.filter { wait in !pending.keys.contains(where: wait.covers) }
        waits.removeAll { wait in over.contains { $0 === wait } }
        for wait in over { wait.done?.resume(returning: wait.failed.isEmpty) }
    }

    /// Waits for the saves of `file`, or of every note in it when it is a
    /// folder. False when the last save of any of them did not reach the disk.
    func settled(_ file: URL) async -> Bool {
        let root = file.path
        let wait = Wait { $0 == root || $0.hasPrefix(root + "/") }
        guard pending.keys.contains(where: wait.covers) else { return true }
        return await withCheckedContinuation { done in
            wait.done = done
            waits.append(wait)
        }
    }
}
