import Foundation

/// One change of a Kore Cloud feed, to a note or a file.
protocol CloudPathChange: Decodable, Sendable {
    var path: String { get }
    var version: Int { get }
    /// A deletion that is half of a move: where the path went.
    var movedTo: String? { get }
    var isDeletion: Bool { get }
}

/// One compare-and-swap write.
protocol CloudPathWrite: Sendable {
    var path: String { get }
    /// The version this device last saw; 0 for a path it believes is new.
    var baseVersion: Int { get }
    var isDeletion: Bool { get }
    /// A deletion because the note became private: it is still on this disk, so it is no loss, nor half of a move.
    var purge: Bool { get }
}

/// What Kore Cloud did with one write; a lost race is the kind's to read.
protocol CloudPathResult: Decodable, Sendable {
    /// The version it was taken at.
    var accepted: Int? { get }
    var refusal: String? { get }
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

/// What the engine keeps in memory from one sync to the next.
struct PathSyncSession {
    /// Paths to compare with Kore Cloud and send, always as their files are then.
    var pending = Set<String>()
    /// The user's yes, scoped to the pause they saw: the incoming deletions
    /// of exactly the paths listed, or the outgoing ones of exactly those.
    var confirmedIncoming = Set<String>()
    var confirmedOutgoing = Set<String>()
    var paused: CloudSyncEngine.Paused?
    /// A run iOS gave the app in the background: nothing is deleted on
    /// either side and no pause changes, until the user is back.
    var background = false
    /// Paths this engine deleted in Kore Cloud, at the version it answered:
    /// the feed brings those deletions back, and a note restored here in the
    /// meantime (Undo) is not theirs to trash.
    var deletedHere: [String: Int] = [:]
    /// Paths this push found gone from Kore Cloud, before a pull told why.
    var goneThere = Set<String>()
    /// Whether this engine compared the whole disk with what was agreed: the
    /// first cycle does, whatever was asked.
    var scanned = false
}

/// The engine both Kore Cloud syncs run on, notes (`CloudSyncEngine`) and
/// attachments (`CloudFileSyncEngine`), as the Mac's
/// (packages/core/src/cloud/path-sync.ts). It owns what the two share, so
/// each rule exists once:
///
/// - **No mass deletions**, either way, without the user's yes. An outgoing
///   wipe is decided as one set (`DeletionHold`); an incoming one is counted
///   over the whole pull, and nothing leaves this disk before the last page
///   shows it is no wipe.
/// - **Nothing is dropped.** A push that fails keeps every path queued, a
///   lost race is tried again `maxPushRounds` times, a deletion held back
///   stays queued until the yes, and what Kore Cloud refuses stays listed.
/// - **The first sync compares the whole disk**, whatever was asked, so
///   nothing changed while the app was closed is missed.
/// - **A file iOS moved to iCloud is still there**: never a deletion.
///
/// What a path's write looks like, how a lost race settles and how a change
/// lands are the kind's own: the requirements below. One `cycle` or `flush`
/// runs at a time (the caller makes sure), so a pull never mistakes this
/// device's own write for someone else's.
protocol PathSync: Actor {
    associatedtype Index: PathSyncIndex
    associatedtype State: PathSyncState<Index>
    associatedtype Write: CloudPathWrite
    associatedtype Outcome: CloudPathResult
    associatedtype Change: CloudPathChange

    var vault: Vault { get }
    var state: State { get }
    var session: PathSyncSession { get set }

    // MARK: Disk

    /// Whether a path of the vault belongs to this kind.
    static func accepts(_ path: String) -> Bool
    /// Every file of this kind on this disk.
    func listed() -> [(path: String, modified: Date)]
    /// Heard for a path of this kind that iOS moved to iCloud.
    func foundEvicted(_ path: String)

    // MARK: Push

