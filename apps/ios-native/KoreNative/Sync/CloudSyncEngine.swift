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
/// - **Nothing is overwritten.** Lines changed two ways keep both versions
///   in the note, one after the other, even where the merge would give up;
///   never a copy file. A private note keeps its text and gets the other
///   device's edit inline, here only: it never goes up.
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
        /// Changes from Kore Cloud would delete `deleted` of `tracked` notes
        /// here: `paths`, every one of them, read to the end of the feed.
        case incoming(deleted: Int, tracked: Int, paths: [String])
        /// This iPhone would delete them in Kore Cloud; `paths` are the ones held here.
        case outgoing(deleted: Int, tracked: Int, paths: [String])
    }

    /// Largest note Kore Cloud stores (D1 caps a row at 2 MB), and the
    /// Worker's own words for one past it (apps/cloud/src/sync.ts).
    static let maxSourceBytes = 1_000_000
    /// Whether a note's text goes to Kore Cloud: a private or outsized one stays on the device.
    static func sends(_ text: String) -> Bool { !NoteText.isPrivate(text) && text.utf8.count <= maxSourceBytes }
    static let tooLarge = "larger than Kore Cloud stores (1 MB)"
    /// This app's own words: Kore Cloud only ever sees text.
    static let notText = "not UTF-8 text"
    private static let maxPushRounds = 3
    /// The most names tried for a note that shares its own with another.
    private static let maxNames = 100
    private static let page = 200

    /// `evicted`: iOS moved the note to iCloud, a placeholder stands in for
    /// it. It is still there, only not downloaded: never a deletion.
    private enum Local { case missing, evicted, unreadable, text(String, modifiedMs: Int64?) }

    private let cloud: CloudNotesAPI
    private let vault: Vault
    private let state: CloudSyncState
    /// Notes to compare with Kore Cloud and send, always as their files are then.
    private var pending: Set<String> = []
    /// Why this app wrote a note (a restore), by path: sent with the note's
    /// next push, so Kore Cloud keeps the text it replaces, then forgotten.
    private var reasons: [String: String] = [:]
    /// The user's yes, scoped to the pause they saw: the incoming deletions
    /// of exactly the paths listed, or the outgoing ones of exactly those.
    private var confirmedIncoming = Set<String>()
    private var confirmedPaths = Set<String>()
    private var paused: Paused?
    /// A run iOS gave the app in the background: nothing is deleted on
    /// either side and no pause changes, until the user is back.
    private var background = false
    /// This push's moves (deleted path → created path), kept for its batches.
    private var moves: [String: String] = [:]
    /// Notes this engine deleted in Kore Cloud, at the version it answered:
    /// the feed brings those deletions back, and a note restored here in the
    /// meantime (Undo) is not theirs to trash.
    private var deletedHere: [String: Int] = [:]
    /// Notes this engine wrote or removed on disk since the caller last asked.
    private var changed = Set<String>(), removed = Set<String>()
    /// Where the notes moved in Kore Cloud since then went, one move each.
    private var movedAway: [String: String] = [:]
    /// Notes this push found gone from Kore Cloud, before a pull told why.
    private var goneThere = Set<String>()
    /// Whether this engine compared the whole disk with what was agreed: the
    /// first cycle does, whatever was asked (path-sync.ts `scanned`).
    private var scanned = false
    /// Agents' writes pulled since the caller last asked (agent ink).
    private var agentWrites: [AgentWrite] = []

    init(access: CloudAccess, vault: Vault) {
        self.init(cloud: CloudClient(access: access), vault: vault, state: CloudSyncState(for: access, vault: vault.root))
    }

    /// Where this device is in Kore Cloud's change feed.
    var cursor: Int { state.cursor }

    init(cloud: CloudNotesAPI, vault: Vault, state: CloudSyncState) {
        self.cloud = cloud
        self.vault = vault
        self.state = state
    }

    /// Pull what changed in Kore Cloud, find what changed here, push it.
    /// `confirmDeletions` is the user's yes to a paused mass deletion.
    /// `background`: iOS woke the app (BackgroundSync). Notes come down and
    /// edits go up through every guard, but no deletion goes up, none comes
    /// down (it waits, deferred, for the next sync in the app), and a held
    /// deletion stays held. Cancelling stops between pages and batches.
    /// `scan: false`: pull, then push what `localChanged` named, without
    /// looking at every file.
    /// `shown`: the paths on screen when the user said yes; a pause that grew
    /// since (a poll, a flush) is only confirmed for those, and the rest stay
    /// held until they are shown and answered too.
    func sync(confirmDeletions: Bool = false, shown: Set<String>? = nil, background: Bool = false, scan scanning: Bool = true, step: @Sendable (SyncStep) -> Void = { _ in }) async throws -> Paused? {
        self.background = background
        if confirmDeletions, !background {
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
        step(.downloading)
        try await pullAll()
        if case .incoming = paused {
            // Nothing goes up while the user decides: a note here that Kore
            // Cloud deleted would otherwise be sent back before they answer.
            state.lastPause = paused
            return paused
        }
        if scanning || !scanned {
            scan()
            scanned = true
        }
        step(.uploading)
        try await pushPending()
        if !background { state.lastPause = paused }
        return paused
    }

    /// Notes changed on this device: the next `flush` (or sync) pushes them.
    func localChanged(_ paths: [String]) {
        for path in paths.map(VaultPath.canonical) where Self.isNotePath(path) { pending.insert(path) }
    }

    /// Pushes the notes `localChanged` named, and nothing else: no pull and no
    /// look at the other files, so an edit in a vault of thousands goes up as
    /// fast as in a small one (path-sync.ts `flush`). Before the first full
    /// cycle it is one.
    func flush() async throws -> Paused? {
        guard scanned else { return try await sync() }
        // Nothing goes up while an incoming wipe waits for the user.
        if case .incoming = state.lastPause { return state.lastPause }
        background = false
        paused = nil
        defer { state.save() }
        try await pushPending()
        state.lastPause = paused
        return paused
    }

    /// The notes written and removed on disk since the last call.
    func takeDiskChanges() -> (changed: [String], removed: [Departure]) {
        defer { changed = []; removed = []; movedAway = [:] }
        return (Array(changed.subtracting(removed)), removed.map { Departure(path: $0, movedTo: end(of: $0)) })
    }

    /// Where a note that moved, maybe more than once, is now; nil for a deletion.
    private func end(of path: String) -> String? {
        var passed: Set<String> = [path], at = path
        while let next = movedAway[at], passed.insert(next).inserted { at = next }
        return at == path ? nil : at
    }

    var trackedCount: Int { state.count }

    /// Whether the first pull has yet to end: a note not here may be on its way.
    var arriving: Bool { state.joining || state.hasNeverJoined }

    /// Notes Kore Cloud refused, with its reason: kept here, shown, and sent
    /// again by every full sync until Kore Cloud takes them.
    var refused: [String: String] { state.refused }

    /// The last text of a note this device and Kore Cloud share, with its version.
    func agreed(on path: String) -> (version: Int, source: String)? {
        state.synced(VaultPath.canonical(path)).map { ($0.version, $0.source) }
    }

    // MARK: Disk

    private func read(_ path: String) -> Local {
        let url = vault.url(for: path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            if FileManager.default.fileExists(atPath: Vault.evicted(url).path) { return .evicted }
            // Only a note truly gone reads as missing; an unreachable vault
            // folder is not a vault with no notes.
            return vault.isTrulyAbsent(path) ? .missing : .unreadable
        }
        // Asked first: a later write may have a later date, never an earlier one.
        let modifiedMs = Self.modifiedMs(url)
        guard let source = try? String(contentsOf: url, encoding: .utf8) else { return .unreadable }
        return .text(source, modifiedMs: modifiedMs)
    }

    /// Writes a note over the text it was decided from, `known` (nil: no
    /// file), inside `Vault.deciding`: another app may have written since.
    private func writeLocal(_ path: String, _ source: String, over known: String?) throws {
        removed.remove(path)
        // Already on disk as is (a pull of our own push, a retried page):
        // no write, and no "changed" notice that would make the lists and
        // an open editor redo their work for nothing.
        if known == source { return }
        try Vault.put(source, at: vault.url(for: path), over: known)
        changed.insert(path)
    }

    /// To the vault's trash: a deletion from Kore Cloud stays recoverable here.
    private func trashLocal(_ path: String, holding known: String) throws {
        try vault.trash(path) { try Vault.existingText($0) == known }
        removed.insert(path)
    }

    /// `local` with `theirs` kept in it (NoteMerge.keepBoth, or `union` with no known `base`), and a private
    /// note stays private: should a clash take its `private:` line, theirs
    /// goes under this note's own text instead.
    private static func keepingBoth(base: String?, local: String, theirs: String, newer: NoteMerge.Newer = .ours) -> String {
        let kept = if let base { NoteMerge.keepBoth(base: base, ours: local, theirs: theirs, newer: newer) } else { NoteMerge.union(ours: local, theirs: theirs, newer: newer) }
        guard NoteText.isPrivate(local), !NoteText.isPrivate(kept) else { return kept }
        let body = NoteMerge.splitHeader(theirs).1
        return local + (local.hasSuffix("\n") ? "\n" : "\n\n") + body
    }

    /// The text the note here and `theirs`, its `version` in Kore Cloud, both
    /// come from; nil when it is not known.
    private func sharedText(_ path: String, before version: Int, _ theirs: String) -> String? {
        state.isLeaving(path) ? sharedTextOfOneLeaving(path, before: version, theirs) : state.mergeBase(path)
    }

    /// The same for a note this device takes out of Kore Cloud: only the very
    /// next version is known to come from the text agreed on. This device's
    /// own deletion may be among the ones between, its answer lost, and a
    /// device that never saw this note's last lines may have made it again
    /// since. So a line `theirs` lacks was not taken out there: it is no part
    /// of what they share.
    private func sharedTextOfOneLeaving(_ path: String, before version: Int, _ theirs: String) -> String? {
        guard let agreed = state.synced(path) else { return nil }
        return agreed.version == version - 1 ? agreed.source : NoteMerge.common(agreed.source, theirs)
    }

    private static func modifiedMs(_ url: URL) -> Int64? {
        guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
        return FileDate.kept(date)
    }

    // MARK: Push

    /// What this iPhone would send for `path` now.
    private func outgoing(_ path: String) -> CloudOutgoing<CloudWrite> {
        let base = state.synced(path)
        switch read(path) {
        case .evicted:
            return .undecided // not downloaded: leave it, on both sides
        case .unreadable:
            // Its bytes are here but they are no text: it stays, listed.
            return (try? Data(contentsOf: vault.url(for: path))) == nil ? .undecided : .kept(Self.notText)
        case .missing:
            return state.entry(path).map { .send(CloudWrite(path: path, source: nil, baseVersion: $0.version)) } ?? .nothing
        case .text(let source, let modifiedMs):
            if !Self.isNotePath(path) || NoteText.isPrivate(source) {
                // Became private: delete it there, its kept versions too,
                // whatever its size now.
                return state.entry(path).map { .send(CloudWrite(path: path, source: nil, baseVersion: $0.version, purge: true)) } ?? .nothing
            }
            if source.utf8.count > Self.maxSourceBytes { return .kept(Self.tooLarge) }
            // Version 0: not known to agree any more, whatever the text says (CloudSyncState.useOneSpelling).
            if let base, base.version > 0, !state.isGone(path), NoteMerge.same(base.source, source) {
                // Nothing to send, so no reason to carry to a later write.
                reasons[path] = nil
                // An echo of a write that already agrees: learn its mtime.
                if let modifiedMs, modifiedMs != base.modifiedMs { state.remember(path, modifiedMs: modifiedMs) }
                return .nothing
            }
            return .send(CloudWrite(path: path, source: source, baseVersion: base?.version ?? 0))
        }
    }

    /// Settles one result; returns the retry after a lost race.
    private func settle(_ write: CloudWrite, _ result: CloudWriteResult) throws -> CloudWrite? {
        if write.source == nil { state.deletionAnswered(write.path) }
        return try vault.deciding(write.path) { try settleAlone(write, result) }
    }

    private func settleAlone(_ write: CloudWrite, _ result: CloudWriteResult) throws -> CloudWrite? {
        switch result {
        case .ok(let version):
            if let source = write.source {
                // The mtime only vouches for this text while the file still holds it.
                var modifiedMs: Int64 = 0
                if case .text(let local, let mtime) = read(write.path), NoteMerge.same(local, source) { modifiedMs = mtime ?? 0 }
                try state.remember(write.path, version: version, source: source, modifiedMs: modifiedMs)
            } else {
                state.forget(write.path)
                deletedHere[write.path] = version
            }
            state.clearRefusal(write.path)
            return nil
        case .rejected(let reason):
            if reason == CloudClient.massDeletion {
                pending.insert(write.path)
            } else {
                // Never dropped: the note stays as it is here, listed with
                // Kore Cloud's reason, and the next full sync sends it again.
                print("[kore-native] Kore Cloud refused \(write.path): \(reason)")
                state.refuse(write.path, reason)
            }
            return nil
        case .conflict(let version, let theirs):
            // Lost a race: someone wrote after the version this iPhone last saw.
            let onDisk: String?
            switch read(write.path) {
            case .unreadable, .evicted:
                // Never written over blind: decided once the file can be read.
                pending.insert(write.path)
                return nil
            case .missing: onDisk = nil
            case .text(let local, _): onDisk = local
            }
            guard var mine = write.source else {
                guard let theirs else { return nil }
                if write.purge {
                    // Made private here, changed there: their text joins the
                    // note here under its own properties, and the deletion goes again over it.
                    if let onDisk {
                        let kept = Self.keepingBoth(base: sharedTextOfOneLeaving(write.path, before: version, theirs), local: onDisk, theirs: theirs)
                        if !NoteMerge.same(kept, onDisk) { try writeLocal(write.path, kept, over: onDisk) }
                    }
                    return CloudWrite(path: write.path, source: nil, baseVersion: version, purge: true)
                }
                if let onDisk {
                    // Back on disk since the deletion was decided: the file
                    // stays, takes their edit inline and goes up merged.
                    let kept = Self.keepingBoth(base: sharedTextOfOneLeaving(write.path, before: version, theirs), local: onDisk, theirs: theirs)
                    if !NoteMerge.same(kept, onDisk) { try writeLocal(write.path, kept, over: onDisk) }
                    try state.remember(write.path, version: version, source: theirs, modifiedMs: 0)
                    return NoteMerge.same(kept, theirs) ? nil : CloudWrite(path: write.path, source: kept, baseVersion: version)
                }
                // Deleted here, changed there: their writing wins, the note comes back.
                try writeLocal(write.path, theirs, over: nil)
                try state.remember(write.path, version: version, source: theirs, modifiedMs: 0)
                return nil
            }
            // The person may have kept typing while this push was on its way:
            // what the file says now is their text, not what was sent.
            guard let onDisk else {
                pending.insert(write.path)
                return nil
            }
            if !NoteMerge.same(onDisk, mine) {
                if NoteText.isPrivate(onDisk) {
                    pending.insert(write.path)
                    return nil
                }
                mine = onDisk
            }
            guard let theirs else {
                // Gone there since this device last looked: only a pull says
                // whether it moved, and where these words go.
                if let known = state.entry(write.path)?.version, known != 0, known < version, goneThere.insert(write.path).inserted {
                    pending.insert(write.path)
                    return nil
                }
                // Changed here, deleted there: recreate it over the tombstone.
                return CloudWrite(path: write.path, source: mine, baseVersion: version)
            }
            let merged = Self.keepingBoth(base: sharedText(write.path, before: version, theirs), local: mine, theirs: theirs)
            // On disk first: agreed on before it is there, a write the disk
            // refuses would leave their lines read as taken out here.
            if !NoteMerge.same(merged, mine) { try writeLocal(write.path, merged, over: onDisk) }
            try state.remember(write.path, version: version, source: theirs, modifiedMs: 0)
            if NoteMerge.same(merged, theirs) { return nil }
            return CloudWrite(path: write.path, source: merged, baseVersion: version)
        }
    }

    /// Pushes what waits. Notes Kore Cloud no longer has where this device
    /// last saw them are pulled first, then pushed.
    private func pushPending() async throws {
        goneThere = []
        try await pushOnce()
        guard !goneThere.isEmpty else { return }
        try await pullAll()
        if case .incoming = paused { return }
        try await pushOnce()
    }

    private func pushOnce() async throws {
        let taken = pending
        pending = []
        do {
            try await push(taken)
        } catch {
            // Unreachable: keep everything queued, to be read again from disk
            // (a merge is written there before it goes). Re-sending a write
            // that did land is harmless: it now matches the agreed text.
            pending.formUnion(taken)
            throw error
        }
        // A deletion waits for the app, this one too.
        if !background { for path in taken { try await purgeTwins(of: path) } }
    }

    /// A private note leaves Kore Cloud with every second copy of it this
    /// device knows (`landTwin`). The one thing ever sent under another
    /// spelling. Text a copy gained meanwhile joins the note here first.
    private func purgeTwins(of path: String) async throws {
        for twin in VaultPath.otherSpellings(path) {
            guard let known = state.twinText(twin), case .text(let secret, _) = read(path), NoteText.isPrivate(secret) else { continue }
            var version = 0
            for _ in 0..<Self.maxPushRounds {
                let write = CloudWrite(path: twin, source: nil, baseVersion: version, purge: true)
                switch try await cloud.push([write], confirmDeletions: false).results.first {
                case .conflict(let current, .some(let theirs)):
                    try vault.deciding(path) {
                        if !NoteMerge.same(theirs, known), case .text(let local, _) = read(path) {
                            try writeLocal(path, Self.keepingBoth(base: known, local: local, theirs: theirs), over: local)
                        }
                    }
                    try state.rememberTwin(twin, theirs)
                    version = current
                    continue
                case .ok, .conflict: try state.rememberTwin(twin, nil)
                case .rejected, nil: break // it stays known: the next sync tries again
                }
                break
            }
        }
    }

    private func push(_ paths: Set<String>) async throws {
        var writes: [CloudWrite] = []
        for path in paths {
            switch outgoing(path) {
            case .send(let write): writes.append(write)
            case .nothing: state.clearRefusal(path) // nothing left to send: no longer waiting
            case .kept(let reason): state.refuse(path, reason)
            case .undecided: break
            }
        }
        let renamed = vault.renamedInCapitals(writes.filter { $0.source != nil && state.entry($0.path) == nil }.map(\.path), tracked: state.paths)
        writes.removeAll { renamed[$0.path] != nil }
        for old in renamed.keys { state.entry(old).map { writes.append(CloudWrite(path: old, source: nil, baseVersion: $0.version)) } }
        // A move deletes a path and creates one of the same name elsewhere:
        // nothing is lost, so the guard leaves it out of its count.
        moves = CloudMoves.pair(
            deleted: writes.filter { $0.source == nil && !$0.purge }.map(\.path),
            created: writes.filter { $0.source != nil && $0.baseVersion == 0 }.map(\.path)
        ).merging(renamed) { $1 }
        let isLoss = { (write: CloudWrite) in write.source == nil && self.moves[write.path] == nil }
        if background {
            // Deletions wait for the app: the hold and its question are the
            // user's. A move asks nothing, so it goes whole.
            for write in writes where isLoss(write) { pending.insert(write.path) }
            try await send(writes.filter { !isLoss($0) }, confirm: false)
            return
        }
        // The deletions the user said yes to go alone, confirmed; any other
        // deletion, even one that went missing since, is held again.
        let approved = writes.filter { $0.source == nil && confirmedPaths.contains($0.path) }
        writes.removeAll { $0.source == nil && confirmedPaths.contains($0.path) }
        // Every deletion decided as one set before anything goes (Kore's
        // createDeletionHold): a mass deletion, or any deletion once Kore
        // Cloud has held some, stays here until the user says yes.
        var hold = DeletionHold(holding: state.holdingDeletions)
        let tracked = state.count
        let (going, held) = hold.split(writes, isDeletion: isLoss)
        state.holdingDeletions = hold.holding
        if !held.isEmpty {
            paused = .outgoing(deleted: held.count, tracked: tracked, paths: held.map(\.path).sorted())
            for write in held { pending.insert(write.path) }
        }
        if !approved.isEmpty { try await send(approved, confirm: true) }
        try await send(going, confirm: false)
    }

    private func send(_ first: [CloudWrite], confirm: Bool) async throws {
        var writes = first
        var round = 0
        while round < Self.maxPushRounds, !writes.isEmpty {
            var retries: [CloudWrite] = []
            let agents = AgentJournal.writers(of: writes.lazy.filter { $0.source != nil }.map(\.path), in: vault)
            let batches = CloudMoves.batches(writes, size: CloudClient.pushBatch, path: \.path, moves: moves).map { batch in
                batch.map { write -> CloudWrite in
                    var write = write
                    // A move is one write in two halves.
                    let agent = agents[write.source == nil ? moves[write.path] ?? "" : write.path]
                    write.author = agent?.agent
                    write.why = write.source == nil ? agent?.why : reasons[write.path] ?? agent?.why
                    return write
                }
            }
            for group in Self.groups(batches) {
                try Task.checkCancellation()
                for write in group.joined() where write.baseVersion == 0 {
                    if let source = write.source { try state.rememberSending(write.path, source) }
                }
                state.rememberDeleting(Dictionary(group.joined().filter { $0.source == nil }.map { ($0.path, $0.baseVersion) }, uniquingKeysWith: { $1 }))
                // One push lost leaves the answers of the others true: they
                // are settled first, or their notes would come back as changes.
                var lost: Error?
                for (batch, answer) in await pushTogether(group, confirm: confirm) {
                    let response: CloudPushResult
                    switch answer {
                    case .success(let result): response = result
                    case .failure(let error):
                        lost = lost ?? error
                        continue
                    }
                    if let held = response.paused {
                        state.holdingDeletions = true
                        let paths = zip(batch, response.results).compactMap { write, result -> String? in
                            if case .rejected(CloudClient.massDeletion) = result { return write.path } else { return nil }
                        }
                        paused = .outgoing(adding: paths, deleted: held.deleted, tracked: held.tracked, to: paused)
                    }
                    for (write, result) in zip(batch, response.results) {
                        if case .conflict = result {} else { reasons[write.path] = nil }
                        if let retry = try settle(write, result) { retries.append(retry) }
                    }
                }
                if let lost { throw lost }
            }
            writes = retries
            round += 1
        }
        for write in writes { pending.insert(write.path) }
    }

    /// Pushes sent side by side: 4 of 5 notes, the 20 a Mac sends at once.
    /// The notes go without `meta`, which holds a push to 5 but has Kore
    /// Cloud index them with its own parser. A push that deletes goes alone,
    /// so the guard against a mass deletion counts them in order.
    static func groups(_ batches: [[CloudWrite]]) -> [[[CloudWrite]]] {
        var out: [[[CloudWrite]]] = []
        var open = false
        for batch in batches {
            let deletes = batch.contains { $0.source == nil }
            if open, !deletes, out[out.count - 1].count < 4 { out[out.count - 1].append(batch) } else { out.append([batch]) }
            open = !deletes
        }
        return out
    }

    private func pushTogether(_ group: [[CloudWrite]], confirm: Bool) async -> [([CloudWrite], Result<CloudPushResult, Error>)] {
        let cloud = self.cloud
        return await withTaskGroup(of: (Int, Result<CloudPushResult, Error>).self) { tasks in
            for (n, batch) in group.enumerated() {
                tasks.addTask { (n, await Self.answer(cloud, batch, confirm: confirm)) }
            }
            var out: [(Int, Result<CloudPushResult, Error>)] = []
            for await answer in tasks { out.append(answer) }
            return out.sorted { $0.0 < $1.0 }.map { (group[$0.0], $0.1) }
        }
    }

    /// One push and how it went. On its own, never as two returns of `(n, …)`
    /// in the task: optimised Swift 6.4 hands back a wrong `n` for those, so
    /// one batch's answers were settled on another batch's notes.
    private static func answer(_ cloud: CloudNotesAPI, _ batch: [CloudWrite], confirm: Bool) async -> Result<CloudPushResult, Error> {
        do { return .success(try await cloud.push(batch, confirmDeletions: confirm)) } catch { return .failure(error) }
    }

    /// Says why this app is about to write a note (a restore), before writing
    /// it: its next push carries the reason.
    func noteReason(_ path: String, why: String) {
        reasons[path] = why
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
        let known = state.entry(change.path)
        if let known, known.version >= change.version { return } // this iPhone's own write coming back
        if isOwnDeletion(change) { return }
        deletedHere[change.path] = nil
        if background, change.movedTo == nil, wouldTrash(change) {
            state.deferChange(change)
            return
        }
        if let agent = change.author, !agent.isEmpty {
            let before: String? = if case .text(let source, _) = read(change.path) { source } else { nil }
            if before.map({ !NoteMerge.same($0, change.source ?? "") }) ?? (change.source != nil) {
                let at = change.updatedAt.flatMap { try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) }
                    ?? change.updatedAt.flatMap { try? Date($0, strategy: .iso8601) } ?? Date()
                let write = AgentWrite(path: change.path, agent: agent, why: change.why, atMs: Int64(at.timeIntervalSince1970 * 1000),
                                       seq: change.seq, before: before, after: change.source)
                agentWrites.append(write)
                // Before the note is on disk: a backup that finds it there
                // first would sign it as the owner's.
                try? AgentJournal.record([write], in: vault.root)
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
            // A private note is never written over and never goes up.
            guard let theirs = change.source else { state.forget(change.path); return }
            guard known != nil || state.hasSent(change.path, theirs) else {
                // A note of the same name this iPhone never shared: theirs,
                // left alone, and kept to land once this one has moved away.
                state.deferChange(change)
                return
            }
            // Made private here, edited there: their edit lands inline, here
            // only, and the deletion that follows takes it off Kore Cloud.
            let kept = Self.keepingBoth(base: sharedTextOfOneLeaving(change.path, before: change.version, theirs), local: mine, theirs: theirs)
            if !NoteMerge.same(kept, mine) { try writeLocal(change.path, kept, over: mine) }
            try state.remember(change.path, version: change.version, source: theirs, modifiedMs: 0)
            pending.insert(change.path)
            return
        }
        let shared = sharedText(change.path, before: change.version, change.source ?? "")
        let untouched = if let localSource, let shared, known != nil { NoteMerge.same(localSource, shared) } else { false }

        guard let theirs = change.source else {
            // Also of a note never here: a move may have passed through it.
            movedAway[change.path] = change.movedTo
            if localSource != nil, state.synced(change.path) == nil, !vault.lists(change.path) {
                // Never here: the disk found another note, whose name has other capitals.
                state.forget(change.path)
                return
            }
            if localSource != nil, state.hasDeleted(change.path, at: change.version) {
                // This iPhone's own deletion, its answer lost, and the note
                // was put back since: it goes up again as a new one.
                state.forget(change.path)
                pending.insert(change.path)
                return
            }
            // Deleted in Kore Cloud. A note born here since this device
            // joined was never the one deleted there: it stays.
            if localSource == nil || untouched || (known == nil && state.joining) {
                if let localSource { try trashLocal(change.path, holding: localSource) }
                state.forget(change.path)
            } else if let mine = localSource, known != nil, let new = change.movedTo,
                      try carry(mine, of: change, to: new) {
                try trashLocal(change.path, holding: mine)
                state.forget(change.path)
            } else {
                // Edited here since, or new here: it stays, and the push recreates it there.
                try state.rememberGone(change.path, version: change.version)
                pending.insert(change.path)
            }
            return
        }
        guard let mine = localSource else {
            try writeLocal(change.path, theirs, over: nil)
            try state.remember(change.path, version: change.version, source: theirs, modifiedMs: 0)
            return
        }
        if untouched || NoteMerge.same(mine, theirs) {
            var modifiedMs: Int64 = 0
            if NoteMerge.same(mine, theirs) { modifiedMs = localMtime ?? 0 } else { try writeLocal(change.path, theirs, over: mine) }
            try state.remember(change.path, version: change.version, source: theirs, modifiedMs: modifiedMs)
            return
        }
        // Changed on both sides.
        if known == nil, state.joining, state.cursor == 0 {
            // Joining: Kore Cloud's text wins; this iPhone's copy goes to the trash.
            try trashLocal(change.path, holding: mine)
            try writeLocal(change.path, theirs, over: nil)
            try state.remember(change.path, version: change.version, source: theirs, modifiedMs: 0)
            return
        }
        // Already paired, born on both sides since (today's daily, made by a
        // task added here and by the Mac): keep both, as a push conflict does.
        // Trashing this copy lost the iPhone's task.
        let merged = Self.keepingBoth(base: shared, local: mine, theirs: theirs, newer: .theirs)
        if !NoteMerge.same(merged, mine) { try writeLocal(change.path, merged, over: mine) }
        try state.remember(change.path, version: change.version, source: theirs, modifiedMs: 0)
        if !NoteMerge.same(merged, theirs) { pending.insert(change.path) }
    }

    /// Another device moved a note that has words of this one not sent yet:
    /// they join it at `new`, and go up from there. False when it is not here:
    /// not arrived, another note of that name, or the same file on a disk that
    /// takes other capitals for the same name.
    private func carry(_ mine: String, of change: CloudChange, to new: String) throws -> Bool {
        let old = change.path
        guard new.compare(old, options: .caseInsensitive) != .orderedSame, state.synced(new) != nil,
              case .text(let there, _) = read(new), !NoteText.isPrivate(there), state.hasSent(old, there) else { return false }
        try writeLocal(new, Self.keepingBoth(base: sharedText(old, before: change.version, there), local: mine, theirs: there), over: there)
        pending.insert(new)
        return true
    }

    /// Applies `change`. One kept from an earlier pull is behind the cursor:
    /// it stays kept when it can't land (the disk is full).
    private func land(_ change: CloudChange) throws {
        let wasKept = state.takeDeferred(change)
        do { try vault.writing(change.path, change.movedTo ?? change.path) { try vault.deciding(change.path) { try apply(change) } } } catch {
            if wasKept { state.deferChange(change) }
            throw error
        }
        if change.source == nil, case .missing = read(change.path) { state.dropTwins(of: change.path, before: change.seq) }
    }

    /// Takes in a change to a second copy of a note: the same file under the
    /// other spelling of its path, which older apps sent up as a note of its
    /// own (VaultPath.canonical). Its writing joins the note; it never
    /// deletes or replaces it, and nothing is sent to the copy again, save
    /// `purgeTwins`. False when the note can't be read, or settled, now.
    private func landTwin(_ twin: CloudChange) throws -> Bool {
        // The copy went away, not the note.
        guard let theirs = twin.source else { try state.rememberTwin(twin.path, nil); return true }
        let path = VaultPath.canonical(twin.path)
        if state.isDeferred(path) { return false }
        return try vault.deciding(path) { try joinTwin(twin.path, theirs, into: path) }
    }

    private func joinTwin(_ twin: String, _ theirs: String, into path: String) throws -> Bool {
        switch read(path) {
        case .unreadable, .evicted: return false
        case .missing:
            try writeLocal(path, theirs, over: nil)
            pending.insert(path)
        case .text(let mine, _):
            let base = state.twinText(twin)
            // A private note of the same name this device never shared: theirs, left alone.
            if NoteText.isPrivate(mine), base == nil, state.entry(path) == nil { return true }
            // An old copy or a new one, there is no telling on a device that
            // joins. The note is Kore Cloud's, and the copy stays there.
            if NoteMerge.same(mine, theirs) || (base == nil && state.joining) { break }
            let merged = Self.keepingBoth(base: base, local: mine, theirs: theirs)
            if !NoteMerge.same(merged, mine) { try writeLocal(path, merged, over: mine) }
            pending.insert(path)
        }
        try state.rememberTwin(twin, theirs)
        return true
    }

    private func pullAll() async throws {
        // A wipe split over many pages is still one wipe (path-sync.ts):
        // what would leave this disk adds up over the whole pull, against
        // what this device tracked when it began plus the untracked notes
        // here that the pull would trash. None of it lands before the last
        // page shows the pull is no wipe, and the saved cursor stays before
        // the first one, so a pause repeats until the yes.
        if state.hasNeverJoined { state.joining = true }
        var removals: [CloudChange] = []
        var losing = Set<String>()
        var tracked = state.count
        // Once the pull is a mass deletion the user hasn't said yes to,
        // nothing more lands: the rest of the feed is only read, so the
        // question lists every note it would take.
        var holding = false
        /// Applies what takes nothing off this iPhone and keeps the rest for last.
        func take(_ changes: [CloudChange]) throws {
            var updates: [CloudChange] = []
            for change in changes {
                guard VaultPath.isCanonical(change.path) else { state.deferChange(change); continue }
                guard wouldTrash(change) else { updates.append(change); continue }
                removals.append(change)
                // Half of a move takes nothing away: never counted.
                if change.movedTo != nil || !losing.insert(change.path).inserted { continue }
                if state.entry(change.path) == nil { tracked += 1 }
            }
            if !holding, !background, Self.needsYes(losing, confirmed: confirmedIncoming) { holding = true }
            if holding { return }
            for change in updates {
                if isNamesake(change, seenAll: false) { removals.append(change) } else { try land(change) }
            }
        }
        try take(state.deferred)
        var cursor = state.cursor
        var limit = Self.page
        while true {
            try Task.checkCancellation()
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
            try take(page.changes)
            cursor = page.cursor
            if !holding, removals.isEmpty {
                state.setCursor(cursor)
                state.save() // a first sync of thousands of notes keeps its place if the app is closed
            }
            if !page.more { break }
        }
        if holding {
            paused = .incoming(deleted: losing.count, tracked: tracked, paths: losing.sorted())
            return
        }
        // A name deleted in the same pull was renamed to the other capitals.
        let deleted = PathsByName(removals.filter { $0.source == nil }.map(\.path))
        for change in removals where change.source != nil {
            if deleted[change.path] == nil, isNamesake(change, seenAll: true) { try await giveOtherName(change) } else { try land(change) }
        }
        removals.removeAll { $0.source != nil }
        let staying = PathsByName(removals.isEmpty ? [] : Set(state.paths).subtracting(removals.map(\.path)))
        for change in removals {
            if let kept = staying[change.path], try vault.respell(change.path, as: kept) {
                state.forget(change.path)
                removed.insert(change.path)
                movedAway[change.path] = kept
                changed.insert(kept)
                continue
            }
            try land(change)
        }
        for twin in state.deferredTwins {
            if try landTwin(twin) { _ = state.takeDeferred(twin) }
        }
        state.setCursor(cursor)
        state.joining = false
        state.forgetDeletionsSent()
        state.save()
    }

    /// Whether `change` is a second note whose name differs only by capitals
    /// from one here: this disk has one file for the two. Until the whole pull
    /// is `seenAll`, a device that joins can't tell it from the same note.
    private func isNamesake(_ change: CloudChange, seenAll: Bool) -> Bool {
        guard let theirs = change.source, change.version > state.entry(change.path)?.version ?? 0,
              case .text(let mine, _) = read(change.path), !NoteMerge.same(mine, theirs),
              let listed = vault.listing(of: change.path), listed != change.path else { return false }
        if state.entry(listed) != nil { return true }
        return state.entry(change.path) == nil && !(state.joining && seenAll)
    }

    /// Two notes whose names differ only by capitals can't both be on this
    /// disk: the second takes another name, "idee 2", on every device. It is
    /// in Kore Cloud and here under that name before the old one goes.
    private func giveOtherName(_ change: CloudChange) async throws {
        guard let source = change.source else { return }
        // Kept until the old name is gone: held or stopped halfway, a later pull goes on from the copy it finds.
        state.deferChange(change)
        guard try await isCopied(source, from: change) else { return }
        let deletion = CloudWrite(path: change.path, source: nil, baseVersion: change.version)
        switch try await cloud.push([deletion], confirmDeletions: false).results.first {
        case .ok(let version), .conflict(let version, nil):
            _ = state.takeDeferred(change)
            state.forget(change.path)
            pending.remove(change.path)
            deletedHere[change.path] = version
        case .conflict: _ = state.takeDeferred(change) // written there meanwhile: that text is in the next pull
        case .rejected, nil: break
        }
    }

    /// Whether `source` is now a note of its own, under the first free name after `change`'s.
    private func isCopied(_ source: String, from change: CloudChange) async throws -> Bool {
        let tracked = PathsByName(state.paths)
        for number in 2...Self.maxNames {
            let name = "\(change.path.dropLast(3)) \(number).md"
            if let known = tracked[name] {
                if state.synced(known).map({ NoteMerge.same($0.source, source) }) ?? false { return true }
                continue
            }
            if FileManager.default.fileExists(atPath: vault.url(for: name).path) { continue }
            switch try await cloud.push([CloudWrite(path: name, source: source, baseVersion: 0)], confirmDeletions: false).results.first {
            case .ok(let version):
                try land(CloudChange(path: name, source: source, version: version, seq: change.seq, author: change.author, why: change.why, updatedAt: change.updatedAt))
                return true
            case .conflict: continue // another device took that name
            case .rejected, nil: return false
            }
        }
        return false
    }

    private func isOwnDeletion(_ change: CloudChange) -> Bool {
        change.source == nil && deletedHere[change.path].map { change.version <= $0 } ?? false
    }

    /// Whether applying `change` would take a note off this iPhone: a
    /// deletion of a note this vault synced, or, while joining, one of a note
    /// here with no agreed text (a fresh record after a reconnect), or the
    /// swap of a copy here for Kore Cloud's. Private notes are never touched.
    private func wouldTrash(_ change: CloudChange) -> Bool {
        if isOwnDeletion(change) { return false }
        if change.source == nil, state.entry(change.path) != nil { return true }
        guard state.entry(change.path) == nil, FileManager.default.fileExists(atPath: vault.url(for: change.path).path),
              case .text(let mine, _) = read(change.path), !NoteText.isPrivate(mine) else { return false }
        guard let theirs = change.source else { return state.joining && vault.lists(change.path) }
        return state.joining && state.cursor == 0 && !NoteMerge.same(mine, theirs)
    }

    /// Every note whose file changed since it was last agreed, or that is gone.
    private func scan() {
        var onDisk = Set<String>()
        for file in vault.markdownPaths() where Self.isNotePath(file.path) {
            onDisk.insert(file.path)
            if !FileDate.isKept(state.entry(file.path)?.modifiedMs, file.modified) { pending.insert(file.path) }
        }
        // A note iOS evicted to iCloud is a hidden placeholder the listing
        // skips: it is still there, so it is asked back, never deleted.
        let evicted = vault.evictedNotePaths()
        for path in state.paths where !onDisk.contains(path) && !pending.contains(path) {
            if evicted.contains(path) {
                try? FileManager.default.startDownloadingUbiquitousItem(at: vault.url(for: path))
                continue
            }
            pending.insert(path)
        }
        // What Kore Cloud refused goes again, whether or not it changed since.
        pending.formUnion(state.refused.keys)
    }

    // MARK: Rules shared with the Mac

    /// A relative `.md` path outside hidden folders (note-rules.ts `isNotePath`).
    static func isNotePath(_ path: String) -> Bool {
        path.hasSuffix(".md") && !path.hasPrefix("/") && !path.contains("\\")
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != ".." && !$0.hasPrefix(".") }
    }

    /// Deleting this many files at once waits for the user's yes, whatever the
    /// vault's size (Mario, 2026-12-15). Kore's sync/mass-deletion.ts.
    static let massDeletionFiles = 20

    static func isMassDeletion(_ deleted: Int) -> Bool { deleted >= massDeletionFiles }

    /// Whether what a pull would take off this device waits for the user: a
    /// mass deletion, unless their yes covered every one of these paths.
    static func needsYes(_ losing: Set<String>, confirmed: Set<String>) -> Bool {
        isMassDeletion(losing.count) && !losing.isSubset(of: confirmed)
    }
}

/// What one path asks of a push. Every path ends listed or not: a note
/// this device keeps from Kore Cloud is never skipped in silence.
enum CloudOutgoing<Write> {
    case send(Write)
    /// In step with Kore Cloud, or never meant for it (private, not a note).
    case nothing
    /// Not downloaded or not readable: a later sync decides.
    case undecided
    /// Kept on this device, with the reason the Worker itself would give.
    case kept(String)
}

extension CloudSyncEngine.Paused {
    /// An outgoing pause listing every path held so far in this sync: Kore
    /// Cloud holds one push at a time, and the yes covers the whole list.
    static func outgoing(adding paths: [String], deleted: Int, tracked: Int, to earlier: Self?) -> Self {
        guard case .outgoing(let before, _, let heldBefore) = earlier else { return .outgoing(deleted: deleted, tracked: tracked, paths: paths.sorted()) }
        let all = Set(heldBefore).union(paths)
        return .outgoing(deleted: max(before, deleted, all.count), tracked: tracked, paths: all.sorted())
    }
}
