import CryptoKit
import Foundation

/// What two-way sync remembers (sync-state.ts): the change-feed cursor and,
/// for every note, the last text this iPhone and Kore Cloud agreed on with
/// its version. That text is the base of the three-way merge, and comparing
/// against it tells this device's own echo from a real change.
///
/// Kept in Application Support, never in the vault: a small index file,
/// rewritten once per sync, and one file per agreed text, written only when
/// that note changes. Losing it is safe: the next sync starts from the feed,
/// infers no deletion, and asks before trashing many notes here.
final class CloudSyncState {
    struct Entry: Codable {
        var version: Int
        /// The file's mtime (ms) when it last held the agreed text; 0 unknown.
        var modifiedMs: Int64
        /// True while Kore Cloud holds no note here: it was deleted there at
        /// `version` and stays on this device. Optional: older indexes have none.
        var isGone: Bool?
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
        /// Changes that arrived while their file could not be read (not
        /// downloaded, not UTF-8): applied again on the next sync, never lost
        /// behind the cursor. Optional: older indexes have none.
        var deferred: [String: CloudChange]?
        /// Writes Kore Cloud refused, by path, with its reason. Optional: older indexes have none.
        var refused: [String: String]?
        /// The first pull: true while under way, false once ended, nil before it began (and in older indexes).
        var joining: Bool?
        /// Deletions sent and not answered yet, by path, with the version each deletes. Optional: older indexes have none.
        var leaving: [String: Int]?
        /// Every path is in Kore's one spelling (VaultPath.canonical). Optional: older indexes mixed two.
        var oneSpelling: Bool?
    }