    /// Gives `take` what this device would send for each path now.
    func outgoing(_ paths: [String], take: (String, CloudOutgoing<Write>) -> Void) async throws
    func deletion(of path: String, at version: Int) -> Write
    /// What goes in place of `writes`, seen together: some `now`, and the
    /// paths that are asked again (`outgoing`) once those are in.
    func plan(_ writes: [Write]) -> (now: [Write], later: Set<String>)
    /// The moves told by more than a name, deleted path → created path.
    func moves(_ deletions: [Write], _ creations: [Write]) -> [String: String]
    /// The writes as they go up this round, with who wrote each and why.
    func signed(_ writes: [Write], moves: [String: String]) -> [Write]
    /// The batches that go side by side.
    static func groups(_ batches: [[Write]]) -> [[[Write]]]
    /// Heard before a group goes: Kore Cloud may take it and its answer never arrive.
    func willSend(_ writes: [Write]) throws
    /// One push, to run beside others.
    func pushing(confirm: Bool) -> @Sendable ([Write]) async throws -> CloudAnswer<Outcome>
    /// Kore Cloud answered for this write, whatever it said.
    func answered(_ write: Write, _ result: Outcome)
    /// Records that both sides hold what `write` sent, at `version`.
    func agree(on write: Write, at version: Int) throws
    /// Settles a lost race; returns the retry.
    func settle(_ write: Write, _ race: Outcome) async throws -> Write?
    /// The queue went up, deletions too.
    func didPush(_ paths: Set<String>) async throws

    // MARK: Pull

    /// What is queued here goes up also when a pull fails.
    static var pushesAfterFailedPull: Bool { get }
    /// A page of the feed, or nil while Kore Cloud has no such feed.
    /// `limit` is the pull's own, for a kind that has to ask for less.
    func nextPage(since cursor: Int, limit: inout Int) async throws -> CloudPage<Change>?
    /// Changes of earlier pulls that could not land then.
    var waiting: [Change] { get }
    /// Whether a change to a second copy, under the other spelling of a path,
    /// was put on disk to land later: the cursor may go past it.
    func keeps(twin: Change) -> Bool
    /// Whether `change`, to a path never agreed on, would still take a file off this disk.
    func takesUntracked(_ change: Change) -> Bool
    /// Applies `updates`; returns what can only land at the end of the pull.
    func land(_ updates: [Change]) async throws -> [Change]
    /// Applies the changes that waited and are no deletions, before `removals`.
    func landLast(_ changes: [Change], before removals: [Change]) async throws
    /// A deletion that was a change of capitals: the file here took its new name.
    func respelled(_ path: String, as kept: String)
    /// The whole pull landed; `twins` are the second copies not kept on disk.
    func endPull(_ twins: [Change]) async throws
}

extension PathSync {
    static var maxPushRounds: Int { 3 }
    static var pageSize: Int { 200 }

    // MARK: What a kind may leave out

    func foundEvicted(_ path: String) {}
    func plan(_ writes: [Write]) -> (now: [Write], later: Set<String>) { (writes, []) }
    func moves(_ deletions: [Write], _ creations: [Write]) -> [String: String] { [:] }
    func signed(_ writes: [Write], moves: [String: String]) -> [Write] { writes }
    static func groups(_ batches: [[Write]]) -> [[[Write]]] { batches.map { [$0] } }
    func willSend(_ writes: [Write]) throws {}
    func answered(_ write: Write, _ result: Outcome) {}
    func didPush(_ paths: Set<String>) async throws {}
    static var pushesAfterFailedPull: Bool { false }
    var waiting: [Change] { [] }
    func keeps(twin: Change) -> Bool { false }
    func landLast(_ changes: [Change], before removals: [Change]) async throws { _ = try await land(changes) }
}

// MARK: The cycle

extension PathSync {
    /// Pull what changed in Kore Cloud, find what changed here, push it.
    func cycle(confirmDeletions: Bool, shown: Set<String>?, scan scanning: Bool, step: @Sendable (SyncStep) -> Void = { _ in }) async throws -> CloudSyncEngine.Paused? {
        if confirmDeletions, !session.background {
            switch state.lastPause {
            case .incoming(_, _, let paths): session.confirmedIncoming = Set(paths).intersection(shown ?? Set(paths))
            case .outgoing(_, _, let paths):
                session.confirmedOutgoing = Set(paths).intersection(shown ?? Set(paths))
                state.holdingDeletions = !session.confirmedOutgoing.isSuperset(of: paths)
            case nil: break
            }
        }
        session.paused = nil
        defer {
            session.confirmedIncoming = []
            session.confirmedOutgoing = []
            state.save()
        }
        step(.downloading)
        do {
            guard try await pullAll() else { return nil }
        } catch {
            guard Self.pushesAfterFailedPull else { throw error }
            if case .incoming = state.lastPause { throw error }
            if scanning || !session.scanned { scan() }
            try? await pushPending()
            state.lastPause = session.paused
            throw error
        }
        if case .incoming = session.paused {
            // Nothing goes up while the user decides: a note here that Kore
            // Cloud deleted would otherwise be sent back before they answer.
            state.lastPause = session.paused
            return session.paused
        }
        if scanning || !session.scanned {
            scan()
            session.scanned = true
        }
        step(.uploading)
        try await pushPending()
        if !session.background { state.lastPause = session.paused }
        return session.paused
    }

