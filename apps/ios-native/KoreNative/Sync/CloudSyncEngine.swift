import Foundation

/// The parts of Kore Cloud note sync needs, so tests can stand in for it.
protocol CloudNotesAPI: Sendable {
    func changes(since: Int, limit: Int) async throws -> CloudChangePage
    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult
}

extension CloudClient: CloudNotesAPI {}

/// Two-way sync between the iPhone's vault and Kore Cloud, the same engine as
/// the Mac's (packages/core/src/cloud/sync-engine.ts), with this iPhone as a
/// paired device. What it shares with file sync is `PathSync`'s: the cycle,
/// the queue and the guards. Here is what only a note needs:
///
/// - **Byte for byte.** A note travels as its exact text.
/// - **Never lose writing.** A note changed on both sides is merged with the
///   last agreed text as the base (`NoteMerge`). A note deleted on one side
///   and edited on the other comes back.
/// - Private notes, notes over 1 MB and hidden folders never leave the
///   iPhone; a note made private is deleted from Kore Cloud, its kept versions
///   too, also when it was renamed before the next sync (`SameNote`).
/// - **Joining.** A note both sides hold with no agreed text yet takes Kore
///   Cloud's text; this iPhone's copy goes to the vault's `.trash/`. Joining
///   that would trash many notes here pauses like a mass deletion.
/// - **Nothing is overwritten.** Lines changed two ways keep both versions
///   in the note, one after the other, even where the merge would give up;
///   never a copy file. A private note keeps its text and gets the other
///   device's edit inline, here only: it never goes up.
actor CloudSyncEngine: PathSync {
    typealias Index = CloudNoteIndex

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
    /// The most names tried for a note that shares its own with another.
    private static let maxNames = 100

    /// `evicted`: iOS moved the note to iCloud, a placeholder stands in for
    /// it. It is still there, only not downloaded: never a deletion.
    private enum Local { case missing, evicted, unreadable, text(String, modifiedMs: Int64?) }

    private let cloud: CloudNotesAPI
    let vault: Vault
    let state: CloudSyncState
    var session = PathSyncSession()
    /// Why this app wrote a note (a restore), by path: sent with the note's
    /// next push, so Kore Cloud keeps the text it replaces, then forgotten.
    private var reasons: [String: String] = [:]
    /// Notes this engine wrote or removed on disk since the caller last asked.
    private var changed = Set<String>(), removed = Set<String>()
    /// Where the notes moved in Kore Cloud since then went, one move each.
    private var movedAway: [String: String] = [:]
    /// Agents' writes pulled since the caller last asked (agent ink).
    private var agentWrites: [AgentWrite] = []
    /// The private notes on this disk that this sync has met.
    private var privateNotes: [String: SameNote.Text] = [:]
    /// The notes this sync deleted from Kore Cloud, which still keeps their
    /// versions: the private one each may be now can be reported after it.
    private var deleted: [String: (version: Int, text: SameNote.Text)] = [:]
    /// Paths a note left as it became private, and where it is now: the second
    /// copies of it that Kore Cloud may have there go too (`purgeTwins`).
    private var leftPrivate: [String: String] = [:]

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
    func sync(confirmDeletions: Bool = false, shown: Set<String>? = nil, background: Bool = false, scan: Bool = true, step: @Sendable (SyncStep) -> Void = { _ in }) async throws -> Paused? {
        session.background = background
        return try await cycle(confirmDeletions: confirmDeletions, shown: shown, scan: scan, step: step)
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

    /// The last text of a note this device and Kore Cloud share, with its version.
    func agreed(on path: String) -> (version: Int, source: String)? {
        state.synced(VaultPath.canonical(path)).map { ($0.version, $0.source) }
    }

    // MARK: Disk

    func listed() -> [(path: String, modified: Date)] { vault.markdownPaths() }

    /// It is asked back, never deleted.
    func foundEvicted(_ path: String) { try? FileManager.default.startDownloadingUbiquitousItem(at: vault.url(for: path)) }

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

    func outgoing(_ paths: [String], take: (String, CloudOutgoing<CloudWrite>) -> Void) {
        for path in paths { take(path, outgoing(path)) }
    }

    /// The private note that the one with `text` was renamed to, if any. One
    /// no longer here took nothing along.
    private func renamed(_ text: SameNote.Text) -> String? {
        privateNotes.filter { SameNote.isSame($0.value, as: text) && isPrivateHere($0.key) }.keys.min()
    }

    private func isPrivateHere(_ path: String) -> Bool {
        switch read(path) {
        case .text(let source, _): !Self.isNotePath(path) || NoteText.isPrivate(source)
        case .evicted, .unreadable: true
        case .missing: false
        }
    }

    /// A note that lives on as a private one takes along what Kore Cloud has
    /// of it at its earlier path. Where another note is now, the one that left
    /// goes first: a write over it would leave its text there with nothing to
    /// tell where it went.
    func plan(_ writes: [CloudWrite]) -> (now: [CloudWrite], later: Set<String>) {
        var now = Dictionary(writes.map { ($0.path, $0) }, uniquingKeysWith: { $1 })
        var later = Set<String>()
        /// Has `removal` go before the write that brings another note to its path, if any.
        func vacate(_ removal: CloudWrite) {
            let write = now[removal.path]
            if write?.source != nil { later.insert(removal.path) }
            if write?.purge != true { now[removal.path] = removal }
        }
        for (path, note) in deleted where renamed(note.text) != nil { vacate(CloudWrite(path: path, source: nil, baseVersion: note.version, purge: true)) }
        var gone: [SameNote.Placed] = []
        /// Paths a private note took while the one that was there may live on elsewhere.
        var taken = Set<String>()
        for write in writes {
            guard let base = state.synced(write.path), base.version > 0, !state.isGone(write.path) else { continue }
            let text = SameNote.Text(base.source), here = write.source.map(SameNote.Text.init) ?? privateNotes[write.path]
            if let here, SameNote.isSame(here, as: text) { continue }
            gone.append((write.path, base.source))
            if renamed(text) != nil {
                vacate(CloudWrite(path: write.path, source: nil, baseVersion: base.version, purge: true))
            } else if privateNotes[write.path] != nil {
                taken.insert(write.path)
            }
        }
        let left = Set(gone.map(\.path))
        let made: [SameNote.Placed] = writes.compactMap { write in
            guard let source = write.source, left.contains(write.path) || state.entry(write.path) == nil else { return nil }
            return (write.path, source)
        }
        let renames = SameNote.pair(gone: gone, made: made), moving = Set(renames.map(\.from))
        for (from, to) in renames {
            if taken.contains(from), let entry = state.entry(from) { now[from] = deletion(of: from, at: entry.version) }
            // Of a row of renames only the last has a free path to go to, or
            // that of a note that is no longer anywhere.
            let isFree = state.entry(to) == nil, emptied = isFree ? from : to
            if let entry = state.entry(emptied), isFree || !moving.contains(to), !later.contains(to) { vacate(deletion(of: emptied, at: entry.version)) }
        }
        // The others go with the write that brings their note to its path.
        var found = -1
        while found < later.count {
            found = later.count
            for (from, to) in renames where later.contains(to) && !later.contains(from) && now[from]?.purge != true {
                later.insert(from)
                now[from] = nil
            }
        }
        return (now.values.sorted { $0.path < $1.path }, later)
    }

    /// The pairs Kore Cloud finds by the same rule when they arrive in one push.
    func moves(_ deletions: [CloudWrite], _ creations: [CloudWrite]) -> [String: String] {
        let pairs = SameNote.pair(gone: deletions.map { ($0.path, state.synced($0.path)?.source ?? "") }, made: creations.map { ($0.path, $0.source ?? "") })
        return Dictionary(pairs.map { ($0.from, $0.to) }) { first, _ in first }
    }

    func deletion(of path: String, at version: Int) -> CloudWrite { CloudWrite(path: path, source: nil, baseVersion: version) }

    /// What this iPhone would send for `path` now.
    private func outgoing(_ path: String) -> CloudOutgoing<CloudWrite> {
        let base = state.synced(path), wasPrivate = privateNotes.removeValue(forKey: path)
        switch read(path) {
        case .evicted:
            return .undecided // not downloaded: leave it, on both sides
        case .unreadable:
            // Its bytes are here but they are no text: it stays, listed.
            return (try? Data(contentsOf: vault.url(for: path))) == nil ? .undecided : .kept(Self.notText)
        case .missing:
            return state.entry(path).map { .send(deletion(of: path, at: $0.version)) } ?? .nothing
        case .text(let source, let modifiedMs):
            if !Self.isNotePath(path) || NoteText.isPrivate(source) {
                privateNotes[path] = wasPrivate?.source == source ? wasPrivate : SameNote.Text(source)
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

    /// The mtime only vouches for this text while the file still holds it.
    func agree(on write: CloudWrite, at version: Int) throws {
        guard let source = write.source else { return }
        try vault.deciding(write.path) {
            var modifiedMs: Int64 = 0
            if case .text(let local, let mtime) = read(write.path), NoteMerge.same(local, source) { modifiedMs = mtime ?? 0 }
            try state.remember(write.path, version: version, source: source, modifiedMs: modifiedMs)
        }
    }

    /// Lost a race: someone wrote after the version this iPhone last saw.
    func settle(_ write: CloudWrite, _ race: CloudWriteResult) throws -> CloudWrite? {
        guard case .conflict(let version, let theirs) = race else { return nil }
        if write.purge, state.entry(write.path) == nil {
            deleted[write.path] = nil // deleted earlier, and another note took the path since
            return nil
        }
        if write.purge, privateNotes[write.path] == nil, let theirs, let agreed = state.synced(write.path), let new = renamed(SameNote.Text(agreed.source)) {
            // Renamed and made private here, changed there: their text joins
            // the note where it is now, and the deletion goes again over it.
            let isJoined = try vault.deciding(new) {
                guard case .text(let local, _) = read(new), NoteText.isPrivate(local) else { return false }
                try writeLocal(new, Self.keepingBoth(base: sharedTextOfOneLeaving(write.path, before: version, theirs), local: local, theirs: theirs), over: local)
                return true
            }
            if isJoined { return CloudWrite(path: write.path, source: nil, baseVersion: version, purge: true) }
        }
        return try vault.deciding(write.path) { try settle(write, version, theirs) }
    }

    private func settle(_ write: CloudWrite, _ version: Int, _ theirs: String?) throws -> CloudWrite? {
        let onDisk: String?
        switch read(write.path) {
        case .unreadable, .evicted:
            // Never written over blind: decided once the file can be read.
            session.pending.insert(write.path)
            return nil
        case .missing: onDisk = nil
        case .text(let local, _): onDisk = local
        }
        guard var mine = write.source else {
            guard let theirs else { return nil }
            if write.purge, privateNotes[write.path] != nil {
                // Made private here, changed there: their text joins the
                // note here under its own properties, and the deletion goes again over it.
                if let onDisk {
                    let kept = Self.keepingBoth(base: sharedTextOfOneLeaving(write.path, before: version, theirs), local: onDisk, theirs: theirs)
                    if !NoteMerge.same(kept, onDisk) { try writeLocal(write.path, kept, over: onDisk) }
                }
                return CloudWrite(path: write.path, source: nil, baseVersion: version, purge: true)
            }
            if let onDisk {
                if NoteText.isPrivate(onDisk) {
                    session.pending.insert(write.path) // it took the path of the note deleted, and never goes up
                    return nil
                }
                // Back on disk since the deletion was decided, or another note
                // at its path: the file stays, takes their edit inline and goes up merged.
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
            session.pending.insert(write.path)
            return nil
        }
        if !NoteMerge.same(onDisk, mine) {
            if NoteText.isPrivate(onDisk) {
                session.pending.insert(write.path)
                return nil
            }
            mine = onDisk
        }
        guard let theirs else {
            // Gone there since this device last looked: only a pull says
            // whether it moved, and where these words go.
            if let known = state.entry(write.path)?.version, known != 0, known < version, session.goneThere.insert(write.path).inserted {
                session.pending.insert(write.path)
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

    /// The copies of a private note go after it, those at the path it had too.
    func didPush(_ paths: Set<String>) async throws {
        for path in paths { try await purgeTwins(of: path, nowAt: path) }
        for (path, new) in leftPrivate {
            try await purgeTwins(of: path, nowAt: new)
            leftPrivate[path] = nil
        }
    }

    /// A private note leaves Kore Cloud with every second copy of it this
    /// device knows (`landTwin`). The one thing ever sent under another
    /// spelling. Text a copy gained meanwhile joins the note here first.
    private func purgeTwins(of earlier: String, nowAt path: String) async throws {
        for twin in VaultPath.otherSpellings(earlier) {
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

    func signed(_ writes: [CloudWrite], moves: [String: String]) -> [CloudWrite] {
        let agents = AgentJournal.writers(of: writes.lazy.filter { !$0.purge }.map(\.path), in: vault)
        return writes.map { write in
            var write = write
            // A move is one write in two halves. A deletion that makes room
            // for another note is the work of who put that one there.
            let agent = write.purge ? nil : agents[moves[write.path] ?? write.path]
            write.author = agent?.agent
            write.why = write.isDeletion ? agent?.why : reasons[write.path] ?? agent?.why
            return write
        }
    }

    func willSend(_ writes: [CloudWrite]) throws {
        for write in writes where write.baseVersion == 0 {
            if let source = write.source { try state.rememberSending(write.path, source) }
        }
        state.rememberDeleting(Dictionary(writes.filter(\.isDeletion).map { ($0.path, $0.baseVersion) }, uniquingKeysWith: { $1 }))
    }

    func answered(_ write: CloudWrite, _ result: CloudWriteResult) {
        if case .conflict = result {} else { reasons[write.path] = nil }
        if write.isDeletion { state.deletionAnswered(write.path) }
        guard let version = result.accepted else { return }
        if write.purge, privateNotes[write.path] == nil, let text = deleted[write.path]?.text ?? state.synced(write.path).map({ SameNote.Text($0.source) }) {
            leftPrivate[write.path] = renamed(text)
        }
        if write.isDeletion, !write.purge, let agreed = state.synced(write.path) {
            deleted[write.path] = (version, SameNote.Text(agreed.source))
        } else {
            deleted[write.path] = nil
        }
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

    func pushing(confirm: Bool) -> @Sendable ([CloudWrite]) async throws -> CloudPushResult {
        { [cloud] batch in try await cloud.push(batch, confirmDeletions: confirm) }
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

    var waiting: [CloudChange] { state.deferred }

    func keeps(twin: CloudChange) -> Bool {
        state.deferChange(twin)
        return true
    }

    /// Private notes are never touched.
    func takesUntracked(_ change: CloudChange) -> Bool {
        guard FileManager.default.fileExists(atPath: vault.url(for: change.path).path),
              case .text(let mine, _) = read(change.path), !NoteText.isPrivate(mine) else { return false }
        guard let theirs = change.source else { return state.joining && vault.lists(change.path) }
        return state.joining && state.cursor == 0 && !NoteMerge.same(mine, theirs)
    }

    func nextPage(since cursor: Int, limit: inout Int) async throws -> CloudChangePage? {
        while true {
            try Task.checkCancellation()
            do {
                let page = try await cloud.changes(since: cursor, limit: limit)
                limit = min(Self.pageSize, limit * 2)
                return page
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
            }
        }
    }

    func land(_ updates: [CloudChange]) throws -> [CloudChange] {
        var namesakes: [CloudChange] = []
        for change in updates {
            if isNamesake(change, seenAll: false) { namesakes.append(change) } else { try land(change) }
        }
        return namesakes
    }

    func landLast(_ changes: [CloudChange], before removals: [CloudChange]) async throws {
        // A name deleted in the same pull was renamed to the other capitals.
        let deleted = PathsByName(removals.map(\.path))
        for change in changes {
            if deleted[change.path] == nil, isNamesake(change, seenAll: true) { try await giveOtherName(change) } else { try land(change) }
        }
    }

    func respelled(_ path: String, as kept: String) {
        removed.insert(path)
        movedAway[path] = kept
        changed.insert(kept)
    }

    func endPull(_ twins: [CloudChange]) throws {
        for twin in state.deferredTwins {
            if try landTwin(twin) { _ = state.takeDeferred(twin) }
        }
        state.forgetDeletionsSent()
    }

    /// Applies one remote change to disk and memory; an agent's write is
    /// remembered with the text it replaced here (agent ink).
    private func apply(_ change: CloudChange) throws {
        guard isNews(change) else { return }
        if change.source != nil { deleted[change.path] = nil }
        let known = state.entry(change.path)
        if session.background, change.movedTo == nil, takesAway(change) {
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
            guard let theirs = change.source else {
                // Deleted there first: what Kore Cloud keeps of it still has to leave.
                if known == nil { state.forget(change.path); return }
                try state.rememberGone(change.path, version: change.version)
                session.pending.insert(change.path)
                return
            }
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
            session.pending.insert(change.path)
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
                session.pending.insert(change.path)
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
                session.pending.insert(change.path)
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
        if !NoteMerge.same(merged, theirs) { session.pending.insert(change.path) }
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
        session.pending.insert(new)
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
            session.pending.insert(path)
        case .text(let mine, _):
            let base = state.twinText(twin)
            // A private note of the same name this device never shared: theirs, left alone.
            if NoteText.isPrivate(mine), base == nil, state.entry(path) == nil { return true }
            // An old copy or a new one, there is no telling on a device that
            // joins. The note is Kore Cloud's, and the copy stays there.
            if NoteMerge.same(mine, theirs) || (base == nil && state.joining) { break }
            let merged = Self.keepingBoth(base: base, local: mine, theirs: theirs)
            if !NoteMerge.same(merged, mine) { try writeLocal(path, merged, over: mine) }
            session.pending.insert(path)
        }
        try state.rememberTwin(twin, theirs)
        return true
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
            session.pending.remove(change.path)
            session.deletedHere[change.path] = version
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

    // MARK: Rules shared with the Mac

    static func accepts(_ path: String) -> Bool { isNotePath(path) }

    /// A relative `.md` path outside hidden folders (note-rules.ts `isNotePath`).
    static func isNotePath(_ path: String) -> Bool {
        path.hasSuffix(".md") && !path.hasPrefix("/") && !path.contains("\\")
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != ".." && !$0.hasPrefix(".") }
    }
}

extension CloudChange: CloudPathChange { var isDeletion: Bool { source == nil } }
extension CloudWrite: CloudPathWrite { var isDeletion: Bool { source == nil } }
extension CloudWriteResult: CloudPathResult {
    var accepted: Int? { if case .ok(let version) = self { version } else { nil } }
    var refusal: String? { if case .rejected(let reason) = self { reason } else { nil } }
}
