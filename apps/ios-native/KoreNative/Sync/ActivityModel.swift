import Foundation
import Observation

/// The Activity page, the same on the iPhone and the Mac: the sessions of the
/// vault's agents and of its owner, what each did to its notes, and its Undo.
@MainActor @Observable
final class ActivityModel {
    /// Whose sessions the page lists.
    enum Filter: Hashable, Sendable {
        case agents
        /// One of them, by ActivityAuthor's key.
        case agent(String)
        case owner
    }

    /// What the app around the page does for it.
    struct Host {
        /// Lands what is being typed in the note at a path.
        var settle: (String) async -> Void
        /// Files changed: the app reads them again.
        var changed: (SessionUndo.Outcome) async -> Void
    }

    /// One listing read so far: the owner's, or everyone else's.
    private struct Log {
        var writes: [ActivityWrite] = []
        /// Where the next page starts; nil at the end.
        var next: String?
        var sessions: [ActivitySession] = []

        /// The sessions `writes` hold whole: what a page may have cut short
        /// waits for the next one.
        mutating func group() {
            // A commit can hold what was written before the one under it.
            let ordered = writes.enumerated().sorted { ($1.element.atMs, $0.offset) < ($0.element.atMs, $1.offset) }.map(\.element)
            let all = ActivitySession.sessions(of: ordered.joiningMoves())
            guard next != nil, let oldest = ordered.last?.atMs else { sessions = all; return }
            sessions = all.filter { $0.startMs - ActivitySession.gapMs > oldest }
        }
    }

    var filter: Filter = .agents
    private(set) var isLoading = false
    /// Why the last read failed, in words.
    private(set) var failure: String?
    private var agentsLog: Log?
    private var ownerLog: Log?
    private var texts: [String: NoteUndo.Edit] = [:]
    private var undone: UndoneSessions
    /// One Undo or Put back at a time.
    private(set) var isUndoing = false

    private let source: any ActivitySource
    private let vault: Vault
    private let host: Host
    /// Moves the clock in tests; nil is now.
    private let now: () -> Date

    init(source: any ActivitySource, vault: Vault, undone: UndoneSessions, host: Host, now: @escaping () -> Date = Date.init) {
        (self.source, self.vault, self.undone, self.host, self.now) = (source, vault, undone, host, now)
    }

    var listsOwner: Bool { source.listsOwner }

    // MARK: The list

    /// Goes up when time alone changes the list: an agent went quiet.
    private var quieted = 0
    private var nowMs: Int64 { _ = quieted; return Int64(now().timeIntervalSince1970 * 1000) }
    private var log: Log? { filter == .owner ? ownerLog : agentsLog }

    var sessions: [ActivitySession] {
        let all = log?.sessions ?? []
        guard case .agent(let key) = filter else { return all }
        return all.filter { $0.author.key == key }
    }

    /// The session with this id, whatever the filter.
    func session(_ id: String) -> ActivitySession? {
        (agentsLog?.sessions ?? []).first { $0.id == id } ?? (ownerLog?.sessions ?? []).first { $0.id == id }
    }

    /// Whether its words are still shown, and can be undone.
    func keepsTexts(_ session: ActivitySession) -> Bool { session.keepsTexts(at: nowMs) }

    /// The listing was read at least once.
    var isLoaded: Bool { log != nil }
    var hasMore: Bool { log?.next != nil }

    /// Everyone but the owner, the last to work first.
    var agents: [ActivityAuthor] {
        var seen = Set<String>()
        return (agentsLog?.sessions ?? []).map(\.author).filter { seen.insert($0.key).inserted }
    }

    /// Whether its author is at work on it now: `working` are the agents this
    /// device sees at work; one it can't see is known by its last write.
    func isLive(_ session: ActivitySession, working: Set<String> = []) -> Bool {
        guard session.author.isAgent, session.id == sessionsOf(session.author).first?.id, undone.undone(session) == nil else { return false }
        return working.contains { ActivityAuthor.agent($0).key == session.author.key } && nowMs - session.endMs < ActivitySession.gapMs
            || nowMs - session.endMs < AgentPresenceBook.idleMs
    }