    /// Paths changed on this device: the next `flush` (or sync) pushes them.
    func localChanged(_ paths: [String]) {
        session.pending.formUnion(paths.map(VaultPath.canonical).filter(Self.accepts))
    }

    /// Pushes what `localChanged` named, and nothing else: no pull and no
    /// look at the other files, so an edit in a vault of thousands goes up as
    /// fast as in a small one. Before the first full cycle it is one.
    func flush() async throws -> CloudSyncEngine.Paused? {
        session.background = false
        guard session.scanned else { return try await cycle(confirmDeletions: false, shown: nil, scan: true) }
        // Nothing goes up while an incoming wipe waits for the user.
        if case .incoming = state.lastPause { return state.lastPause }
        session.paused = nil
        defer { state.save() }
        try await pushPending()
        state.lastPause = session.paused
        return session.paused
    }

    /// Paths Kore Cloud refused, with its reason: kept here, shown, and sent
    /// again by every full sync until Kore Cloud takes them.
    var refused: [String: String] { state.refused }

    /// Every path whose file changed since it was last agreed, or that is gone.
    private func scan() {
        var onDisk = Set<String>()
        for file in listed() where Self.accepts(file.path) {
            onDisk.insert(file.path)
            if !FileDate.isKept(state.entry(file.path)?.modifiedMs, file.modified) { session.pending.insert(file.path) }
        }
        for path in state.paths where !onDisk.contains(path) && !session.pending.contains(path) {
            if FileManager.default.fileExists(atPath: Vault.evicted(vault.url(for: path)).path) { foundEvicted(path) } else { session.pending.insert(path) }
        }
        // What Kore Cloud refused goes again, whether or not it changed since.
        session.pending.formUnion(state.refused.keys)
    }
}

// MARK: Push

extension PathSync {
    /// Pushes what waits. Paths Kore Cloud no longer has where this device
    /// last saw them are pulled first, then pushed.
    private func pushPending() async throws {
        session.goneThere = []
        try await pushOnce()
        guard !session.goneThere.isEmpty else { return }
        _ = try await pullAll()
        if case .incoming = session.paused { return }
        try await pushOnce()
    }

    private func pushOnce() async throws {
        let taken = session.pending
        session.pending = []
        do {
            var left = taken
            var earlier: CloudSyncEngine.Paused?
            for _ in 0..<Self.maxPushRounds where !left.isEmpty {
                // All of them, also one queued again meanwhile: half a
                // rename on its own would be a deletion.
                left = try await push(left, after: earlier)
                earlier = session.paused
            }
            session.pending.formUnion(left)
        } catch {
            // Unreachable: keep everything queued, to be read again from disk
            // (a merge is written there before it goes). Re-sending a write
            // that did land is harmless: it now matches what was agreed.
            session.pending.formUnion(taken)
            throw error
        }
        // A deletion waits for the app, those of the second copies too.
        if !session.background { try await didPush(taken) }
    }

