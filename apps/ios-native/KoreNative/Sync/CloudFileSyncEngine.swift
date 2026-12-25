import Foundation

/// What file sync remembers: the file feed's cursor and, per attachment, the
/// version, blob and mtime this iPhone and Kore Cloud last agreed on. Kept in
/// Application Support beside the notes' state, never in the vault.
final class CloudFileState {
    struct Synced: Codable, Equatable {
        var version: Int
        var hash: String
        var size: Int
        /// The local file's mtime (ms) when it last held `hash`; 0 unknown.
        var modifiedMs: Int64
    }

    private struct Index: Codable {
        var cursor = 0
        var files: [String: Synced] = [:]
        /// Writes Kore Cloud refused, by path, with its reason. Optional: older indexes have none.
        var refused: [String: String]?
        /// The first pull has begun and not ended. Optional: older indexes have none.
        var joining: Bool?
        /// Every path is in Kore's one spelling. Optional: older indexes mixed two (CloudSyncState).
        var oneSpelling: Bool?
    }

    private let file: URL
    private var index: Index
    private var dirty = false
    private var hold: SyncFlag

    /// Beside the notes' state of the same vault (CloudSyncState.folder).
    init(for access: CloudAccess, vault: URL) {
        let folder = CloudSyncState.folder(for: access, vault: vault)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("files.json")
        hold = SyncFlag(file: Self.holdFile(beside: file))
        index = Self.load(file)
    }

    /// A state that lives only in memory, for tests.
    init(file: URL) {
        self.file = file
        hold = SyncFlag(file: Self.holdFile(beside: file))
        index = Self.load(file)
    }

    /// An older record's version of an accented path may be that of a second
    /// copy in Kore Cloud: 0 makes the next sync ask (CloudSyncState.useOneSpelling).
    private static func load(_ file: URL) -> Index {
        var index = (try? JSONDecoder().decode(Index.self, from: Data(contentsOf: file))) ?? Index()
        guard index.oneSpelling != true else { return index }
        for (path, synced) in index.files where VaultPath.hasTwoSpellings(path) {
            index.files[path] = nil
            index.files[VaultPath.canonical(path)] = Synced(version: 0, hash: synced.hash, size: synced.size, modifiedMs: 0)
        }
        index.oneSpelling = true
        return index
    }

    var cursor: Int { index.cursor }
    var count: Int { index.files.count }
    var paths: [String] { Array(index.files.keys) }
    func synced(_ path: String) -> Synced? { index.files[path] }

    func setCursor(_ seq: Int) { index.cursor = seq; dirty = true }
    func remember(_ path: String, _ synced: Synced?) { index.files[path] = synced; dirty = true }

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

    /// Writes the record when it changed. False when it could not be
    /// written: it stays dirty, so the next save tries again.
    @discardableResult
    func save() -> Bool {
        SyncStateFile.save(index, to: file, dirty: &dirty, label: "Kore Cloud files")
    }

    /// Whether outgoing deletions are held until the user's yes (DeletionHold),
    /// a flag file beside the index so a relaunch keeps holding.
    var holdingDeletions: Bool {
        get { hold.isOn }
        set { hold.isOn = newValue }
    }