    private func sessionsOf(_ author: ActivityAuthor) -> [ActivitySession] {
        ((author == .owner ? ownerLog : agentsLog)?.sessions ?? []).filter { $0.author.key == author.key }
    }

    /// The days of the list: "Now", "Today", "Yesterday"…, then what is too
    /// old for its words.
    struct Day: Identifiable, Sendable {
        let label: String
        let sessions: [ActivitySession]
        var id: String { label }
    }

    func days(working: Set<String> = []) -> [Day] {
        let now = now(), nowMs = nowMs
        var order: [String] = [], days: [String: [ActivitySession]] = [:]
        let live = sessions.filter { isLive($0, working: working) }
        for session in live + sessions.filter({ session in !live.contains { $0.id == session.id } }) {
            let label = live.contains { $0.id == session.id } ? "Now"
                : session.keepsTexts(at: nowMs) ? NoteVersions.dayLabel(session.end, now: now) : "Older than 90 days"
            if days[label] == nil { order.append(label) }
            days[label, default: []].append(session)
        }
        return order.map { Day(label: $0, sessions: days[$0] ?? []) }
    }

    /// The newest page again, in front of what was read before.
    func refresh() async {
        let isOwner = filter == .owner
        await read(isOwner) { log in
            let page = try await self.source.page(ofOwner: isOwner, after: nil)
            let ids = Set(page.writes.map(\.id))
            // What was read before goes on from here, unless pages lie between.
            guard page.next != nil, let last = page.writes.last, let known = log, known.writes.contains(where: { ids.contains($0.id) }) else {
                return Log(writes: page.writes, next: page.next)
            }
            return Log(writes: page.writes + known.writes.filter { !ids.contains($0.id) && $0.atMs <= last.atMs }, next: known.next)
        }
    }

    func loadMore() async {
        let isOwner = filter == .owner
        guard hasMore, !isLoading else { return }
        await read(isOwner) { log in try await self.nextPage(after: log ?? Log(), isOwner) }
    }

    private func nextPage(after log: Log, _ isOwner: Bool) async throws -> Log {
        let page = try await source.page(ofOwner: isOwner, after: log.next)
        let ids = Set(log.writes.map(\.id))
        return Log(writes: log.writes + page.writes.filter { !ids.contains($0.id) }, next: page.next)
    }

    /// Reads on until the list has a session more, or there is no more.
    private func read(_ isOwner: Bool, _ first: (Log?) async throws -> Log) async {
        isLoading = true
        defer { isLoading = false }
        let known = isOwner ? ownerLog : agentsLog
        do {
            var log = try await first(known)
            log.group()
            while log.next != nil, log.sessions.isEmpty || (known?.next != log.next && log.sessions.count == known?.sessions.count) {
                log = try await nextPage(after: log, isOwner)
                log.group()
            }
            if isOwner { ownerLog = log } else { agentsLog = log }
            failure = nil
            if let end = log.sessions.first?.endMs, nowMs - end < AgentPresenceBook.idleMs { quiet(after: AgentPresenceBook.idleMs - (nowMs - end)) }
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
        }
    }