    /// Pushes what `paths` have to send; returns those that go after these.
    /// `earlier`: the pause of the ones that went before.
    private func push(_ paths: Set<String>, after earlier: CloudSyncEngine.Paused?) async throws -> Set<String> {
        var writes: [Write] = []
        try await outgoing(paths.sorted()) { path, found in
            switch found {
            case .send(let write): writes.append(write)
            case .nothing: state.clearRefusal(path) // nothing left to send: no longer waiting
            case .kept(let reason): state.refuse(path, reason)
            case .undecided: break
            }
        }
        let renamed = vault.renamedInCapitals(writes.filter { !$0.isDeletion && state.entry($0.path) == nil }.map(\.path), tracked: state.paths)
        writes.removeAll { renamed[$0.path] != nil }
        for old in renamed.keys { state.entry(old).map { writes.append(deletion(of: old, at: $0.version)) } }
        let planned = plan(writes), later = planned.later
        writes = planned.now
        // A move deletes a path and creates another: nothing is lost, so the
        // guard leaves it out of its count.
        let deletions = writes.filter { $0.isDeletion && !$0.purge }, creations = writes.filter { !$0.isDeletion && $0.baseVersion == 0 }
        let moves = CloudMoves.pair(deleted: deletions.map(\.path), created: creations.map(\.path), known: self.moves(deletions, creations)).merging(renamed) { $1 }
        let isUnpaired = { (write: Write) in write.isDeletion && moves[write.path] == nil }
        if session.background {
            // Deletions wait for the app: the hold and its question are the
            // user's. A move asks nothing, so it goes whole.
            session.pending.formUnion(writes.filter(isUnpaired).map(\.path))
            try await send(writes.filter { !isUnpaired($0) }, moves: moves, confirm: false)
            return later
        }
        // The deletions the user said yes to go alone, confirmed; any other
        // deletion, even one that went missing since, is held again.
        let approved = writes.filter { $0.isDeletion && session.confirmedOutgoing.contains($0.path) }
        writes.removeAll { $0.isDeletion && session.confirmedOutgoing.contains($0.path) }
        // Every deletion decided as one set before anything goes (Kore's
        // createDeletionHold): a mass deletion, or any deletion once Kore
        // Cloud has held some, stays here until the user says yes.
        var hold = DeletionHold(holding: state.holdingDeletions)
        let tracked = state.count
        let (going, held) = hold.split(writes, isDeletion: { isUnpaired($0) && !$0.purge })
        state.holdingDeletions = hold.holding
        if !held.isEmpty {
            session.paused = .outgoing(adding: held.map(\.path), deleted: held.count, tracked: tracked, to: earlier)
            session.pending.formUnion(held.map(\.path))
        }
        if !approved.isEmpty { try await send(approved, moves: moves, confirm: true) }
        try await send(going, moves: moves, confirm: false)
        return later
    }

    private func send(_ first: [Write], moves: [String: String], confirm: Bool) async throws {
        var writes = first
        var round = 0
        while round < Self.maxPushRounds, !writes.isEmpty {
            var retries: [Write] = []
            for group in Self.groups(CloudMoves.batches(signed(writes, moves: moves), size: CloudClient.pushBatch, path: \.path, moves: moves)) {
                try Task.checkCancellation()
                try willSend(Array(group.joined()))
                // One push lost leaves the answers of the others true: they
                // are settled first, or their paths would come back as changes.
                var lost: Error?
                for (batch, answer) in await pushTogether(group, confirm: confirm) {
                    let response: CloudAnswer<Outcome>
                    switch answer {
                    case .success(let result): response = result
                    case .failure(let error):
                        lost = lost ?? error
                        continue
                    }
                    if let held = response.paused {
                        state.holdingDeletions = true
                        let paths = zip(batch, response.results).filter { $1.refusal == CloudClient.massDeletion }.map(\.0.path)
                        session.paused = .outgoing(adding: paths, deleted: held.deleted, tracked: held.tracked, to: session.paused)
                    }
                    for (write, result) in zip(batch, response.results) {
                        answered(write, result)
                        if let retry = try await conclude(write, result) { retries.append(retry) }
                    }
                }
                if let lost { throw lost }
            }
            writes = retries
            round += 1
        }
        session.pending.formUnion(writes.map(\.path))
    }

    /// Settles one result; returns the retry after a lost race.
    private func conclude(_ write: Write, _ result: Outcome) async throws -> Write? {
        if let version = result.accepted {
            if write.isDeletion {
                state.forget(write.path)
                session.deletedHere[write.path] = version
            } else {
                try agree(on: write, at: version)
            }
            state.clearRefusal(write.path)
            return nil
        }
        guard let reason = result.refusal else { return try await settle(write, result) }
        if reason == CloudClient.massDeletion {
            session.pending.insert(write.path)
        } else {
            // Never dropped: it stays as it is here, listed with Kore
            // Cloud's reason, and the next full sync sends it again.
            print("[kore-native] Kore Cloud refused \(write.path): \(reason)")
            state.refuse(write.path, reason)
        }
        return nil
    }

    private func pushTogether(_ group: [[Write]], confirm: Bool) async -> [([Write], Result<CloudAnswer<Outcome>, Error>)] {
        let push = pushing(confirm: confirm)
        return await withTaskGroup(of: (Int, Result<CloudAnswer<Outcome>, Error>).self) { tasks in
            for (turn, batch) in group.enumerated() {
                tasks.addTask { (turn, await Self.outcome { try await push(batch) }) }
            }
            var out: [(Int, Result<CloudAnswer<Outcome>, Error>)] = []
            for await answer in tasks { out.append(answer) }
            return out.sorted { $0.0 < $1.0 }.map { (group[$0.0], $0.1) }
        }
    }

