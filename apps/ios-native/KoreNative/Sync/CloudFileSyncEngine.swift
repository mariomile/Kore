import Foundation

/// What file sync remembers: the file feed's cursor and, per attachment, the
/// version, blob and mtime this iPhone and Kore Cloud last agreed on.
final class CloudFileState: PathSyncState<CloudFileIndex> {
    typealias Synced = CloudFileIndex.Entry

    /// Beside the notes' state of the same vault (CloudSyncState.folder).
    convenience init(for access: CloudAccess, vault: URL) {
        let folder = CloudSyncState.folder(for: access, vault: vault)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.init(file: folder.appendingPathComponent("files.json"))
    }

    /// The state kept in `file`.
    init(file: URL) {
        let name = file.deletingPathExtension()
        super.init(try? JSONDecoder().decode(CloudFileIndex.self, from: Data(contentsOf: file)), file: file,
                   hold: name.deletingLastPathComponent().appendingPathComponent(name.lastPathComponent + "-holding-deletions"),
                   pause: name.appendingPathExtension("pause.json"), label: "Kore Cloud files")
    }

    func synced(_ path: String) -> Synced? { entry(path) }

    func remember(_ path: String, _ synced: Synced) {
        index.entries[path] = synced
        dirty = true
    }
}

/// The files' record, `files.json`.
struct CloudFileIndex: PathSyncIndex {
    struct Entry: PathSyncEntry, Equatable {
        var version: Int
        var hash: String
        var size: Int
        var modifiedMs: Int64
    }

    var cursor = 0
    var entries: [String: Entry] = [:]
    var refused: [String: String]?
    var joining: Bool?
    var oneSpelling: Bool?

    private enum CodingKeys: String, CodingKey { case cursor, entries = "files", refused, joining, oneSpelling }
}

/// The parts of Kore Cloud file sync needs, so tests can stand in for it.
protocol CloudFileAPI: Sendable {
    func fileChanges(since: Int, limit: Int) async throws -> CloudFileChangePage?
    func pushFiles(_ writes: [CloudFileWrite], confirmDeletions: Bool) async throws -> CloudFilePushResult
    func uploadBlob(_ hash: String, _ bytes: Data) async throws
    func downloadBlob(_ hash: String) async throws -> Data
}

extension CloudClient: CloudFileAPI {}

