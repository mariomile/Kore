import Foundation

/// An agent seen working in the vault now (Tauri's agent-presence.ts): the
/// notes it reads, what it wrote this sitting, and how to take that back.
struct AgentPresence: Equatable, Sendable, Identifiable {
    /// `showing`: it just put a note in front of the user (`open_note`).
    enum Status: Sendable { case reading, writing, showing, idle }

    struct Write: Equatable, Sendable, Identifiable {
        let id: Int
        let path: String
        /// The lines it added, trimmed.
        let lines: [String]
        let undo: NoteEdit?
        let atMs: Int64
    }

    let agent: String
    let status: Status
    /// The note it is on; nil once it stopped (`idle`).
    let current: String?
    /// Notes it read a moment ago, newest first.
    let reading: [String]
    /// What it wrote this sitting, oldest first.
    let writes: [Write]
    /// Titles of the notes it touched, by path, as the log named them.
    let titles: [String: String]
    let lastAtMs: Int64

    var id: String { agent }
    /// Showing is pointing, not working.
    var isWorking: Bool { status == .reading || status == .writing }
    /// Whether it is writing in the note at `path`, not in one it moved on to.
    func isWriting(in path: String) -> Bool { status == .writing && current == path }
    /// The note its line is about.
    var target: String? { current ?? writes.last?.path }
    /// Undo is offered once it has stopped.
    var canUndo: Bool { status == .idle && writes.contains { $0.undo != nil } }

    /// What it is doing, in one sentence ("Writing in Launch plan").
    func line(daily: DailyLayout, now: Date = Date()) -> String {
        func label(_ path: String) -> String { Self.label(path, titles: titles, daily: daily, now: now) }
        if let current {
            switch status {
            case .writing: return "Writing in \(label(current))"
            case .showing: return "Showing you \(label(current))"
            case .reading, .idle: return "Reading \(label(current))"
            }
        }
        let notes = Set(writes.map(\.path))
        guard notes.count == 1, let path = notes.first else { return "Added to \(notes.count) notes" }
        let count = writes.reduce(0) { $0 + $1.lines.count }
        return "Added \(count == 1 ? "a line" : "\(count) lines") to \(label(path))"
    }

    /// How a note reads in a sentence: today's daily is "today", another
    /// day's its date, any other note its title or its file's name.
    private static func label(_ path: String, titles: [String: String], daily: DailyLayout, now: Date) -> String {
        if let day = daily.date(of: path) {
            return Calendar.current.isDate(day, inSameDayAs: now) ? "today" : day.formatted(.dateTime.month(.abbreviated).day())
        }
        return titles[path] ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}

/// Folds the activity log's events into who is in the vault now, and decides
/// when that goes stale (`createAgentPresenceStore`).
struct AgentPresenceBook {
    /// A read stays lit this long after the agent touched the note.
    static let glowMs: Int64 = 6_000
    /// An agent that says nothing for this long has stopped.
    static let idleMs: Int64 = 12_000

    private struct Sitting {
        var current: String
        var showing = false
        var reads: [String: Int64] = [:]
        var writes: [AgentPresence.Write] = []
        var titles: [String: String] = [:]
        var lastAtMs: Int64
    }

    private var sittings: [String: Sitting] = [:]
    private var nextId = 1

    mutating func apply(_ event: AgentActivityEvent) {
        // Back after it stopped with nothing left to undo: a new sitting.
        let previous = sittings[event.agent].flatMap { $0.writes.isEmpty && event.atMs - $0.lastAtMs > Self.idleMs ? nil : $0 }
        var sitting = previous ?? Sitting(current: event.path, lastAtMs: event.atMs)
        sitting.lastAtMs = event.atMs
        sitting.current = event.path
        sitting.showing = event.kind == .show
        if let title = event.title { sitting.titles[event.path] = title }
        switch event.kind {
        // Showing a note is the agent looking at it with the user.
        case .read, .show:
            sitting.reads[event.path] = event.atMs
        case .write:
            sitting.writes.append(.init(id: nextId, path: event.path, lines: event.lines, undo: event.undo, atMs: event.atMs))
            nextId += 1
        }
        sittings[event.agent] = sitting
    }

    /// Forgets a write that was taken back.
    mutating func drop(_ write: AgentPresence.Write, of agent: String) {
        sittings[agent]?.writes.removeAll { $0.id == write.id }
    }

    /// Who is in the vault at `nowMs`, newest activity first.
    func picture(at nowMs: Int64) -> [AgentPresence] {
        sittings.compactMap { agent, sitting -> AgentPresence? in
            let quiet = nowMs - sitting.lastAtMs
            let idle = quiet > Self.idleMs
            // Nothing to undo: an agent that stopped leaves the picture.
            if idle && sitting.writes.isEmpty { return nil }
            let status: AgentPresence.Status = idle ? .idle
                : sitting.showing ? .showing
                : sitting.writes.last?.atMs == sitting.lastAtMs ? .writing : .reading
            let reading = idle ? [] : sitting.reads.filter { nowMs - $0.value <= Self.glowMs }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
            return AgentPresence(agent: agent, status: status, current: idle ? nil : sitting.current, reading: reading,
                                 writes: sitting.writes, titles: sitting.titles, lastAtMs: sitting.lastAtMs)
        }
        .sorted { ($1.lastAtMs, $0.agent) < ($0.lastAtMs, $1.agent) }
    }
}

extension [AgentPresence] {
    /// Whether time alone still changes the picture: an agent at work goes
    /// quiet; one that only waits for Undo stays as it is.
    var changesWithTime: Bool { contains { $0.status != .idle } }
}