    /// The pause the last sync ended on, which the user's yes answers (as the notes').
    var lastPause: CloudSyncEngine.Paused? {
        get { (try? Data(contentsOf: pauseFile)).flatMap { try? JSONDecoder().decode(CloudSyncEngine.Paused.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) { try? data.write(to: pauseFile, options: .atomic) } else { try? FileManager.default.removeItem(at: pauseFile) }
        }
    }

    private static func holdFile(beside file: URL) -> URL {
        file.deletingLastPathComponent().appendingPathComponent(file.deletingPathExtension().lastPathComponent + "-holding-deletions")
    }

    private var pauseFile: URL { file.deletingPathExtension().appendingPathExtension("pause.json") }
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
/// a paired device:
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
/// - **No mass deletions** without the user's yes, as for notes.
/// - Files over 95 MB stay here. While the Worker has no files (no R2, or
///   older than 0.8.0) nothing happens.
actor CloudFileSyncEngine {
    private static let page = 200
    private static let maxPushRounds = 3
    /// Files on their way at the same time: on a slow line most of a small
    /// file's time is waiting for the answer.
    private static let lanes = 4
    /// What those files may weigh together; a heavier one travels alone. Files
    /// that share a slow line all end late, and an app closed before that keeps
    /// none of them.
    private static let laneBytes = 2 << 20

    private let cloud: CloudFileAPI
    private let vault: Vault
    private let state: CloudFileState
    private var pending = Set<String>()
    /// Blobs on their way up, by hash.
    private var uploads: [String: Task<Void, Error>] = [:]
    /// The file the last pull stopped at: it could not come.
    private var stuck: String?
    /// Whether this engine compared the whole disk with what was agreed.
    private var scanned = false
    /// The user's yes to the pause shown: to these paths leaving this device,
    /// or to these paths leaving Kore Cloud. Never to both.
    private var confirmedIncoming = Set<String>()
    private var confirmedPaths = Set<String>()
    /// Files this engine deleted in Kore Cloud (CloudSyncEngine.deletedHere).
    private var deletedHere: [String: Int] = [:]
    private var paused: CloudSyncEngine.Paused?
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
    func sync(confirmDeletions: Bool = false, shown: Set<String>? = nil, scan scanning: Bool = true) async throws -> CloudSyncEngine.Paused? {
        if confirmDeletions {
            switch state.lastPause {
            case .incoming(_, _, let paths): confirmedIncoming = Set(paths).intersection(shown ?? Set(paths))
            case .outgoing(_, _, let paths):
                confirmedPaths = Set(paths).intersection(shown ?? Set(paths))
                state.holdingDeletions = !confirmedPaths.isSuperset(of: paths)
            case nil: break
            }
        }
        paused = nil
        defer {
            confirmedIncoming = []
            confirmedPaths = []
            state.save()
        }
        // A change that fails to download must not stop this iPhone's own
        // files going up (the Mac's flush pushes when its pull fails too).
        let filesOn: Bool
        do {
            filesOn = try await pullAll()
        } catch {
            if case .incoming = state.lastPause { throw error }
            if scanning || !scanned { scan() }
            try? await pushPending()
            state.lastPause = paused
            throw error
        }
        guard filesOn else { return nil }
        if case .incoming = paused {
            // Nothing goes up while the user decides, as for notes.
            state.lastPause = paused
            return paused
        }
        if scanning || !scanned {
            scan()
            scanned = true
        }
        try await pushPending()
        state.lastPause = paused
        return paused
    }

    /// Files written or removed on this device: the next `flush` (or sync) pushes them.
    func localChanged(_ paths: [String]) {
        pending.formUnion(paths.map(VaultPath.canonical).filter(CloudFileRules.isSyncedFilePath))
    }

    /// Pushes the files `localChanged` named: no pull, no look at the others.
    func flush() async throws -> CloudSyncEngine.Paused? {
        guard scanned else { return try await sync() }
        // Nothing goes up, and the question stays, while an incoming wipe waits for the user.
        if case .incoming = state.lastPause { return state.lastPause }
        paused = nil
        defer { state.save() }
        try await pushPending()
        state.lastPause = paused
        return paused
    }

    /// Whether `localChanged` left something for `flush` to send.
    var hasPending: Bool { !pending.isEmpty }

    var trackedCount: Int { state.count }

    /// Files Kore Cloud refused, with its reason: kept here, shown, and sent
    /// again by every full sync until Kore Cloud takes them.
    var refused: [String: String] { state.refused }

    func takeTouched() -> [String] {
        defer { touched = [] }
        return Array(touched)
    }

    // MARK: Disk

    /// An iCloud vault keeps an offloaded file as a hidden `.name.icloud`
    /// placeholder: the file is still there, only not downloaded.
    private func evicted(_ path: String) -> Bool {
        let url = vault.url(for: path)
        let placeholder = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
        return FileManager.default.fileExists(atPath: placeholder.path)
    }

    private func stat(_ path: String) -> (modifiedMs: Int64, size: Int)? {
        let url = vault.url(for: path)
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true else { return nil }
        return (Int64(((values.contentModificationDate ?? .distantPast).timeIntervalSince1970 * 1000).rounded()), values.fileSize ?? 0)
    }

    private func readLocal(_ path: String) -> (bytes: Data, hash: String, modifiedMs: Int64)? {
        let modifiedMs = stat(path)?.modifiedMs ?? 0
        guard let bytes = try? Data(contentsOf: vault.url(for: path)) else { return nil }
        return (bytes, CloudFileRules.hash(bytes), modifiedMs)
    }

    /// Whether the local file still holds the bytes last agreed on.
    private func untouched(_ path: String, _ base: CloudFileState.Synced) -> Bool {
        if let s = stat(path), base.modifiedMs != 0, s.modifiedMs == base.modifiedMs { return true }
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
        let url = vault.url(for: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url, options: .atomic)
        touched.insert(path)
    }

    /// The other device's `bytes` beside this one's, sent as a file of its own.
    private func keep(_ bytes: Data, beside path: String) throws {
        let copy = ConflictCopy.place(for: bytes, beside: path, in: vault.root)
        if stat(copy) == nil { try put(bytes, at: copy) }
        pending.insert(copy)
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
                    group.addTask { (index, await Self.answer(transfer, coming)) }
                }
                while arrived[turn] == nil, let (index, result) = try await group.next() { arrived[index] = result }
                guard let result = arrived.removeValue(forKey: turn) else { throw CancellationError() }
                try await take(item, result)
                underway[turn] = nil
            }
        }
    }

    /// One transfer and how it went, on its own for the reason
    /// `CloudSyncEngine.answer` gives.
    private static func answer<Item: Sendable, Value: Sendable>(
        _ transfer: @Sendable (Item) async throws -> Value, _ item: Item
    ) async -> Result<Value, Error> {
        do { return .success(try await transfer(item)) } catch { return .failure(error) }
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

    private struct Outgoing { var write: CloudFileWrite; let modifiedMs: Int64 }

    /// What this iPhone would send for `path` now (its blob uploaded).
    private func outgoing(_ path: String) async throws -> CloudOutgoing<Outgoing> {
        let base = state.synced(path)
        guard let s = stat(path) else {
            if evicted(path) || !vault.isTrulyAbsent(path) { return .undecided }
            return base.map { .send(Outgoing(write: CloudFileWrite(path: path, hash: nil, size: 0, baseVersion: $0.version), modifiedMs: 0)) } ?? .nothing
        }
        if s.size > CloudFileRules.maxBytes { return .kept(CloudFileRules.tooLarge) }
        if let base, base.modifiedMs != 0, base.modifiedMs == s.modifiedMs { return .nothing }
        guard let local = readLocal(path) else { return .undecided }
        if local.bytes.count > CloudFileRules.maxBytes { return .kept(CloudFileRules.tooLarge) }
        if var base, base.version > 0, base.hash == local.hash {
            // An echo of a write that already agrees: remember its mtime so scans skip it.
            base.modifiedMs = local.modifiedMs
            state.remember(path, base)
            return .nothing
        }
        try await upload(local.hash, local.bytes)
        return .send(Outgoing(write: CloudFileWrite(path: path, hash: local.hash, size: local.bytes.count, baseVersion: base?.version ?? 0), modifiedMs: local.modifiedMs))
    }

    /// Settles one result; returns the retry after a lost race.
    private func settle(_ sent: Outgoing, _ result: CloudFileWriteResult) async throws -> Outgoing? {
        let write = sent.write
        switch result {
        case .ok(let version):
            state.remember(write.path, write.hash.map { .init(version: version, hash: $0, size: write.size, modifiedMs: sent.modifiedMs) })
            if write.hash == nil { deletedHere[write.path] = version }
            state.clearRefusal(write.path)
            return nil
        case .rejected(let reason):
            if reason == CloudClient.massDeletion {
                pending.insert(write.path)
            } else {
                // Never dropped: listed with Kore Cloud's reason, sent again by the next full sync.
                print("[kore-native] Kore Cloud refused \(write.path): \(reason)")
                state.refuse(write.path, reason)
            }
            return nil
        case .conflict(let version, let hash, let size):
            guard write.hash != nil else {
                // Deleted here, changed there: their file comes back.
                if let hash {
                    let bytes = try await fetch(hash)
                    try vault.writing(write.path) {
                        if stat(write.path) == nil {
                            try put(bytes, at: write.path)
                        } else {
                            // Made again here meanwhile: both stay.
                            try keep(bytes, beside: write.path)
                            pending.insert(write.path)
                        }
                    }
                    state.remember(write.path, .init(version: version, hash: hash, size: size, modifiedMs: 0))
                } else {
                    state.remember(write.path, nil)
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
                    try put(bytes, at: write.path)
                    state.remember(write.path, theirs)
                    return nil
                }
                // Changed here and there: theirs go beside, once.
                try keep(bytes, beside: write.path)
                state.remember(write.path, theirs)
            }
            // This iPhone's bytes stay at the path (deleted there: they bring it back).
            var retry = sent
            retry.write.baseVersion = version
            return retry
        }
    }

    private func pushPending() async throws {
        let taken = pending
        pending = []
        do {
            try await push(Array(taken))
        } catch {
            pending.formUnion(taken)
            throw error
        }
    }

    private func push(_ paths: [String]) async throws {
        var writes: [Outgoing] = []
        try await inOrder(paths.sorted(), size: { stat($0)?.size ?? 0 }, { try await self.outgoing($0) }) { path, found in
            switch try found.get() {
            case .send(let write): writes.append(write)
            case .nothing: state.clearRefusal(path) // nothing left to send: no longer waiting
            case .kept(let reason): state.refuse(path, reason)
            case .undecided: break
            }
        }
        let renamed = vault.renamedInCapitals(writes.filter { $0.write.hash != nil && state.synced($0.write.path) == nil }.map(\.write.path), tracked: state.paths)
        writes.removeAll { renamed[$0.write.path] != nil }
        for old in renamed.keys {
            state.synced(old).map { writes.append(Outgoing(write: CloudFileWrite(path: old, hash: nil, size: 0, baseVersion: $0.version), modifiedMs: 0)) }
        }
        // A move deletes a path and creates one of the same name elsewhere:
        // the guard leaves it out, and each pair goes in one push.
        let moves = CloudMoves.pair(
            deleted: writes.filter { $0.write.hash == nil }.map(\.write.path),
            created: writes.filter { $0.write.hash != nil && $0.write.baseVersion == 0 }.map(\.write.path)
        ).merging(renamed) { $1 }
        // The deletions the user said yes to go alone, confirmed; the others
        // are decided as one set before anything goes (Kore's createDeletionHold).
        let approved = writes.filter { $0.write.hash == nil && confirmedPaths.contains($0.write.path) }
        writes.removeAll { $0.write.hash == nil && confirmedPaths.contains($0.write.path) }
        var hold = DeletionHold(holding: state.holdingDeletions)
        let tracked = state.count
        let (going, held) = hold.split(writes, isDeletion: { $0.write.hash == nil && moves[$0.write.path] == nil })
        state.holdingDeletions = hold.holding
        if !held.isEmpty {
            paused = .outgoing(deleted: held.count, tracked: tracked, paths: held.map(\.write.path).sorted())
            for sent in held { pending.insert(sent.write.path) }
        }
        if !approved.isEmpty { try await send(approved, moves: moves, confirm: true) }
        try await send(going, moves: moves, confirm: false)
    }

    private func send(_ first: [Outgoing], moves: [String: String], confirm: Bool) async throws {
        var writes = first
        var round = 0
        while round < Self.maxPushRounds, !writes.isEmpty {
            var retries: [Outgoing] = []
            for batch in CloudMoves.batches(writes, size: CloudClient.pushBatch, path: \.write.path, moves: moves) {
                let response = try await cloud.pushFiles(batch.map(\.write), confirmDeletions: confirm)
                if let held = response.paused {
                    state.holdingDeletions = true
                    let paths = zip(batch, response.results).compactMap { sent, result -> String? in
                        if case .rejected(CloudClient.massDeletion) = result { return sent.write.path } else { return nil }
                    }
                    paused = .outgoing(adding: paths, deleted: held.deleted, tracked: held.tracked, to: paused)
                }
                for (sent, result) in zip(batch, response.results) {
                    if let retry = try await settle(sent, result) { retries.append(retry) }
                }
            }
            writes = retries
            round += 1
        }
        for sent in writes { pending.insert(sent.write.path) }
    }

    // MARK: Pull

    /// Lands a page's files, a few on their way at once. Up to the one the last
    /// pull stopped at they go one by one: while it can't come, the ones after
    /// it would be fetched again at every sync.
    private func land(_ updates: [CloudFileChange]) async throws {
        let alone = updates.firstIndex { $0.path == stuck }.map { $0 + 1 } ?? 0
        for (part, lanes) in [(updates.prefix(alone), 1), (updates.dropFirst(alone), Self.lanes)] {
            try await inOrder(Array(part), lanes: lanes, size: \.size, { try await self.bytesAhead(for: $0) }) { change, bytes in
                do { try await apply(change, ahead: bytes.get()) } catch { stuck = change.path; throw error }
                if stuck == change.path { stuck = nil }
            }
        }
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
        let base = state.synced(change.path)
        if let base, base.version >= change.version { return } // this iPhone's own write coming back
        if isOwnDeletion(change) { return }
        deletedHere[change.path] = nil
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
                state.remember(change.path, nil)
            } else {
                // It stays, and the push recreates it there.
                state.remember(change.path, .init(version: change.version, hash: "", size: change.size, modifiedMs: 0))
                pending.insert(change.path)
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
        try vault.writing(change.path) {
            if isMine() {
                // Changed here too: both stay, and the next push sends both.
                if hash != base?.hash { try keep(bytes, beside: change.path) }
                pending.insert(change.path)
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
        try vault.writing(path) {
            if stat(path) == nil, !evicted(path) {
                try put(bytes, at: path)
                pending.insert(path)
            } else if !state.joining {
                try keep(bytes, beside: path)
            }
        }
    }

    private func isOwnDeletion(_ change: CloudFileChange) -> Bool {
        change.hash == nil && deletedHere[change.path].map { change.version <= $0 } ?? false
    }

    /// False while the Worker has no files.
    private func pullAll() async throws -> Bool {
        if state.hasNeverJoined { state.joining = true }
        var cursor = state.cursor
        // A wipe split over many pages is still one wipe (path-sync.ts): what
        // leaves this disk adds up over the whole pull, with, while joining,
        // the files here Kore Cloud deleted before this device ever agreed on
        // them. As for notes, it lands last and the saved cursor waits before it.
        var removals: [CloudFileChange] = []
        var losing = Set<String>()
        var tracked = state.count
        // Past a mass deletion not said yes to, the rest is only read: the
        // question lists every file it would take, and nothing lands.
        var holding = false
        // Second copies under the other spelling of a path land after the files themselves.
        var twins: [CloudFileChange] = []
        while true {
            guard let page = try await cloud.fileChanges(since: cursor, limit: Self.page) else { return false }
            var updates: [CloudFileChange] = []
            for change in page.changes where CloudFileRules.isSyncedFilePath(change.path) {
                guard VaultPath.isCanonical(change.path) else { twins.append(change); continue }
                // Deleted after its second copy last changed: that copy brings nothing back.
                if change.hash == nil { twins.removeAll { $0.path == change.path } }
                let isTracked = state.synced(change.path) != nil
                guard change.hash == nil, !isOwnDeletion(change), isTracked || (state.joining && stat(change.path) != nil && vault.lists(change.path)) else {
                    updates.append(change)
                    continue
                }
                removals.append(change)
                if change.movedTo != nil || !losing.insert(change.path).inserted { continue }
                if !isTracked { tracked += 1 }
            }
            if !holding, CloudSyncEngine.needsYes(losing, confirmed: confirmedIncoming) { holding = true }
            cursor = page.cursor
            if holding {
                if !page.more { break }
                continue
            }
            try await land(updates)
            if removals.isEmpty, twins.isEmpty {
                state.setCursor(cursor)
                state.save()
            }
            if !page.more { break }
        }
        if holding {
            paused = .incoming(deleted: losing.count, tracked: tracked, paths: losing.sorted())
            return true
        }
        let staying = PathsByName(removals.isEmpty ? [] : Set(state.paths).subtracting(removals.map(\.path)))
        for change in removals {
            if let kept = staying[change.path], try vault.respell(change.path, as: kept) {
                state.remember(change.path, nil)
                touched.formUnion([change.path, kept])
                continue
            }
            try await apply(change)
        }
        for twin in twins { try await landTwin(twin) }
        state.setCursor(cursor)
        state.joining = false
        state.save()
        return true
    }

    /// Every attachment whose file changed since it was last agreed, or that is gone.
    private func scan() {
        var onDisk = Set<String>()
        for file in vault.files() where CloudFileRules.isSyncedFilePath(file.path) {
            onDisk.insert(file.path)
            let mtime = Int64((file.modified.timeIntervalSince1970 * 1000).rounded())
            if state.synced(file.path)?.modifiedMs != mtime { pending.insert(file.path) }
        }
        for path in state.paths where !onDisk.contains(path) && !evicted(path) { pending.insert(path) }
        // What Kore Cloud refused goes again, whether or not it changed since.
        pending.formUnion(state.refused.keys)
    }
}
