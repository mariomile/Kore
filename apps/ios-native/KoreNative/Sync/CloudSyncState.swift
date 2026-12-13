import CryptoKit
import Foundation

/// What two-way sync remembers (sync-state.ts): the change-feed cursor and,
/// for every note, the last text this iPhone and Kore Cloud agreed on with
/// its version. That text is the base of the three-way merge, and comparing
/// against it tells this device's own echo from a real change.
///
/// Kept in Application Support, never in the vault: a small index file,
/// rewritten once per sync, and one file per agreed text, written only when
/// that note changes. Losing it is safe: the next sync starts from the feed.
final class CloudSyncState {
    struct Entry: Codable {
        var version: Int
        /// The file's mtime (ms) when it last held the agreed text; 0 unknown.
        var modifiedMs: Int64
    }

    /// An agreed note: its version, mtime and text.
    struct Synced {
        let version: Int
        let modifiedMs: Int64
        let source: String
    }

    private struct Index: Codable {
        var cursor = 0
        var notes: [String: Entry] = [:]
    }

    private let folder: URL
    private var index: Index
    private var dirty = false

    /// State for one Worker and one vault folder: a different Kore Cloud, or
    /// another vault on this device (switched to, or opened from iCloud),
    /// starts fresh, as a first sync that only pulls and merges. State of one
    /// vault read against another took every note it lacked for a deletion.
    convenience init(for access: CloudAccess, vault: URL) {
        self.init(folder: Self.folder(for: access, vault: vault))
    }

    /// Where the state of `vault` with this Worker lives. The vault is named
    /// by its path under the app's home (`~/Documents/…`), so an update that
    /// moves the app's container keeps it; an iCloud vault by its full path.
    static func folder(for access: CloudAccess, vault: URL) -> URL {
        let path = vault.resolvingSymlinksInPath().standardizedFileURL.path
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL.path
        let key = path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
        return root.appendingPathComponent(digest(access.url + "|" + access.deviceId + "|" + key), isDirectory: true)
    }

    /// State kept in `folder` (tests use a temporary one).
    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent("base"), withIntermediateDirectories: true)
        index = (try? JSONDecoder().decode(Index.self, from: Data(contentsOf: folder.appendingPathComponent("index.json")))) ?? Index()
    }

    var cursor: Int { index.cursor }
    var count: Int { index.notes.count }
    var paths: Dictionary<String, Entry>.Keys { index.notes.keys }

    func entry(_ path: String) -> Entry? { index.notes[path] }

    func synced(_ path: String) -> Synced? {
        guard let entry = index.notes[path] else { return nil }
        let source = (try? String(contentsOf: baseFile(path), encoding: .utf8)) ?? ""
        return Synced(version: entry.version, modifiedMs: entry.modifiedMs, source: source)
    }

    func setCursor(_ seq: Int) {
        index.cursor = seq
        dirty = true
    }

    func remember(_ path: String, version: Int, source: String, modifiedMs: Int64) {
        index.notes[path] = Entry(version: version, modifiedMs: modifiedMs)
        try? source.write(to: baseFile(path), atomically: true, encoding: .utf8)
        dirty = true
    }

    /// The same agreed text, now at this mtime: launch scans skip the file.
    func remember(_ path: String, modifiedMs: Int64) {
        index.notes[path]?.modifiedMs = modifiedMs
        dirty = true
    }

    func forget(_ path: String) {
        index.notes[path] = nil
        try? FileManager.default.removeItem(at: baseFile(path))
        dirty = true
    }

    /// Whether outgoing deletions are held until the user's yes (DeletionHold),
    /// kept as its own small file so a relaunch keeps holding.
    var holdingDeletions: Bool {
        get { FileManager.default.fileExists(atPath: folder.appendingPathComponent("holding-deletions").path) }
        set {
            let flag = folder.appendingPathComponent("holding-deletions")
            if newValue { try? Data().write(to: flag, options: .atomic) } else { try? FileManager.default.removeItem(at: flag) }
        }
    }

    func save() {
        guard dirty, let data = try? JSONEncoder().encode(index) else { return }
        try? data.write(to: folder.appendingPathComponent("index.json"), options: .atomic)
        dirty = false
    }

    /// Forgets everything for every Kore Cloud (disconnecting this iPhone).
    static func eraseAll() {
        try? FileManager.default.removeItem(at: root)
    }

    private func baseFile(_ path: String) -> URL {
        folder.appendingPathComponent("base").appendingPathComponent(Self.digest(path))
    }

    private static let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("KoreCloud", isDirectory: true)

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