/// Two-way sync of the vault's attachments with Kore Cloud, the Mac's file
/// engine (packages/core/src/cloud/file-sync-engine.ts) with this iPhone as
/// a paired device, on the engine notes run on (`PathSync`):
///
/// - **Byte for byte, stored once.** A file goes up as a blob named by its
///   SHA-256 (sent only when Kore Cloud lacks it), then its path is pointed
///   at that blob with a compare-and-swap write.
/// - **Never lose a file.** Kore Cloud keeps every blob; a file replaced or
///   deleted here goes to the vault's `.trash/` first.
/// - **Changed here and elsewhere keeps both.** This iPhone's bytes stay at
///   the path, the other device's go beside them as `name (conflict).ext`:
///   Kore Cloud keeps no history of a file, so written over they would be
///   gone from every device. Deleted here, changed elsewhere: it comes back.
///   While joining, a file never agreed on takes Kore Cloud's bytes, its own
///   copy trashed.
/// - Files over 95 MB stay here. While the Worker has no files (no R2, or
///   older than 0.8.0) nothing happens.
actor CloudFileSyncEngine: PathSync {
    typealias Index = CloudFileIndex

    /// Files on their way at the same time: on a slow line most of a small
    /// file's time is waiting for the answer.
    private static let lanes = 4
    /// What those files may weigh together; a heavier one travels alone. Files
    /// that share a slow line all end late, and an app closed before that keeps
    /// none of them.
    private static let laneBytes = 2 << 20

    private let cloud: CloudFileAPI
    let vault: Vault
    let state: CloudFileState
    var session = PathSyncSession()
    /// Blobs on their way up, by hash.
    private var uploads: [String: Task<Void, Error>] = [:]
    /// The file the last pull stopped at: it could not come.
    private var stuck: String?
    /// Paths written or removed on disk since the caller last asked.
    private var touched = Set<String>()

    init(cloud: CloudFileAPI, vault: Vault, state: CloudFileState) {
        self.cloud = cloud
        self.vault = vault
        self.state = state
    }

    init(access: CloudAccess, vault: Vault) {
        self.init(cloud: CloudClient(access: access), vault: vault, state: CloudFileState(for: access, vault: vault.root))
    }

    /// Pull Kore Cloud's file changes, find what changed here, push it.
    /// Returns nil when nothing is held back; `.off` callers ignore.
    /// `scan: false` leaves out the look at every file: only those
    /// `localChanged` named go up.
    /// `shown`: the paths on screen at the yes, as in CloudSyncEngine.sync.
    func sync(confirmDeletions: Bool = false, shown: Set<String>? = nil, scan: Bool = true) async throws -> CloudSyncEngine.Paused? {
        try await cycle(confirmDeletions: confirmDeletions, shown: shown, scan: scan)
    }

    /// Whether `localChanged` left something for `flush` to send.
    var hasPending: Bool { !session.pending.isEmpty }

    func takeTouched() -> [String] {
        defer { touched = [] }
        return Array(touched)
    }

    // MARK: Disk

    static func accepts(_ path: String) -> Bool { CloudFileRules.isSyncedFilePath(path) }

    func listed() -> [(path: String, modified: Date)] { vault.files().map { ($0.path, $0.modified) } }

    private func isEvicted(_ path: String) -> Bool { FileManager.default.fileExists(atPath: Vault.evicted(vault.url(for: path)).path) }

    private func stat(_ path: String) -> (modified: Date, size: Int)? {
        let url = vault.url(for: path)
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true else { return nil }
        return (values.contentModificationDate ?? .distantPast, values.fileSize ?? 0)
    }

    private func readLocal(_ path: String) -> (bytes: Data, hash: String, modifiedMs: Int64)? {
        let modifiedMs = stat(path).map { FileDate.kept($0.modified) } ?? 0
        guard let bytes = try? Data(contentsOf: vault.url(for: path)) else { return nil }
        return (bytes, CloudFileRules.hash(bytes), modifiedMs)
    }

    /// Whether the local file still holds the bytes last agreed on.
    private func untouched(_ path: String, _ base: CloudFileState.Synced) -> Bool {
        if let s = stat(path), FileDate.isKept(base.modifiedMs, s.modified) { return true }
        return readLocal(path)?.hash == base.hash
    }

    private func fetch(_ hash: String) async throws -> Data {
        let bytes = try await cloud.downloadBlob(hash)
        guard CloudFileRules.hash(bytes) == hash else { throw CloudError.http(422, "a file arrived damaged") }
        return bytes
    }

    /// Puts Kore Cloud's `bytes` at `path`; a file already there goes to the trash first.
    private func put(_ bytes: Data, at path: String) throws {
        if stat(path) != nil { try trash(path) }
        try Vault.put(bytes, at: vault.url(for: path), over: nil)
        touched.insert(path)
    }

    /// The other device's `bytes` beside this one's, sent as a file of its own.
    private func keep(_ bytes: Data, beside path: String) throws {
        let copy = ConflictCopy.place(for: bytes, beside: path, in: vault.root)
        if stat(copy) == nil { try put(bytes, at: copy) }
        session.pending.insert(copy)
    }

    /// To the vault's `.trash/`, keeping the file's name and extension.
    private func trash(_ path: String) throws {
        let trash = vault.url(for: ".trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let name = (path as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var target = name, n = 2
        while FileManager.default.fileExists(atPath: trash.appendingPathComponent(target).path) {
            target = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
            n += 1
        }
        try FileManager.default.moveItem(at: vault.url(for: path), to: trash.appendingPathComponent(target))
        touched.insert(path)
    }

    // MARK: Transfers

    /// Runs `transfer` for every item, a few at a time, and gives each answer
    /// to `take` in the items' own order. A failure waits its turn too, so
    /// what comes before it lands as if they had travelled one by one.
    private func inOrder<Item: Sendable, Value: Sendable>(
        _ items: [Item], lanes: Int = lanes, size: (Item) -> Int,
        _ transfer: @escaping @Sendable (Item) async throws -> Value,
        take: (Item, Result<Value, Error>) async throws -> Void
    ) async throws {
        try await withThrowingTaskGroup(of: (Int, Result<Value, Error>).self) { group in
            var underway: [Int: Int] = [:]
            var arrived: [Int: Result<Value, Error>] = [:]
            var next = 0
            for (turn, item) in items.enumerated() {
                while next < items.count, next < turn + lanes {
                    let index = next, coming = items[next], bytes = size(coming)
                    guard underway.isEmpty || underway.values.reduce(bytes, +) <= Self.laneBytes else { break }
                    underway[index] = bytes
                    next += 1
                    group.addTask { (index, await Self.outcome { try await transfer(coming) }) }
                }
                while arrived[turn] == nil, let (index, result) = try await group.next() { arrived[index] = result }
                guard let result = arrived.removeValue(forKey: turn) else { throw CancellationError() }
                try await take(item, result)
                underway[turn] = nil
            }
        }
    }

    /// Two files with the same bytes send them once: Kore Cloud takes one
    /// write of a blob at a time.
    private func upload(_ hash: String, _ bytes: Data) async throws {
        if let underway = uploads[hash] { return try await underway.value }
        let cloud = cloud
        let upload = Task { try await cloud.uploadBlob(hash, bytes) }
        uploads[hash] = upload
        defer { uploads[hash] = nil }
        try await withTaskCancellationHandler { try await upload.value } onCancel: { upload.cancel() }
    }

    // MARK: Push

    /// A write, and the mtime its bytes were read at.
    struct Outgoing: CloudPathWrite {
        var write: CloudFileWrite
        let modifiedMs: Int64
        var path: String { write.path }
        var baseVersion: Int { write.baseVersion }
        var isDeletion: Bool { write.hash == nil }
        var purge: Bool { false }
    }

    func outgoing(_ paths: [String], take: (String, CloudOutgoing<Outgoing>) -> Void) async throws {
        try await inOrder(paths, size: { stat($0)?.size ?? 0 }, { try await self.outgoing($0) }) { path, found in take(path, try found.get()) }
    }

    func deletion(of path: String, at version: Int) -> Outgoing {
        Outgoing(write: CloudFileWrite(path: path, hash: nil, size: 0, baseVersion: version), modifiedMs: 0)
    }

    /// What this iPhone would send for `path` now (its blob uploaded).
    private func outgoing(_ path: String) async throws -> CloudOutgoing<Outgoing> {
        let base = state.synced(path)
        guard let s = stat(path) else {
            if !vault.isTrulyAbsent(path) { return .undecided }
            return base.map { .send(deletion(of: path, at: $0.version)) } ?? .nothing
        }
        if s.size > CloudFileRules.maxBytes { return .kept(CloudFileRules.tooLarge) }
        if let base, FileDate.isKept(base.modifiedMs, s.modified) { return .nothing }
        guard let local = readLocal(path) else { return .undecided }
        if local.bytes.count > CloudFileRules.maxBytes { return .kept(CloudFileRules.tooLarge) }
        if var base, base.version > 0, base.hash == local.hash {
            // An echo of a write that already agrees: remember its mtime so scans skip it.
            if base.modifiedMs != local.modifiedMs {
                base.modifiedMs = local.modifiedMs
                state.remember(path, base)
            }
            return .nothing
        }
        try await upload(local.hash, local.bytes)
        return .send(Outgoing(write: CloudFileWrite(path: path, hash: local.hash, size: local.bytes.count, baseVersion: base?.version ?? 0), modifiedMs: local.modifiedMs))
    }

    func pushing(confirm: Bool) -> @Sendable ([Outgoing]) async throws -> CloudFilePushResult {
        { [cloud] batch in try await cloud.pushFiles(batch.map(\.write), confirmDeletions: confirm) }
    }

    func agree(on sent: Outgoing, at version: Int) {
        guard let hash = sent.write.hash else { return }
        state.remember(sent.path, .init(version: version, hash: hash, size: sent.write.size, modifiedMs: sent.modifiedMs))
    }

    func settle(_ sent: Outgoing, _ race: CloudFileWriteResult) async throws -> Outgoing? {
        guard case .conflict(let version, let hash, let size) = race else { return nil }
        let write = sent.write
        guard write.hash != nil else {
            // Deleted here, changed there: their file comes back.
            if let hash {
                let bytes = try await fetch(hash)
                try vault.deciding(write.path) {
                    if stat(write.path) == nil {
                        try put(bytes, at: write.path)
                    } else {
                        // Made again here meanwhile: both stay.
                        try keep(bytes, beside: write.path)
                        session.pending.insert(write.path)
                    }
                }
                state.remember(write.path, .init(version: version, hash: hash, size: size, modifiedMs: 0))
            } else {
                state.forget(write.path)
            }
            return nil
        }
        if hash == write.hash {
            state.remember(write.path, .init(version: version, hash: hash!, size: size, modifiedMs: sent.modifiedMs))
            return nil
        }
        let base = state.synced(write.path)
        if let hash, hash != base?.hash {
            let bytes = try await fetch(hash)
            let theirs = CloudFileState.Synced(version: version, hash: hash, size: size, modifiedMs: 0)
            if base == nil, state.joining {
                // Joining: Kore Cloud's file wins; this iPhone's copy goes to the trash.
                try vault.deciding(write.path) { try put(bytes, at: write.path) }
                state.remember(write.path, theirs)
                return nil
            }
            // Changed here and there: theirs go beside, once.
            try vault.deciding(write.path) { try keep(bytes, beside: write.path) }
            state.remember(write.path, theirs)
        }
        // This iPhone's bytes stay at the path (deleted there: they bring it back).
        var retry = sent
        retry.write.baseVersion = version
        return retry
    }

    // MARK: Pull

    /// What is queued goes up whatever could not come down, as the Mac's
    /// flush does: one download that fails must not stop this iPhone's own files.
    static var pushesAfterFailedPull: Bool { true }

    func nextPage(since cursor: Int, limit: inout Int) async throws -> CloudFileChangePage? {
        guard let page = try await cloud.fileChanges(since: cursor, limit: limit) else { return nil }
        return CloudFileChangePage(changes: page.changes.filter { Self.accepts($0.path) }, cursor: page.cursor, more: page.more)
    }

    func takesUntracked(_ change: CloudFileChange) -> Bool {
        change.isDeletion && state.joining && stat(change.path) != nil && vault.lists(change.path)
    }

    func respelled(_ path: String, as kept: String) { touched.formUnion([path, kept]) }

    func endPull(_ twins: [CloudFileChange]) async throws {
        for twin in twins { try await landTwin(twin) }
    }

    /// Lands a page's files, a few on their way at once. Up to the one the last
    /// pull stopped at they go one by one: while it can't come, the ones after
    /// it would be fetched again at every sync.
    func land(_ updates: [CloudFileChange]) async throws -> [CloudFileChange] {
        let alone = updates.firstIndex { $0.path == stuck }.map { $0 + 1 } ?? 0
        for (part, lanes) in [(updates.prefix(alone), 1), (updates.dropFirst(alone), Self.lanes)] {
            try await inOrder(Array(part), lanes: lanes, size: \.size, { try await self.bytesAhead(for: $0) }) { change, bytes in
                do { try await apply(change, ahead: bytes.get()) } catch { stuck = change.path; throw error }
                if stuck == change.path { stuck = nil }
            }
        }
        return []
    }

    /// The bytes `change` will ask for, fetched ahead of its turn. Nil when
    /// it may need none: `apply` finds out, and fetches them itself.
    private func bytesAhead(for change: CloudFileChange) async throws -> Data? {
        guard let hash = change.hash, state.synced(change.path)?.version ?? 0 < change.version,
              stat(change.path)?.size != change.size else { return nil }
        return try await fetch(hash)
    }

    /// `ahead`: its bytes, when `bytesAhead` fetched them.
    private func apply(_ change: CloudFileChange, ahead: Data? = nil) async throws {
        guard isNews(change) else { return }
        let base = state.synced(change.path)
        /// The file here was changed, or born, since this device and Kore
        /// Cloud last agreed on it: nothing may take its bytes away.
        func isMine() -> Bool {
            stat(change.path) != nil && !(base.map { untouched(change.path, $0) } ?? state.joining)
        }
        guard let hash = change.hash else {
            // Never here: the disk found another file, whose name has other capitals.
            if base == nil, stat(change.path) != nil, !vault.lists(change.path) { return }
            let left = try vault.writing(change.path) {
                guard !isMine() else { return false }
                if stat(change.path) != nil { try trash(change.path) }
                return true
            }
            if left {
                state.forget(change.path)
            } else {
                // It stays, and the push recreates it there.
                state.remember(change.path, .init(version: change.version, hash: "", size: change.size, modifiedMs: 0))
                session.pending.insert(change.path)
            }
            return
        }
        let theirs = CloudFileState.Synced(version: change.version, hash: hash, size: change.size, modifiedMs: 0)
        if let local = readLocal(change.path), local.hash == hash {
            state.remember(change.path, .init(version: change.version, hash: hash, size: change.size, modifiedMs: local.modifiedMs))
            return
        }
        // Asked again once the bytes are here: the file may have changed
        // while they were on their way.
        let bytes: Data
        if let ahead { bytes = ahead } else { bytes = try await fetch(hash) }
        try vault.deciding(change.path) {
            if isMine() {
                // Changed here too: both stay, and the next push sends both.
                if hash != base?.hash { try keep(bytes, beside: change.path) }
                session.pending.insert(change.path)
            } else {
                try put(bytes, at: change.path)
            }
        }
        state.remember(change.path, theirs)
    }

    /// A change to a second copy of a file, under the other spelling of its
    /// path (CloudSyncEngine.landTwin): bytes this device lacks are kept,
    /// beside a file that differs, and its deletion takes nothing away.
    private func landTwin(_ twin: CloudFileChange) async throws {
        let path = VaultPath.canonical(twin.path)
        guard let hash = twin.hash, readLocal(path)?.hash != hash else { return }
        let bytes = try await fetch(hash)
        try vault.deciding(path) {
            if stat(path) == nil, !isEvicted(path) {
                try put(bytes, at: path)
                session.pending.insert(path)
            } else if !state.joining {
                try keep(bytes, beside: path)
            }
        }
    }
}

extension CloudFileChange: CloudPathChange { var isDeletion: Bool { hash == nil } }
extension CloudFileWriteResult: CloudPathResult {
    var accepted: Int? { if case .ok(let version) = self { version } else { nil } }
    var refusal: String? { if case .rejected(let reason) = self { reason } else { nil } }
}
