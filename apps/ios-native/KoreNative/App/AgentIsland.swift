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
    private(set) static var tokens: [ActivityTarget.Kind: String] = [:]
    private static var isListening = false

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
                Task { for await token in activity.pushTokenUpdates { took(token, .update) } }
            }
        }
    }

    private static func took(_ token: Data, _ kind: ActivityTarget.Kind) {
        tokens[kind] = token.map { String(format: "%02x", $0) }.joined()
        BackgroundSync.session?.cloud.sendActivityTokens()
    }

    /// Agents' writes just came in: the activity names the note, and shows the last words.
    static func show(_ writes: [AgentWrite]) {
        for activity in Running.activities where activity.activityState == .active || activity.activityState == .stale {
            guard let next = activity.content.state.after(writes) else { continue }
            let stale = Date(timeIntervalSince1970: Double(next.lastAt + AgentActivityAttributes.quiet))
            Task { await activity.update(ActivityContent(state: next, staleDate: stale)) }
        }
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
        show([AgentWrite(path: path, agent: agent, why: nil, atMs: Int64(now) * 1000, seq: 1, before: before, after: text)])
    }
}

extension AgentActivityAttributes.ContentState {
    /// What it says once `writes` came in; nil when none of them is news.
    func after(_ writes: [AgentWrite]) -> Self? {
        guard let last = writes.max(by: { ($0.atMs, $0.seq) < ($1.atMs, $1.seq) }), let text = last.after,
              Int(last.atMs / 1000) >= lastAt - AgentActivityAttributes.quiet else { return nil }
        var next = self
        next.agent = last.agent
        next.lastAt = max(lastAt, Int(last.atMs / 1000))
        // A private note is never named outside Kore.
        let hidden = NoteText.isPrivate(text)
        next.path = hidden ? nil : last.path
        next.title = hidden ? nil : NoteText.summarize(text, path: last.path).title
        next.words = hidden ? nil : Self.lastWords(from: last.before, to: text)
        return next == self ? nil : next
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
