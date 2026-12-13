import Foundation

/// Two-way sync between the iPhone's vault and Kore Cloud, the same engine as
/// the Mac's (packages/core/src/cloud/sync-engine.ts), with this iPhone as a
/// paired device. Kore Cloud is the hub; the rules are the Mac's:
///
/// - **Byte for byte.** A note travels as its exact text.
/// - **Never lose writing.** A note changed on both sides is merged with the
///   last agreed text as the base (`NoteMerge`). A note deleted on one side
///   and edited on the other comes back.
/// - **No mass deletions.** Kore Cloud holds back an outgoing wipe until the
///   user says yes; an incoming one pauses here the same way.
/// - Private notes, notes over 1 MB and hidden folders never leave the
///   iPhone; a note made private is deleted from Kore Cloud.
/// - **Joining.** A note both sides hold with no agreed text yet takes Kore
///   Cloud's text; this iPhone's copy goes to the vault's `.trash/`. Joining
///   that would trash many notes here pauses like a mass deletion.
/// - **Nothing is overwritten unseen.** Two texts that can't be merged keep
///   theirs beside the note as "Note (conflict <date>).md"; a private note is
///   never merged with, nor written over by, anything from Kore Cloud.
///
/// One `sync` runs at a time (the caller makes sure), so a pull never
/// mistakes this device's own write for someone else's.
/// The parts of Kore Cloud note sync needs, so tests can stand in for it.
protocol CloudNotesAPI: Sendable {
    func changes(since: Int, limit: Int) async throws -> CloudChangePage
    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult
}

extension CloudClient: CloudNotesAPI {}

