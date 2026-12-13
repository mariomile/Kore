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