    /// One call and how it went. On its own, never as two returns of `(turn, …)`
    /// in a task: optimised Swift 6.4 hands back a wrong `turn` for those, so
    /// one batch's answers were settled on another batch's notes.
    static func outcome<Value: Sendable>(_ call: @Sendable () async throws -> Value) async -> Result<Value, Error> {
        do { return .success(try await call()) } catch { return .failure(error) }
    }
}

// MARK: Pull

extension PathSync {
    /// False while Kore Cloud has no feed for this kind.
    private func pullAll() async throws -> Bool {
        // A wipe split over many pages is still one wipe: what would leave
        // this disk adds up over the whole pull, against what this device
        // tracked when it began plus the untracked files here that the pull
        // would trash. None of it lands before the last page shows the pull
        // is no wipe, and the saved cursor stays before the first one, so a
        // pause repeats until the yes.
        if state.hasNeverJoined { state.joining = true }
        var last: [Change] = []
        var twins: [Change] = []
        var losing = Set<String>()
        var tracked = state.count
        // Once the pull is a mass deletion the user hasn't said yes to,
        // nothing more lands: the rest of the feed is only read, so the
        // question lists every path it would take.
        var holding = false
        /// Applies what takes nothing off this device and keeps the rest for last.
        func take(_ changes: [Change]) async throws {
            var updates: [Change] = []
            for change in changes {
                guard VaultPath.isCanonical(change.path) else {
                    if !keeps(twin: change) { twins.append(change) }
                    continue
                }
                // Deleted after its second copy last changed: that copy brings nothing back.
                if change.isDeletion { twins.removeAll { $0.path == change.path } }
                guard takesAway(change) else { updates.append(change); continue }
                last.append(change)
                // Half of a move takes nothing away: never counted.
                if change.movedTo != nil || !losing.insert(change.path).inserted { continue }
                if state.entry(change.path) == nil { tracked += 1 }
            }
            if !holding, !session.background, CloudSyncEngine.needsYes(losing, confirmed: session.confirmedIncoming) { holding = true }
            if holding { return }
            let later = try await land(updates)
            last += later
        }
        try await take(waiting)
        var cursor = state.cursor
        var limit = Self.pageSize
        while true {
            try Task.checkCancellation()
            guard let page = try await nextPage(since: cursor, limit: &limit) else { return false }
            try await take(page.changes)
            cursor = page.cursor
            if !holding, last.isEmpty, twins.isEmpty {
                state.setCursor(cursor)
                state.save() // a first sync of thousands of notes keeps its place if the app is closed
            }
            if !page.more { break }
        }
        if holding {
            session.paused = .incoming(deleted: losing.count, tracked: tracked, paths: losing.sorted())
            return true
        }
        let removals = last.filter(\.isDeletion)
        try await landLast(last.filter { !$0.isDeletion }, before: removals)
        let staying = PathsByName(removals.isEmpty ? [] : Set(state.paths).subtracting(removals.map(\.path)))
        for change in removals {
            if let kept = staying[change.path], try vault.respell(change.path, as: kept) {
                state.forget(change.path)
                respelled(change.path, as: kept)
                continue
            }
            _ = try await land([change])
        }
        try await endPull(twins)
        state.setCursor(cursor)
        state.joining = false
        state.save()
        return true
    }

    /// Whether applying `change` would take a file off this device: a
    /// deletion of one this vault synced, or, while joining, one of a file
    /// here never agreed on (a fresh record after a reconnect), or the swap of
    /// a copy here for Kore Cloud's.
    func takesAway(_ change: Change) -> Bool {
        if isOwnDeletion(change) { return false }
        if state.entry(change.path) != nil { return change.isDeletion }
        return takesUntracked(change)
    }

    /// False for this device's own write coming back.
    func isNews(_ change: Change) -> Bool {
        if let known = state.entry(change.path), known.version >= change.version { return false }
        if isOwnDeletion(change) { return false }
        session.deletedHere[change.path] = nil
        return true
    }

    private func isOwnDeletion(_ change: Change) -> Bool {
        change.isDeletion && session.deletedHere[change.path].map { change.version <= $0 } ?? false
    }
}