    private let folder: URL
    private var index: Index
    private var dirty = false
    private var hold: SyncFlag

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
        hold = SyncFlag(file: folder.appendingPathComponent("holding-deletions"))
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent("base"), withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("index.json")
        if let data = try? Data(contentsOf: file) {
            if let decoded = try? JSONDecoder().decode(Index.self, from: data) {
                index = decoded
            } else {
                // Unreadable: kept aside to look at, and sync starts fresh (safe, see above).
                try? FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("index.unreadable-\(Int(Date().timeIntervalSince1970)).json"))
                print("[kore-native] Kore Cloud sync record unreadable, starting fresh")
                index = Index()
            }
        } else {
            index = Index()
        }
        if index.oneSpelling != true { useOneSpelling() }
    }

    /// Records from before paths had one spelling. An accented note's version
    /// may be that of a second copy Kore Cloud held under the other spelling,
    /// so it says nothing about the note's own: 0 makes the next sync ask.
    /// The text agreed under the note's own spelling stays as the merge base.
    /// The other spelling's is no base for it: what the note never had would
    /// look deleted.
    private func useOneSpelling() {
        for path in index.notes.keys.filter(VaultPath.hasTwoSpellings) {
            index.notes[path] = nil
            index.notes[VaultPath.canonical(path)] = Entry(version: 0, modifiedMs: 0)
        }
        let waiting = index.deferred ?? [:]
        index.deferred = nil
        waiting.values.forEach(deferChange)
        index.oneSpelling = true
        dirty = true
    }

    var cursor: Int { index.cursor }
    var count: Int { index.notes.count }
    var paths: Dictionary<String, Entry>.Keys { index.notes.keys }

    func entry(_ path: String) -> Entry? { index.notes[path] }

    /// Nil when the agreed text is gone too: an empty base would make every
    /// line look new on both sides.
    func synced(_ path: String) -> Synced? {
        guard let entry = index.notes[path], let source = try? String(contentsOf: baseFile(path), encoding: .utf8) else { return nil }
        return Synced(version: entry.version, modifiedMs: entry.modifiedMs, source: source)
    }

    /// The text to merge `path` from. Empty for a note born on both sides;
    /// nil when it was shared and the text is not known (`useOneSpelling`).
    func mergeBase(_ path: String) -> String? {
        synced(path)?.source ?? (entry(path)?.version == 0 ? nil : "")
    }

    /// The last text seen in a second copy, by its own spelling: the base its next change is merged from.
    func twinText(_ path: String) -> String? { try? String(contentsOf: baseFile(path), encoding: .utf8) }

    func rememberTwin(_ path: String, _ source: String?) throws {
        if let source { try source.write(to: baseFile(path), atomically: true, encoding: .utf8) } else { try? FileManager.default.removeItem(at: baseFile(path)) }
    }

    /// Kept before a new note goes up: Kore Cloud may take it and its answer
    /// never arrive, or the app be closed before the record is written.
    func rememberSending(_ path: String, _ source: String) throws {
        if index.notes[path] == nil { try source.write(to: baseFile(path), atomically: true, encoding: .utf8) }
    }

    /// Whether `theirs` is the note this device sent up for `path` and has no
    /// record of, not another's of the same name. Edited since, here or
    /// elsewhere, it still holds a line of the text that was sent.
    func hasSent(_ path: String, _ theirs: String) -> Bool {
        guard let sent = try? String(contentsOf: baseFile(path), encoding: .utf8) else { return false }
        return NoteMerge.same(sent, theirs) || !Self.ownLines(sent).isDisjoint(with: Self.ownLines(theirs))
    }

    /// The lines that tell a note from another of its name: no properties,
    /// no headings, nothing blank.
    private static func ownLines(_ source: String) -> Set<String> {
        Set(NoteText.splitFrontmatter(source).1.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") })
    }

    /// Kept before deletions go up: Kore Cloud may take one and its answer
    /// never arrive, or the app be closed, and the note be put back here since.
    func rememberDeleting(_ versions: [String: Int]) {
        guard !versions.isEmpty else { return }
        index.leaving = (index.leaving ?? [:]).merging(versions) { $1 }
        dirty = true
        save()
    }

    /// Whether this device sent a deletion of `path` since it last agreed on
    /// a text, and doesn't know yet if Kore Cloud took it.
    func isLeaving(_ path: String) -> Bool {
        guard let deleted = index.leaving?[path], let entry = entry(path) else { return false }
        return deleted >= entry.version
    }

    /// Kore Cloud answered for `path`: what comes from now on is no echo.
    func deletionAnswered(_ path: String) {
        guard index.leaving?[path] != nil else { return }
        index.leaving?[path] = nil
        dirty = true
    }

    /// A whole pull has landed: a deletion Kore Cloud took came with it, and
    /// one that did not come never arrived. Those still waiting to land stay.
    func forgetDeletionsSent() {
        guard let leaving = index.leaving, !leaving.isEmpty else { return }
        index.leaving = leaving.filter { isDeferred($0.key) }
        dirty = true
    }

    /// Whether the deletion that made `version` is the one this device sent.
    func hasDeleted(_ path: String, at version: Int) -> Bool { index.leaving?[path].map { $0 + 1 == version } ?? false }

    /// A check that finds nothing new brings the same cursor back, every few
    /// seconds: the record of every note is not written again for it.
    func setCursor(_ seq: Int) {
        guard seq != index.cursor else { return }
        index.cursor = seq
        dirty = true
    }

    /// Throws when the agreed text can't be kept: the sync stops and runs
    /// again, rather than go on with a base that isn't there.
    func remember(_ path: String, version: Int, source: String, modifiedMs: Int64) throws {
        try source.write(to: baseFile(path), atomically: true, encoding: .utf8)
        index.notes[path] = Entry(version: version, modifiedMs: modifiedMs)
        dirty = true
    }

    /// Kore Cloud deleted `path` at `version` and the note here stays. The
    /// text last agreed on is still where both come from, and no longer a
    /// text Kore Cloud holds: with an edit taken out again, the note here says
    /// the same and still has to go up.
    func rememberGone(_ path: String, version: Int) throws {
        try remember(path, version: version, source: synced(path)?.source ?? "", modifiedMs: 0)
        index.notes[path]?.isGone = true
    }

    /// Whether Kore Cloud holds no note at `path`, which this device keeps.
    func isGone(_ path: String) -> Bool { entry(path)?.isGone ?? false }

    /// Keeps a change to apply once its file can be read (a newer one for the same note replaces it).
    func deferChange(_ change: CloudChange) {
        var deferred = index.deferred ?? [:]
        let key = deferredKey(change)
        if let kept = deferred[key], kept.seq > change.seq { return }
        deferred[key] = change
        index.deferred = deferred
        dirty = true
    }

    /// The deferred changes, oldest first.
    var deferred: [CloudChange] { kept { VaultPath.isCanonical($0.path) } }

    /// Those of a second copy, under the other spelling of a note's path:
    /// kept until the note itself has landed.
    var deferredTwins: [CloudChange] { kept { !VaultPath.isCanonical($0.path) } }

    private func kept(_ matches: (CloudChange) -> Bool) -> [CloudChange] {
        (index.deferred ?? [:]).values.filter(matches).sorted { $0.seq < $1.seq }
    }

    /// Whether a change to the note itself still waits.
    func isDeferred(_ path: String) -> Bool { index.deferred?[path] != nil }

    /// The note was deleted at `seq`: what its second copies said before that brings nothing back.
    func dropTwins(of path: String, before seq: Int) {
        for twin in deferredTwins where twin.path == path && twin.seq < seq { _ = takeDeferred(twin) }
    }

    /// A dictionary takes both spellings of a path for one key.
    private func deferredKey(_ change: CloudChange) -> String {
        VaultPath.isCanonical(change.path) ? change.path : "twin " + Self.digest(change.path)
    }

    /// Lets go of `change` as it is applied, and of an older one it replaces.
    /// False when it was not kept itself.
    func takeDeferred(_ change: CloudChange) -> Bool {
        let key = deferredKey(change)
        guard let kept = index.deferred?[key], kept.seq <= change.seq else { return false }
        index.deferred?[key] = nil
        dirty = true
        return kept.seq == change.seq
    }

    /// The same agreed text, now at this mtime: launch scans skip the file.
    func remember(_ path: String, modifiedMs: Int64) {
        index.notes[path]?.modifiedMs = modifiedMs
        dirty = true
    }

    /// Writes Kore Cloud refused, with its reason (empty when none).
    var refused: [String: String] { index.refused ?? [:] }

    /// Kore Cloud didn't take `path`: it stays listed, with this reason, until a sync sends it.
    func refuse(_ path: String, _ reason: String) { setRefusal(path, reason) }

    /// `path` went up, or has nothing left to send: off the list.
    func clearRefusal(_ path: String) { setRefusal(path, nil) }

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

    private func setRefusal(_ path: String, _ reason: String?) {
        guard index.refused?[path] != reason else { return }
        var refused = index.refused ?? [:]
        refused[path] = reason
        index.refused = refused.isEmpty ? nil : refused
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
        get { hold.isOn }
        set { hold.isOn = newValue }
    }

    /// The pause the last sync ended on, which the user's yes answers: kept
    /// on disk so a yes after a relaunch confirms what was shown, no more.
    var lastPause: CloudSyncEngine.Paused? {
        get { (try? Data(contentsOf: folder.appendingPathComponent("last-pause.json"))).flatMap { try? JSONDecoder().decode(CloudSyncEngine.Paused.self, from: $0) } }
        set {
            let file = folder.appendingPathComponent("last-pause.json")
            if let newValue, let data = try? JSONEncoder().encode(newValue) { try? data.write(to: file, options: .atomic) } else { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// Writes the record when it changed. False when it could not be
    /// written: it stays dirty, so the next save tries again.
    @discardableResult
    func save() -> Bool {
        SyncStateFile.save(index, to: folder.appendingPathComponent("index.json"), dirty: &dirty, label: "Kore Cloud")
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
