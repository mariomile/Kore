#if os(iOS)
import ActivityKit
import Foundation

/// An agent at work, in the Dynamic Island and on the Lock Screen while the
/// user is not in Kore. Kore Cloud starts the activity: iOS lets nobody else
/// start one while the app is closed. This hands it the tokens it needs, and
/// adds the note's name and the last words when they arrive with the sync.
@MainActor
enum AgentIsland {
    typealias Running = Activity<AgentActivityAttributes>

    /// What Kore Cloud needs, in hex: to start one, and to go on with the one there is.
    static var tokens: [ActivityTarget.Kind: String] = [:]
    private static var isListening = false
    private static var followed: Set<String> = []
    /// What this iPhone last added, by activity: Kore Cloud's next push leaves it out.
    private static var added: [String: AgentActivityAttributes.ContentState] = [:]
    private static var last: Task<Void, Never>?

    /// Once for a launch, also the one iOS makes for an activity just started.
    static func listen() {
        guard !isListening else { return }
        isListening = true
        Task {
            for await token in Running.pushToStartTokenUpdates { took(token, .start) }
        }
        Task {
            for await activity in Running.activityUpdates {
                // Another one is still there when Kore Cloud lost track of it.
                for old in Running.activities where old.id != activity.id { await old.end(nil, dismissalPolicy: .immediate) }
                follow(activity)
            }
        }
        // The one iOS launched the app for may have begun before this listened.
        Running.activities.forEach(follow)
    }

    private static func follow(_ activity: Running) {
        guard followed.insert(activity.id).inserted else { return }
        // One left from an agent long done, on an iPhone that was off or out of reach.
        tidy()
        Task { for await token in activity.pushTokenUpdates { took(token, .update) } }
        Task {
            for await _ in activity.contentUpdates {
                await inTurn {
                    guard let known = added[activity.id], let whole = activity.content.state.named(as: known) else { return }
                    await activity.update(ActivityContent(state: whole, staleDate: activity.content.staleDate))
                }
            }
        }
    }

    private static func took(_ token: Data, _ kind: ActivityTarget.Kind) {
        tokens[kind] = token.map { String(format: "%02x", $0) }.joined()
        BackgroundSync.session?.cloud.sendActivityTokens()
    }

    /// Agents' writes just came in: the activity names the note, and shows the last words.
    /// It returns once they do: a wake in the background ends with it.
    static func show(_ writes: [AgentWrite], root: URL) async {
        guard !writes.isEmpty, !Running.activities.isEmpty else { return }
        let system = MemoryWriter.load(root: root)?.config.systemPath
        await inTurn {
            for activity in Running.activities where activity.activityState == .active || activity.activityState == .stale {
                guard let next = activity.content.state.after(writes, system: system) else { continue }
                added[activity.id] = next
                let stale = Date(timeIntervalSince1970: Double(next.lastAt + AgentActivityAttributes.quiet))
                await activity.update(ActivityContent(state: next, staleDate: stale))
            }
        }
    }

    /// One change to what the activity says after the other, each made on what
    /// the one before left: older words never land on newer ones.
    private static func inTurn(_ change: @escaping @MainActor () async -> Void) async {
        let before = last
        let now = Task {
            await before?.value
            await change()
        }
        last = now
        await now.value
    }

    /// Kore Cloud is off: nothing of the vault stays on the Lock Screen.
    static func clear() {
        added = [:]
        for activity in Running.activities { Task { await activity.end(nil, dismissalPolicy: .immediate) } }
    }

    /// The user is in Kore: one whose agent is long done goes, should Kore
    /// Cloud's last push have been lost.
    static func tidy(now: Date = .now) {
        for activity in Running.activities where activity.content.state.lastAt + AgentActivityAttributes.quiet < Int(now.timeIntervalSince1970) {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// `-KoreDemoAgentIsland "Claude Code"`: the activity as Kore Cloud starts
    /// it, for a simulator, which gets no push. Then the write comes in.
    static func demo() {
        guard let agent = UserDefaults.standard.string(forKey: "KoreDemoAgentIsland") else { return }
        let now = Int(Date.now.timeIntervalSince1970)
        let state = AgentActivityAttributes.ContentState(agent: agent, startedAt: now, lastAt: now)
        _ = try? Running.request(attributes: AgentActivityAttributes(), content: ActivityContent(state: state, staleDate: nil))
        guard let path = UserDefaults.standard.string(forKey: "KoreDemoAgentIslandNote"), let vault = BackgroundSync.session?.store.vault,
              let text = try? vault.read(path) else { return }
        let before = text.split(separator: "\n", omittingEmptySubsequences: false).dropLast(2).joined(separator: "\n")
        Task { await show([AgentWrite(path: path, agent: agent, why: nil, atMs: Int64(now) * 1000, seq: 1, before: before, after: text)], root: vault.root) }
    }
}

extension AgentActivityAttributes.ContentState {
    /// What it says once `writes` came in; nil when none of them is news. The
    /// logs of the memory kit, in its folder `system`, are no note it writes.
    func after(_ writes: [AgentWrite], system: String?) -> Self? {
        let notes = writes.filter { write in system.map { !MemoryParse.isLog(write.path, system: $0) } ?? true }
        guard let last = notes.max(by: { ($0.atMs, $0.seq) < ($1.atMs, $1.seq) }), let text = last.after,
              Int(last.atMs / 1000) >= lastAt - AgentActivityAttributes.quiet else { return nil }
        var next = self
        next.agent = last.agent
        next.lastAt = max(lastAt, Int(last.atMs / 1000))
        // A private note is never named outside Kore, nor one that was until this write.
        let hidden = NoteText.isPrivate(text) || last.before.map(NoteText.isPrivate) == true
        next.path = hidden ? nil : last.path
        next.title = hidden ? nil : NoteText.summarize(text, path: last.path).title
        next.words = hidden ? nil : Self.lastWords(from: last.before, to: text)
        return next == self ? nil : next
    }

    /// The note and its words as this iPhone last gave them, for the same agent's
    /// state from Kore Cloud, which has none; nil when there is nothing to add.
    func named(as known: Self) -> Self? {
        guard path == nil, known.path != nil, known.agent == agent, known.startedAt == startedAt else { return nil }
        var next = self
        (next.path, next.title, next.words) = (known.path, known.title, known.words)
        return next
    }

    /// The last line written that says something, without its marks: a task and a heading count too.
    private static func lastWords(from before: String?, to after: String) -> String? {
        let body = { (text: String) in String(NoteText.splitFrontmatter(text).1) }
        return AgentInk.addedLines(from: before.map(body), to: body(after)).reversed().lazy.map { line in
            NoteText.prose(line.replacingOccurrences(of: #"^\s*(?:#{1,6}\s+|(?:[-*+]|\d+[.)])\s+(?:\#(TaskMarks.box)\s+)?)"#, with: "", options: .regularExpression), limit: 120)
        }.first { !$0.isEmpty }
    }
}
#endif
