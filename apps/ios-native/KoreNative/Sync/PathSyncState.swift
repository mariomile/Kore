import Foundation

/// What a device and Kore Cloud last agreed on for one path.
protocol PathSyncEntry: Codable {
    var version: Int { get set }
    /// The file's mtime (ms) when it last held what was agreed; 0 unknown.
    var modifiedMs: Int64 { get set }
}

/// The record of one kind of path, notes or files, as it is on disk. What a
/// record gained over time is optional: an older one has none of it.
protocol PathSyncIndex: Codable {
    associatedtype Entry: PathSyncEntry
    init()
    var cursor: Int { get set }
    var entries: [String: Entry] { get set }
    /// Writes Kore Cloud refused, by path, with its reason.
    var refused: [String: String]? { get set }
    /// The first pull: true while under way, false once ended, nil before it began (and in older records).
    var joining: Bool? { get set }
    /// Every path is in Kore's one spelling (VaultPath.canonical). Older records mixed two.
    var oneSpelling: Bool? { get set }
}

/// What two-way sync remembers of notes (`CloudSyncState`) or of files
/// (`CloudFileState`): the change feed's cursor and what was last agreed on
/// for every path. Kept in Application Support, never in the vault: a record
/// rewritten once per sync, and two small files beside it for a held deletion.
class PathSyncState<Index: PathSyncIndex> {
    let file: URL
    var index: Index
    var dirty = false
    private var hold: SyncFlag
    private let pause: URL
    private let label: String

    init(_ index: Index?, file: URL, hold: URL, pause: URL, label: String) {
        self.file = file
        self.index = index ?? Index()
        self.hold = SyncFlag(file: hold)
        self.pause = pause
        self.label = label
        if self.index.oneSpelling != true {
            useOneSpelling()
            self.index.oneSpelling = true
            dirty = true
        }
    }

    /// Records from before paths had one spelling. An accented path's version
    /// may be that of a second copy Kore Cloud held under the other spelling,
    /// so it says nothing about the path's own: 0 makes the next sync ask.
    func useOneSpelling() {
        for (path, agreed) in index.entries where VaultPath.hasTwoSpellings(path) {
            var entry = agreed
            (entry.version, entry.modifiedMs) = (0, 0)
            index.entries[path] = nil
            index.entries[VaultPath.canonical(path)] = entry
        }
    }

    var cursor: Int { index.cursor }
    var count: Int { index.entries.count }
    var paths: Dictionary<String, Index.Entry>.Keys { index.entries.keys }

    func entry(_ path: String) -> Index.Entry? { index.entries[path] }

    /// A check that finds nothing new brings the same cursor back, every few
    /// seconds: the record of every path is not written again for it.
    func setCursor(_ seq: Int) {
        guard seq != index.cursor else { return }
        index.cursor = seq
        dirty = true
    }

    func forget(_ path: String) {
        index.entries[path] = nil
        dirty = true
    }

    /// Writes Kore Cloud refused, with its reason (empty when none).
    var refused: [String: String] { index.refused ?? [:] }

    /// Kore Cloud didn't take `path`: it stays listed, with this reason, until a sync sends it.
    func refuse(_ path: String, _ reason: String) { setRefusal(path, reason) }

    /// `path` went up, or has nothing left to send: off the list.
    func clearRefusal(_ path: String) { setRefusal(path, nil) }

    private func setRefusal(_ path: String, _ reason: String?) {
        guard index.refused?[path] != reason else { return }
        var refused = index.refused ?? [:]
        refused[path] = reason
        index.refused = refused.isEmpty ? nil : refused
        dirty = true
    }

    /// Whether this device is still on its first pull from this Kore Cloud,
    /// a closed app included: until it ends, a path with no agreed version
    /// may be an old copy. After it, that path was born here, also when
    /// Kore Cloud was still empty and the cursor never moved.
    var joining: Bool {
        get { index.joining ?? false }
        set {
            guard newValue != index.joining else { return }
            index.joining = newValue
            dirty = true
        }
    }

    /// Whether this device has yet to begin its first pull.
    var hasNeverJoined: Bool { index.joining == nil && cursor == 0 }

    /// Whether outgoing deletions are held until the user's yes (DeletionHold),
    /// kept as its own small file so a relaunch keeps holding.
    var holdingDeletions: Bool {
        get { hold.isOn }
        set { hold.isOn = newValue }
    }

    /// The pause the last sync ended on, which the user's yes answers: kept
    /// on disk so a yes after a relaunch confirms what was shown, no more.
    var lastPause: CloudSyncEngine.Paused? {
        get { (try? Data(contentsOf: pause)).flatMap { try? JSONDecoder().decode(CloudSyncEngine.Paused.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) { try? data.write(to: pause, options: .atomic) } else { try? FileManager.default.removeItem(at: pause) }
        }
    }

    /// Writes the record when it changed. False when it could not be
    /// written: it stays dirty, so the next save tries again.
    @discardableResult
    func save() -> Bool {
        SyncStateFile.save(index, to: file, dirty: &dirty, label: label)
    }
}
