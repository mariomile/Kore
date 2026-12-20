import Foundation

/// The note saves on their way to disk, whichever editor queued them, even
/// one closed since. A rename, move or delete waits for them here: a save
/// that lands after its file moved would write the note again at the old path.
@MainActor
final class NoteWrites {
    static let shared = NoteWrites()
    private var pending: [String: Int] = [:]
    private var waiting: [CheckedContinuation<(path: String, landed: Bool), Never>] = []

    func began(_ file: URL) { pending[file.path, default: 0] += 1 }

    func ended(_ file: URL, landed: Bool) {
        let path = file.path, left = (pending[path] ?? 0) - 1
        pending[path] = left > 0 ? left : nil
        let woken = waiting
        waiting = []
        woken.forEach { $0.resume(returning: (path, landed)) }
    }

    /// Waits for the saves of `file`, or of every note in it when it is a
    /// folder. False when the last save of any of them did not reach the disk.
    func settled(_ file: URL) async -> Bool {
        let root = file.path
        let inside = { (path: String) in path == root || path.hasPrefix(root + "/") }
        var failed: Set<String> = []
        while pending.keys.contains(where: inside) {
            let save = await withCheckedContinuation { waiting.append($0) }
            guard inside(save.path) else { continue }
            if save.landed { failed.remove(save.path) } else { failed.insert(save.path) }
        }
        return failed.isEmpty
    }
}
