import CryptoKit
import Foundation

/// Vaults made before 0.3.29 are in the app's Documents, where the share
/// sheet and the widgets cannot read: they move to the shared storage, once
/// (Mario, 2026-12-18). Nothing is deleted. The copy is checked file by file,
/// and the one step that counts is the last, a rename: the old folder becomes
/// the backup, in Files. Until then the vault opens from Documents
/// (`VaultLibrary.deviceRoot`), so a move cut short anywhere starts over.
enum VaultMove {
    static let backups = "Backups (not in use)"

    /// The folders still in Documents, as `VaultEntry.folder` has them.
    static func pending(base: URL = VaultLibrary.localBase, documents: URL = VaultLibrary.documents) -> [String] {
        guard base != documents else { return [] }
        return VaultLibrary.deviceVaults(base: documents, documents: documents).map(\.folder)
    }

    /// Moves one vault. `carry` copies what is kept outside the vault under
    /// its path and answers the old records; a throw anywhere leaves the vault
    /// where it was, and no half move behind.
    static func run(_ folder: String, base: URL = VaultLibrary.localBase, documents: URL = VaultLibrary.documents,
                    carry: (_ old: URL, _ new: URL) throws -> [URL]) throws {
        let fm = FileManager.default
        let old = documents.appendingPathComponent(folder, isDirectory: true), new = base.appendingPathComponent(folder, isDirectory: true)
        let copy = base.appendingPathComponent("Moving", isDirectory: true)
        // What a move cut short left half copied.
        if fm.fileExists(atPath: copy.path) { try fm.removeItem(at: copy) }
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        var made = copy
        let records: [URL]
        do {
            try fm.copyItem(at: old, to: copy)
            guard try contents(of: copy) == contents(of: old) else { throw CocoaError(.fileWriteUnknown) }
            // A signed build's older copy of this vault steps aside.
            if fm.fileExists(atPath: new.path) { try setAside(new, in: base.appendingPathComponent("Replaced", isDirectory: true)) }
            try fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: copy, to: new)
            made = new
            records = try carry(old, new)
            try setAside(old, in: documents.appendingPathComponent(backups, isDirectory: true))
        } catch {
            if fm.fileExists(atPath: old.path) { try? fm.removeItem(at: made) }
            throw error
        }
        // A folder put back at the old place syncs from scratch, which only
        // merges: with this record its missing notes would read as deletions.
        for record in records { try? fm.removeItem(at: record) }
    }

    private static func setAside(_ vault: URL, in folder: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let day = Date.now.formatted(.iso8601.year().month().day())
        var place = folder.appendingPathComponent("\(vault.lastPathComponent) \(day)", isDirectory: true), n = 2
        while fm.fileExists(atPath: place.path) {
            place = folder.appendingPathComponent("\(vault.lastPathComponent) \(day) \(n)", isDirectory: true)
            n += 1
        }
        try fm.moveItem(at: vault, to: place)
    }

    /// Every file, hidden ones too, by its path in the vault.
    private static func contents(of root: URL) throws -> [String: String] {
        let fm = FileManager.default
        var found: [String: String] = [:]
        for path in try fm.subpathsOfDirectory(atPath: root.path) {
            try autoreleasepool {
                let url = root.appendingPathComponent(path)
                switch try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType {
                case .typeDirectory: found[path] = "folder"
                case .typeSymbolicLink: found[path] = try "link " + fm.destinationOfSymbolicLink(atPath: url.path)
                default: found[path] = try SHA256.hash(data: Data(contentsOf: url, options: .mappedIfSafe)).description
                }
            }
        }
        return found
    }

    /// What sync last agreed on, kept under the vault's path: without it the
    /// next sync would start over. Read before the move starts, with the
    /// iPhone unlocked: locked, the pairing reads as none.
    struct Records: Sendable {
        var cloud: CloudAccess?
        var github: GitHubLink?
        /// The path the open vault last had.
        var last: String?

        func carry(from old: URL, to new: URL) throws -> [URL] {
            var records: [URL] = []
            if let cloud {
                records.append(try replace(CloudSyncState.folder(for: cloud, vault: new), with: CloudSyncState.folder(for: cloud, vault: old)))
            }
            if let github {
                // Its record has the whole path, and an update changes the app's
                // container: the path this vault last opened at is the one.
                let tail = "/Documents/" + old.path.components(separatedBy: "/Documents/").dropFirst().joined(separator: "/Documents/")
                let before = last.flatMap { $0.hasSuffix(tail) ? URL(fileURLWithPath: $0, isDirectory: true) : nil } ?? old
                records.append(try replace(GitHubSyncState.folder(for: github, vault: new), with: GitHubSyncState.folder(for: github, vault: before)))
            }
            return records
        }

        /// The old record, or none: never one of another copy of the vault,
        /// which would take the notes that copy lacked for deletions.
        private func replace(_ record: URL, with old: URL) throws -> URL {
            let fm = FileManager.default
            if fm.fileExists(atPath: record.path) { try fm.removeItem(at: record) }
            if fm.fileExists(atPath: old.path) { try fm.copyItem(at: old, to: record) }
            return old
        }
    }
}