actor CloudSyncEngine {
    enum Paused: Equatable, Sendable, Codable {
        /// Changes from Kore Cloud would delete `deleted` of `tracked` notes here.
        case incoming(deleted: Int, tracked: Int)
        /// This iPhone would delete them in Kore Cloud; `paths` are the ones held here.
        case outgoing(deleted: Int, tracked: Int, paths: [String])
    }

    /// Largest note Kore Cloud stores (D1 caps a row at 2 MB).
    static let maxSourceBytes = 1_000_000
    private static let maxPushRounds = 3
    private static let page = 200

    private enum Pending { case local, merged(String) }
    /// `evicted`: iOS moved the note to iCloud, a placeholder stands in for
    /// it. It is still there, only not downloaded: never a deletion.
    private enum Local { case missing, evicted, unreadable, text(String, modifiedMs: Int64?) }

    private let cloud: CloudNotesAPI
    private let vault: Vault
    private let state: CloudSyncState
    private var pending: [String: Pending] = [:]
    /// The user's yes, scoped to the pause they saw: the incoming wipe, or
    /// the outgoing deletions of exactly the paths listed.
    private var confirmIncoming = false
    private var confirmedPaths = Set<String>()
    private var paused: Paused?
    /// Notes in this vault's folder, counted once per sync for the guard.
    private var localNotes: Int?
    /// Notes this engine wrote or removed on disk since the caller last asked.
    private var changed = Set<String>(), removed = Set<String>()
    /// Agents' writes pulled since the caller last asked (agent ink).
    private var agentWrites: [AgentWrite] = []

    init(access: CloudAccess, vault: Vault) {
        self.init(cloud: CloudClient(access: access), vault: vault, state: CloudSyncState(for: access, vault: vault.root))
    }

    init(cloud: CloudNotesAPI, vault: Vault, state: CloudSyncState) {
        self.cloud = cloud
        self.vault = vault
        self.state = state
    }

    /// Pull what changed in Kore Cloud, find what changed here, push it.
    /// `confirmDeletions` is the user's yes to a paused mass deletion.
    func sync(confirmDeletions: Bool = false, step: @Sendable (SyncStep) -> Void = { _ in }) async throws -> Paused? {
        if confirmDeletions {
            switch state.lastPause {
            case .incoming: confirmIncoming = true
            case .outgoing(_, _, let paths):
                confirmedPaths = Set(paths)
                state.holdingDeletions = false
            case nil: break
            }
        }
        paused = nil
        localNotes = nil
        defer {
            confirmIncoming = false
            confirmedPaths = []
            state.save()
        }
        step(.downloading)
        try await pullAll()
        if case .incoming = paused {
            // Nothing goes up while the user decides: a note here that Kore
            // Cloud deleted would otherwise be sent back before they answer.
            state.lastPause = paused
            return paused
        }
        scan()
        step(.uploading)
        try await pushPending()
        state.lastPause = paused
        return paused
    }

    /// The notes written and removed on disk since the last call.
    func takeDiskChanges() -> (changed: [String], removed: [String]) {
        defer { changed = []; removed = [] }
        return (Array(changed.subtracting(removed)), Array(removed))
    }

    var trackedCount: Int { state.count }

    // MARK: Disk

    private func read(_ path: String) -> Local {
        let url = vault.url(for: path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            if FileManager.default.fileExists(atPath: Vault.evicted(url).path) { return .evicted }
            // Only a note truly gone reads as missing; an unreachable vault
            // folder is not a vault with no notes.
            return vault.isTrulyAbsent(path) ? .missing : .unreadable
        }
        guard let source = try? String(contentsOf: url, encoding: .utf8) else { return .unreadable }
        return .text(source, modifiedMs: Self.modifiedMs(url))
    }

    private func writeLocal(_ path: String, _ source: String?) throws {
        if let source {
            // Already on disk as is (a pull of our own push, a retried page):
            // no write, and no "changed" notice that would make the lists and
            // an open editor redo their work for nothing.
            if case .text(let current, _) = read(path), current == source {
                removed.remove(path)
                return
            }
            let url = vault.url(for: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try source.write(to: url, atomically: true, encoding: .utf8)
            removed.remove(path)
            changed.insert(path)
        } else {
            // To the vault's trash: a deletion from Kore Cloud stays recoverable here.
            _ = try vault.trash(path)
            removed.insert(path)
        }
    }

    /// Their text beside the note when keeping both is the only way to lose
    /// neither: "Note (conflict 2026-12-13 1952).md". It syncs like any note.
    private func keepConflictCopy(_ path: String, _ text: String) throws {
        let folder = (path as NSString).deletingLastPathComponent
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        let stamp = formatter.string(from: Date())
        var name = "\(stem) (conflict \(stamp)).md", n = 2
        func full(_ name: String) -> String { folder.isEmpty ? name : folder + "/" + name }
        while FileManager.default.fileExists(atPath: vault.url(for: full(name)).path) {
            name = "\(stem) (conflict \(stamp) \(n)).md"
            n += 1
        }
        try writeLocal(full(name), text)
        print("[kore-native] kept Kore Cloud's text of \(path) as \(full(name))")
    }

    private static func modifiedMs(_ url: URL) -> Int64? {
        guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    // MARK: Push

    /// What this iPhone would send for `path` now, or nil for nothing.
    private func outgoing(_ path: String, _ entry: Pending) -> CloudWrite? {
        let base = state.synced(path)
        let local: Local
        switch entry {
        case .merged(let source): local = .text(source, modifiedMs: nil)
        case .local: local = read(path)
        }
        switch local {
        case .unreadable, .evicted:
            return nil // not UTF-8, or not downloaded: leave it, on both sides
        case .missing:
            return base.map { CloudWrite(path: path, source: nil, baseVersion: $0.version) }
        case .text(let source, let modifiedMs):
            if source.utf8.count > Self.maxSourceBytes { return nil }
            if !Self.isNotePath(path) || NoteText.isPrivate(source) {
                // Became private: delete it there.
                return base.map { CloudWrite(path: path, source: nil, baseVersion: $0.version) }
            }
            if let base, NoteMerge.same(base.source, source) {
                // An echo of a write that already agrees: learn its mtime.
                if let modifiedMs, modifiedMs != base.modifiedMs { state.remember(path, modifiedMs: modifiedMs) }
                return nil
            }
            return CloudWrite(path: path, source: source, baseVersion: base?.version ?? 0)
        }
    }

    /// Settles one result; returns the retry after a lost race.
    private func settle(_ write: CloudWrite, _ result: CloudWriteResult) throws -> CloudWrite? {
        switch result {
        case .ok(let version):
            if let source = write.source {
                // The mtime only vouches for this text while the file still holds it.
                var modifiedMs: Int64 = 0
                if case .text(let local, let mtime) = read(write.path), NoteMerge.same(local, source) { modifiedMs = mtime ?? 0 }
                try state.remember(write.path, version: version, source: source, modifiedMs: modifiedMs)
            } else {
                state.forget(write.path)
            }
            return nil
        case .rejected(let reason):
            if reason == CloudClient.massDeletion { pending[write.path] = .local }
            else { print("[kore-native] Kore Cloud refused \(write.path): \(reason)") }
            return nil
        case .conflict(let version, let theirs):
            // Lost a race: someone wrote after the version this iPhone last saw.
            guard let mine = write.source else {
                guard let theirs else { return nil }
                if case .text(let local, _) = read(write.path) {
                    // Made private here (the file is still on disk), changed
                    // there: this copy is never written over. Theirs is kept
                    // beside it and the deletion goes again at their version.
                    if !NoteMerge.same(local, theirs) { try keepConflictCopy(write.path, theirs) }
                    try state.remember(write.path, version: version, source: theirs, modifiedMs: 0)
                    return CloudWrite(path: write.path, source: nil, baseVersion: version)
                }
                // Deleted here, changed there: their writing wins, the note comes back.
                try writeLocal(write.path, theirs)
                try state.remember(write.path, version: version, source: theirs, modifiedMs: 0)
                return nil
            }
            guard let theirs else {
                // Changed here, deleted there: recreate it over the tombstone.
                return CloudWrite(path: write.path, source: mine, baseVersion: version)
            }
            let base = state.synced(write.path)?.source ?? ""
            let merge = NoteMerge.merge(base: base, ours: mine, theirs: theirs, newer: .ours)
            if merge == nil { try keepConflictCopy(write.path, theirs) }
            let merged = merge ?? mine
            try state.remember(write.path, version: version, source: theirs, modifiedMs: 0)
            if NoteMerge.same(merged, theirs) {
                try writeLocal(write.path, merged)
                return nil
            }
            if !NoteMerge.same(merged, mine) { try writeLocal(write.path, merged) }
            return CloudWrite(path: write.path, source: merged, baseVersion: version)
        }
    }

    private func pushPending() async throws {
        let taken = pending
        pending = [:]
        do {
            try await push(taken)
        } catch {
            // Unreachable: keep everything queued. Re-sending a write that did
            // land is harmless: it now matches the agreed text.
            for (path, entry) in taken where pending[path] == nil { pending[path] = entry }
            throw error
        }
    }

    private func push(_ entries: [String: Pending]) async throws {
        var writes = entries.compactMap { outgoing($0.key, $0.value) }
        // The deletions the user said yes to go alone, confirmed; any other
        // deletion, even one that went missing since, is held again.
        let approved = writes.filter { $0.source == nil && confirmedPaths.contains($0.path) }
        writes.removeAll { $0.source == nil && confirmedPaths.contains($0.path) }
        // Every deletion decided as one set before anything goes (Kore's
        // createDeletionHold): a mass deletion, or any deletion once Kore
        // Cloud has held some, stays here until the user says yes.
        var hold = DeletionHold(holding: state.holdingDeletions)
        let tracked = state.count
        let (going, held) = hold.split(writes, isDeletion: { $0.source == nil }, tracked: tracked)
        state.holdingDeletions = hold.holding
        if !held.isEmpty {
            paused = .outgoing(deleted: held.count, tracked: tracked, paths: held.map(\.path).sorted())
            for write in held { pending[write.path] = .local }
        }
        if !approved.isEmpty { try await send(approved, confirm: true) }
        try await send(going, confirm: false)
    }

    private func send(_ first: [CloudWrite], confirm: Bool) async throws {
        var writes = first
        var round = 0
        while round < Self.maxPushRounds, !writes.isEmpty {
            var retries: [CloudWrite] = []
            for start in stride(from: 0, to: writes.count, by: CloudClient.pushBatch) {
                let batch = Array(writes[start..<min(start + CloudClient.pushBatch, writes.count)])
                let response = try await cloud.push(batch, confirmDeletions: confirm)
                if let held = response.paused {
                    state.holdingDeletions = true
                    let paths = zip(batch, response.results).compactMap { write, result -> String? in
                        if case .rejected(CloudClient.massDeletion) = result { return write.path } else { return nil }
                    }
                    paused = .outgoing(deleted: held.deleted, tracked: held.tracked, paths: paths)
                }
                for (write, result) in zip(batch, response.results) {
                    if let retry = try settle(write, result) { retries.append(retry) }
                }
            }
            writes = retries
            round += 1
        }
        for write in writes { pending[write.path] = .local }
    }

    /// The agents' writes pulled since the last call.
    func takeAgentWrites() -> [AgentWrite] {
        defer { agentWrites = [] }
        return agentWrites
    }

    // MARK: Pull

    /// Applies one remote change to disk and memory; an agent's write is
    /// remembered with the text it replaced here (agent ink).
    private func apply(_ change: CloudChange) throws {
        let base = state.synced(change.path)
        if let base, base.version >= change.version { return } // this iPhone's own write coming back
        if let agent = change.author, !agent.isEmpty {
            let before: String? = if case .text(let source, _) = read(change.path) { source } else { nil }
            if before.map({ !NoteMerge.same($0, change.source ?? "") }) ?? (change.source != nil) {
                let at = change.updatedAt.flatMap { try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) }
                    ?? change.updatedAt.flatMap { try? Date($0, strategy: .iso8601) } ?? Date()
                agentWrites.append(AgentWrite(path: change.path, agent: agent, why: change.why, atMs: Int64(at.timeIntervalSince1970 * 1000),
                                              seq: change.seq, before: before, after: change.source))
            }
        }
        let local = read(change.path)
        var localSource: String?
        var localMtime: Int64?
        switch local {
        case .text(let source, let mtime): (localSource, localMtime) = (source, mtime)
        case .unreadable, .evicted:
            // Leave a file we can't read alone, and keep the change to apply
            // once it can be read: past the cursor it would be gone for good.
            if case .evicted = local { try? FileManager.default.startDownloadingUbiquitousItem(at: vault.url(for: change.path)) }
            state.deferChange(change)
            return
        case .missing: break
        }
        if let mine = localSource, NoteText.isPrivate(mine) {
            // A private note is never written over nor merged into. Changed
            // there too: the push of its deletion meets their version and
            // keeps their text beside it (settle).
            if change.source == nil { state.forget(change.path) }
            return
        }
        let untouched = localSource != nil && base != nil && NoteMerge.same(localSource!, base!.source)

        guard let theirs = change.source else {
            // Deleted in Kore Cloud.
            if localSource == nil || untouched || base == nil {
                if localSource != nil { try writeLocal(change.path, nil) }
                state.forget(change.path)
            } else {
                // Edited here since: it stays, and the push recreates it there.
                try state.remember(change.path, version: change.version, source: base?.source ?? "", modifiedMs: base?.modifiedMs ?? 0)
                pending[change.path] = .local
            }
            return
        }
        guard let mine = localSource else {
            try writeLocal(change.path, theirs)
            try state.remember(change.path, version: change.version, source: theirs, modifiedMs: 0)
            return
        }
        if untouched || NoteMerge.same(mine, theirs) {
            var modifiedMs: Int64 = 0
            if NoteMerge.same(mine, theirs) { modifiedMs = localMtime ?? 0 } else { try writeLocal(change.path, theirs) }
            try state.remember(change.path, version: change.version, source: theirs, modifiedMs: modifiedMs)
            return
        }
        // Changed on both sides.
        if base == nil, state.cursor == 0 {
            // Joining: Kore Cloud's text wins; this iPhone's copy goes to the trash.
            try writeLocal(change.path, nil)
            try writeLocal(change.path, theirs)
            try state.remember(change.path, version: change.version, source: theirs, modifiedMs: 0)
            return
        }
        // Already paired, born on both sides since (today's daily, made by a
        // task added here and by the Mac): keep both, as a push conflict does.
        // Trashing this copy lost the iPhone's task.
        try state.remember(change.path, version: change.version, source: theirs, modifiedMs: 0)
        let merge = NoteMerge.merge(base: base?.source ?? "", ours: mine, theirs: theirs, newer: .theirs)
        if merge == nil { try keepConflictCopy(change.path, theirs) }
        let merged = merge ?? mine
        if !NoteMerge.same(merged, mine) { try writeLocal(change.path, merged) }
        if !NoteMerge.same(merged, theirs) { pending[change.path] = .merged(merged) }
    }

    private func pullAll() async throws {
        for change in state.takeDeferred() { try apply(change) }
        var cursor = state.cursor
        var limit = Self.page
        while true {
            let page: CloudChangePage
            do {
                page = try await cloud.changes(since: cursor, limit: limit)
            } catch CloudError.http(let code, let body, let path) where code >= 500 {
                // A page of large notes can be more than the Worker holds at
                // once (Cloudflare 1101, 1102): ask for fewer, down to one
                // note. A plain 503 is the service being unavailable, and an
                // error the Worker explained itself (a reason in the body) is
                // not the page's size either: asking again at once only adds
                // load to a service already in trouble.
                let tooBig = CloudError.cloudflareCode(body) != nil || (code != 503 && CloudError.reason(body) == nil)
                guard tooBig, limit > 1 else { throw CloudError.http(code, body, path: path) }
                limit = max(1, limit / 4)
                continue
            }
            limit = min(Self.page, limit * 2)
            let removing = page.changes.filter(wouldTrash).count
            let tracked = max(state.count, countLocalNotes())
            if !confirmIncoming, Self.isMassDeletion(removing, tracked) {
                paused = .incoming(deleted: removing, tracked: tracked)
                return
            }
            for change in page.changes { try apply(change) }
            cursor = page.cursor
            state.setCursor(cursor)
            state.save() // a first sync of thousands of notes keeps its place if the app is closed
            if !page.more { return }
        }
    }

    /// Whether applying `change` would take a note off this iPhone: a
    /// deletion of a note this vault synced, or one with no agreed text that
    /// is here (a fresh record after a reconnect), or joining's swap of a
    /// copy here for Kore Cloud's. Private notes are never touched.
    private func wouldTrash(_ change: CloudChange) -> Bool {
        if change.source == nil, state.entry(change.path) != nil { return true }
        guard state.entry(change.path) == nil, FileManager.default.fileExists(atPath: vault.url(for: change.path).path),
              case .text(let mine, _) = read(change.path), !NoteText.isPrivate(mine) else { return false }
        guard let theirs = change.source else { return true }
        return state.cursor == 0 && !NoteMerge.same(mine, theirs)
    }

    private func countLocalNotes() -> Int {
        if let localNotes { return localNotes }
        let count = vault.markdownPaths().filter { Self.isNotePath($0.path) }.count
        localNotes = count
        return count
    }

    /// Every note whose file changed since it was last agreed, or that is gone.
    private func scan() {
        var onDisk = Set<String>()
        for file in vault.markdownPaths() where Self.isNotePath(file.path) {
            onDisk.insert(file.path)
            let mtime = Int64((file.modified.timeIntervalSince1970 * 1000).rounded())
            if state.entry(file.path)?.modifiedMs != mtime, pending[file.path] == nil { pending[file.path] = .local }
        }
        // A note iOS evicted to iCloud is a hidden placeholder the listing
        // skips: it is still there, so it is asked back, never deleted.
        let evicted = vault.evictedNotePaths()
        for path in state.paths where !onDisk.contains(path) && pending[path] == nil {
            if evicted.contains(path) {
                try? FileManager.default.startDownloadingUbiquitousItem(at: vault.url(for: path))
                continue
            }
            pending[path] = .local
        }
    }

    // MARK: Rules shared with the Mac

    /// A relative `.md` path outside hidden folders (note-rules.ts `isNotePath`).
    static func isNotePath(_ path: String) -> Bool {
        path.hasSuffix(".md") && !path.hasPrefix("/") && !path.contains("\\")
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != ".." && !$0.hasPrefix(".") }
    }

    /// Kore's mass-deletion rule (sync/mass-deletion.ts): 100 notes, or a
    /// quarter of the vault once it is at least 20.
    static func isMassDeletion(_ deleted: Int, _ tracked: Int) -> Bool {
        deleted >= 100 || (deleted >= 20 && Double(deleted) >= Double(tracked) * 0.25)
    }
}
