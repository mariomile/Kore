import Foundation

/// A device's outgoing deletions, decided as one set (Kore's createDeletionHold,
/// packages/core/src/sync/mass-deletion.ts). When the set is a mass deletion,
/// or Kore Cloud has already held some back, every deletion stays on the
/// device until the user says yes. Without this, batches sent one by one get
/// under the server's guard piecemeal, and a device retrying held deletions
/// passes about a hundred more each time the server's one-hour window frees
/// up: a slow wipe instead of a pause.
///
/// Unlike the Mac's, the hold is kept on disk by the engine's state, so
/// closing the app does not let the next launch send what was held.
struct DeletionHold: Equatable, Sendable {
    private(set) var holding = false

    /// Set by a host that holds every outgoing deletion, however few, until
    /// the user's yes (Kore Native for Mac: a desktop vault is the one other
    /// devices restore from, so nothing it lacks leaves without a look).
    nonisolated(unsafe) static var always = false

    init(holding: Bool = false) { self.holding = holding || Self.always }

    /// Split `writes` into what may go now and the deletions kept back.
    mutating func split<Write>(_ writes: [Write], isDeletion: (Write) -> Bool, tracked: Int) -> (send: [Write], held: [Write]) {
        let held = writes.filter(isDeletion)
        if held.isEmpty || (!holding && !CloudSyncEngine.isMassDeletion(held.count, tracked)) {
            return (writes, [])
        }
        holding = true
        return (writes.filter { !isDeletion($0) }, held)
    }

    /// Kore Cloud held deletions back: keep holding until `release`.
    mutating func hold() { holding = true }

    /// The user's yes.
    mutating func release() { holding = false }
}

/// Moving or renaming a folder deletes every path in it and creates the
/// same names elsewhere: nothing is lost, so no guard counts it (Kore's
/// `pairMoves`, packages/core/src/sync/mass-deletion.ts, Worker 0.8.7).
enum CloudMoves {
    /// The deletions in one set of writes that are half of a move: the set
    /// also creates a path new to Kore Cloud with the same file name. Each
    /// creation pairs with one deletion; deleted path → created path.
    static func pair(deleted: [String], created: [String]) -> [String: String] {
        var byName: [String: [String]] = [:]
        for path in created { byName[name(path), default: []].append(path) }
        var moves: [String: String] = [:]
        for path in deleted {
            let key = name(path)
            guard var targets = byName[key], !targets.isEmpty else { continue }
            moves[path] = targets.removeFirst()
            byName[key] = targets
        }
        return moves
    }

    /// `writes` in pushes of at most `size`, each move's deletion in the same
    /// push as its creation, so Kore Cloud sees the pair and counts no loss.
    static func batches<Write>(_ writes: [Write], size: Int, path: (Write) -> String, moves: [String: String]) -> [[Write]] {
        let paths = Set(writes.map(path))
        var deletionOf: [String: Int] = [:] // creation path → index of its deletion
        for (i, write) in writes.enumerated() {
            if let to = moves[path(write)], paths.contains(to) { deletionOf[to] = i }
        }
        let paired = Set(deletionOf.values)
        var batches: [[Write]] = [], batch: [Write] = []
        for (i, write) in writes.enumerated() where !paired.contains(i) {
            let unit = deletionOf[path(write)].map { [write, writes[$0]] } ?? [write]
            if batch.count + unit.count > size, !batch.isEmpty { batches.append(batch); batch = [] }
            batch += unit
        }
        if !batch.isEmpty { batches.append(batch) }
        return batches
    }

    private static func name(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }
}

extension Vault {
    /// Whether `path` is truly gone from this device, so its absence may be
    /// sent as a deletion: no file, no iCloud placeholder for it (an evicted
    /// note is still the user's, only not downloaded), and the vault itself
    /// reachable (a vault whose folder is unavailable lists nothing).
    func isTrulyAbsent(_ path: String) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue,
              (try? fm.contentsOfDirectory(atPath: root.path)) != nil else { return false }
        return !Vault.present(url(for: path))
    }

    /// The paths of notes iOS evicted to iCloud (`.Name.md.icloud`).
    func evictedNotePaths() -> Set<String> {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsPackageDescendants]) else { return [] }
        let rootPath = root.standardizedFileURL.path
        var paths = Set<String>()
        for case let url as URL in walker {
            let name = url.lastPathComponent
            if name == ".trash" || name == ".git" { walker.skipDescendants(); continue }
            guard let logical = Self.evictedName(name), logical.lowercased().hasSuffix(".md") else { continue }
            let folder = String(url.deletingLastPathComponent().standardizedFileURL.path.dropFirst(rootPath.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            paths.insert(folder.isEmpty ? logical : folder + "/" + logical)
        }
        return paths
    }

    /// `.Name.md.icloud` names `Name.md`; anything else nil.
    static func evictedName(_ name: String) -> String? {
        guard name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > ".x.icloud".count - 1 else { return nil }
        let logical = String(name.dropFirst().dropLast(".icloud".count))
        return logical.isEmpty ? nil : logical
    }
}