    private func quiet(after ms: Int64) {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(ms + 100))
            self?.quieted += 1
        }
    }

    // MARK: One session

    /// What the undo of `session` did, when it was taken back.
    func undone(_ session: ActivitySession) -> UndoneSession? { undone.undone(session) }

    /// What a session did to each of its notes, as they are now. Only the
    /// names once it is too old for its words.
    func detail(_ session: ActivitySession) async throws -> [SessionNoteDetail] {
        let known = session.keepsTexts(at: nowMs) ? try await texts(of: session) : [:]
        let undone = undone.undone(session), root = vault.root
        return await Task.detached(priority: .userInitiated) {
            session.notes.map { note in
                let now: String? = if case .text(let text) = SessionUndo.Disk.read(note.path, root: root) { text } else { nil }
                return SessionNoteDetail(note, texts: known, now: now, undone: undone?.notes.first { $0.path == note.path },
                                         left: undone?.left.first { $0.path == note.path })
            }
        }.value
    }

    private func texts(of session: ActivitySession) async throws -> [String: NoteUndo.Edit] {
        let missing = session.writes.filter { texts[$0.id] == nil && VaultPath.isNote($0.path) }
        if !missing.isEmpty { texts.merge(try await source.texts(of: missing)) { $1 } }
        return texts
    }

    func canUndo(_ session: ActivitySession, working: Set<String> = []) -> Bool {
        !isUndoing && session.keepsTexts(at: nowMs) && !isLive(session, working: working) && undone.undone(session) == nil
    }

    /// Takes `session` out of its notes, keeping what was written since.
    /// Nil: nothing to say, the session shows it.
    func undo(_ session: ActivitySession) async throws -> String? {
        guard canUndo(session) else { return nil }
        isUndoing = true
        defer { isUndoing = false }
        let known = try await texts(of: session)
        var changes: [SessionChange] = [], left: [SessionUndo.LeftNote] = []
        for note in session.notes {
            if let change = SessionNoteDetail(note, texts: known, now: nil).change { changes.append(change) } else {
                left.append(SessionUndo.LeftNote(path: note.path, reason: VaultPath.isNote(note.path) ? "no earlier version" : "not a note"))
            }
        }
        let outcome = await take(back: changes)
        left += outcome.left
        guard !outcome.done.isEmpty else {
            return left.isEmpty ? "These notes are already as they were" : "Nothing was undone. \(Self.words(left))"
        }
        // By where the session left each note, as the page lists them.
        let notes = outcome.done.map { UndoneSession.Note(path: $0.path, change: $0.change(trashed: outcome.trashed[$0.path]), stayed: $0.stayed) }
        undone.add(UndoneSession(writes: Set(session.writes.map(\.id)), atMs: nowMs, notes: notes, left: left))
        AgentInk.shared.keep(session)
        return left.isEmpty ? nil : Self.words(left)
    }

    /// Puts back what Undo took out of `session`, keeping what was written
    /// since. Nil: nothing to say.
    func putBack(_ session: ActivitySession) async -> String? {
        guard !isUndoing, let record = undone.undone(session) else { return nil }
        isUndoing = true
        defer { isUndoing = false }
        let outcome = await take(back: record.notes.map(\.change))
        // One that could not come back can be tried again.
        guard !outcome.done.isEmpty || outcome.left.isEmpty else { return "Nothing was put back. \(Self.words(outcome.left))" }
        undone.remove(record)
        return outcome.left.isEmpty ? nil : Self.words(outcome.left)
    }

    private func take(back changes: [SessionChange]) async -> SessionUndo.Outcome {
        // Saves under way land first, so the undo sees them.
        for change in changes { await host.settle(change.path) }
        let root = vault.root
        let plan = await Task.detached(priority: .userInitiated) { SessionUndo.plan(changes, root: root) }.value
        // On the main actor: a handful of files, and the vault's write
        // notices go out where their observers expect them.
        var outcome = SessionUndo.apply(plan.steps, in: vault)
        outcome.left = plan.left + outcome.left
        await host.changed(outcome)
        return outcome
    }

    /// "“Plan” was left as it is: you added to it since."
    private static func words(_ left: [SessionUndo.LeftNote]) -> String {
        guard left.count == 1 else { return "\(left.count) notes were left as they are." }
        let name = ((left[0].path as NSString).lastPathComponent as NSString).deletingPathExtension
        return "“\(name)” was left as it is: \(left[0].reason)."
    }
}
