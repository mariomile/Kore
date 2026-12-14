import Foundation

/// Automations (agent routines), as Kore's `packages/core/src/ai/agent-routines.ts`
/// defines them: a name, a prompt, an agent, a schedule and the bookkeeping of
/// its runs. Kore keeps the list in its device-local settings document under
/// `agentRoutines`; here it is the same JSON array, field for field, in this
/// device's defaults under the same key. A malformed entry drops, not the
/// list (`agentRoutinesSchema`).
struct AgentRoutine: Codable, Equatable, Identifiable, Sendable {
    enum Schedule: Equatable, Sendable {
        case daily(time: String)
        case weekly(weekday: Int, time: String)
        case event(event: EventKind, tag: String)
    }

    enum EventKind: String, Codable, Sendable { case rowCreated = "row-created", rowUpdated = "row-updated" }

    struct Run: Codable, Equatable, Sendable {
        var startedMs: Double
        var status: String
        var error: String?
        var changedPaths: [String]
    }

    var id: String
    /// The vault it runs in (its root path); nil until it is bound to one.
    var graphRoot: String?
    var name: String
    var agentSlug: String?
    var prompt: String
    var script: String?
    var schedule: Schedule
    var enabled: Bool
    var lastRunMs: Double?
    var lastChangedPaths: [String]
    var runs: [Run]
    var consecutiveFailures: Int
    var retryAtMs: Double?
    var retryContext: String?

    init(id: String, graphRoot: String?, name: String, agentSlug: String?, prompt: String, script: String?, schedule: Schedule, enabled: Bool,
         lastRunMs: Double?, lastChangedPaths: [String], runs: [Run], consecutiveFailures: Int, retryAtMs: Double?, retryContext: String?) {
        self.id = id; self.graphRoot = graphRoot; self.name = name; self.agentSlug = agentSlug; self.prompt = prompt; self.script = script
        self.schedule = schedule; self.enabled = enabled; self.lastRunMs = lastRunMs; self.lastChangedPaths = lastChangedPaths; self.runs = runs
        self.consecutiveFailures = consecutiveFailures; self.retryAtMs = retryAtMs; self.retryContext = retryContext
    }

    /// The schema's `.catch` defaults: only id, name, prompt and schedule are required.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        guard !id.isEmpty else { throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "id") }
        name = try c.decode(String.self, forKey: .name)
        prompt = try c.decode(String.self, forKey: .prompt)
        guard !name.isEmpty, !prompt.isEmpty else { throw DecodingError.dataCorruptedError(forKey: .name, in: c, debugDescription: "empty") }
        schedule = try c.decode(Schedule.self, forKey: .schedule)
        graphRoot = (try? c.decodeIfPresent(String.self, forKey: .graphRoot)).flatMap { $0 }.flatMap { $0.isEmpty ? nil : $0 }
        agentSlug = (try? c.decodeIfPresent(String.self, forKey: .agentSlug)).flatMap { $0 }
        script = (try? c.decodeIfPresent(String.self, forKey: .script)).flatMap { $0 }
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        lastRunMs = (try? c.decodeIfPresent(Double.self, forKey: .lastRunMs)).flatMap { $0 }
        lastChangedPaths = (try? c.decodeIfPresent([String].self, forKey: .lastChangedPaths)) ?? []
        runs = (try? c.decodeIfPresent([Run].self, forKey: .runs)) ?? []
        consecutiveFailures = (try? c.decodeIfPresent(Int.self, forKey: .consecutiveFailures)) ?? 0
        retryAtMs = (try? c.decodeIfPresent(Double.self, forKey: .retryAtMs)).flatMap { $0 }
        retryContext = (try? c.decodeIfPresent(String.self, forKey: .retryContext)).flatMap { $0 }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(graphRoot, forKey: .graphRoot)
        try c.encode(name, forKey: .name)
        try c.encode(agentSlug, forKey: .agentSlug)
        try c.encode(prompt, forKey: .prompt)
        try c.encode(script, forKey: .script)
        try c.encode(schedule, forKey: .schedule)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(lastRunMs, forKey: .lastRunMs)
        try c.encode(lastChangedPaths, forKey: .lastChangedPaths)
        try c.encode(runs, forKey: .runs)
        try c.encode(consecutiveFailures, forKey: .consecutiveFailures)
        try c.encode(retryAtMs, forKey: .retryAtMs)
        try c.encode(retryContext, forKey: .retryContext)
    }

    private enum CodingKeys: String, CodingKey {
        case id, graphRoot, name, agentSlug, prompt, script, schedule, enabled, lastRunMs, lastChangedPaths, runs, consecutiveFailures, retryAtMs, retryContext
    }
}

extension AgentRoutine.Schedule: Codable {
    private enum Key: String, CodingKey { case kind, time, weekday, event, tag }

    private static let timePattern = try! NSRegularExpression(pattern: #"^([01]\d|2[0-3]):[0-5]\d$"#)

    private static func valid(_ time: String) -> Bool {
        timePattern.firstMatch(in: time, range: NSRange(time.startIndex..., in: time)) != nil
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "daily":
            let time = try c.decode(String.self, forKey: .time)
            guard Self.valid(time) else { throw DecodingError.dataCorruptedError(forKey: .time, in: c, debugDescription: "time") }
            self = .daily(time: time)
        case "weekly":
            let weekday = try c.decode(Int.self, forKey: .weekday), time = try c.decode(String.self, forKey: .time)
            guard (0...6).contains(weekday), Self.valid(time) else { throw DecodingError.dataCorruptedError(forKey: .time, in: c, debugDescription: "weekly") }
            self = .weekly(weekday: weekday, time: time)
        case "event":
            let tag = try c.decode(String.self, forKey: .tag)
            guard !tag.isEmpty else { throw DecodingError.dataCorruptedError(forKey: .tag, in: c, debugDescription: "tag") }
            self = .event(event: try c.decode(AgentRoutine.EventKind.self, forKey: .event), tag: tag)
        default:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "kind")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case let .daily(time):
            try c.encode("daily", forKey: .kind)
            try c.encode(time, forKey: .time)
        case let .weekly(weekday, time):
            try c.encode("weekly", forKey: .kind)
            try c.encode(weekday, forKey: .weekday)
            try c.encode(time, forKey: .time)
        case let .event(event, tag):
            try c.encode("event", forKey: .kind)
            try c.encode(event, forKey: .event)
            try c.encode(tag, forKey: .tag)
        }
    }
}

extension AgentRoutine {
    static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// The human trigger (`scheduleLabel`).
    var scheduleLabel: String {
        switch schedule {
        case let .event(event, tag): "When a #\(tag) row is \(event == .rowCreated ? "created" : "updated")"
        case let .daily(time): "Daily at \(time)"
        case let .weekly(weekday, time): "\(Self.weekdays[weekday])s at \(time)"
        }
    }

    /// `ran today`, `ran yesterday`, `ran N days ago`, `never run`.
    func lastRunLabel(now: Date = .now) -> String {
        guard let lastRunMs else { return "never run" }
        let days = Int((now.timeIntervalSince1970 * 1000 - lastRunMs) / 86_400_000)
        if days == 0 { return "ran today" }
        return days == 1 ? "ran yesterday" : "ran \(days) days ago"
    }

    static let maxConsecutiveFailures = 3

    /// A new routine, as the dialog makes it: due at its next occurrence, not now.
    static func make(name: String, prompt: String, agentSlug: String?, script: String?, schedule: Schedule, graphRoot: String?, now: Date = .now) -> AgentRoutine {
        AgentRoutine(id: UUID().uuidString.lowercased(), graphRoot: graphRoot, name: name, agentSlug: agentSlug, prompt: prompt, script: script, schedule: schedule,
                     enabled: true, lastRunMs: (now.timeIntervalSince1970 * 1000).rounded(), lastChangedPaths: [], runs: [], consecutiveFailures: 0, retryAtMs: nil, retryContext: nil)
    }

    /// A recommended automation: offered, never installed on its own.
    struct Preset {
        let name: String
        let prompt: String
        let schedule: Schedule
    }

    static let memoryCurator = Preset(
        name: "Memory curator",
        prompt: [
            "You are this vault’s memory curator. Run a maintenance pass over the agents’ shared memory:",
            "",
            "1. Read agents/memory/log.md. Distill any durable facts or decisions from recent entries into agents/memory/facts.md — one bullet per fact, confidence tag, signed “curator” with today’s date. Update an existing bullet in place rather than adding a contradicting one.",
            "2. Re-grade the existing facts: promote confidence the journal has since confirmed, demote or delete what proved wrong or stale.",
            "3. Trim agents/user.md to what is still true about the user.",
            "4. If any memory file is near its size cap, consolidate it: merge overlapping bullets, rewrite verbose ones shorter.",
            "5. If the journal has grown very long, compress entries older than a month into a single summary entry; leave recent entries untouched.",
        ].joined(separator: "\n"),
        schedule: .weekly(weekday: 0, time: "18:00"))

    static let weeklyReview = Preset(
        name: "Weekly review",
        prompt: [
            "You are this vault’s weekly review. Produce one markdown note for the week that just ended. Markdown in, markdown out — no other store.",
            "",
            "1. Read the last seven daily notes (`daily/YYYY-MM-DD.md`). Skip any note whose frontmatter has `private: true` — do not read, quote, summarize, or send that content.",
            "2. From those days, and from notes they wiki-link that are not private, collect:",
            "   - Open tasks (`+ [ ]`, and `- [ ]` / `* [ ]` checkboxes). Group them by the project they belong to: a task belongs to a note when it is written in that note or its line wiki-links it (`[[Project]]`). A calendar-valid `[[YYYY-MM-DD]]` is a due date, never a project.",
            "   - Recurring people, `#project` notes, and themes from the dailies.",
            "3. Write or replace `notes/Weekly review YYYY-MM-DD.md` dated with today (the review day). Use this shape:",
            "",
            "   # Weekly review YYYY-MM-DD",
            "   ## What happened",
            "   ## Open tasks by project",
            "   ## Carry forward",
            "",
            "   Wiki-link the dailies, the source notes of tasks, and the projects. Do not invent notes or tasks. Do not edit daily notes. If the review note for today already exists, update it in place.",
            "4. Finish. The run suffix will journal what you did; do not write a second summary note.",
        ].joined(separator: "\n"),
        schedule: .weekly(weekday: 0, time: "17:00"))

    /// The preset as a routine in `graphRoot`, `lastRunMs` now so it is not due until the next occurrence.
    static func instantiate(_ preset: Preset, graphRoot: String?, now: Date = .now) -> AgentRoutine {
        make(name: preset.name, prompt: preset.prompt, agentSlug: nil, script: nil, schedule: preset.schedule, graphRoot: graphRoot, now: now)
    }
}

/// The routines in this device's defaults, under Kore's settings key.
enum AgentRoutineStore {
    static let key = "agentRoutines"
    nonisolated(unsafe) static var defaults = UserDefaults.standard

    /// The stored array; entries that do not parse drop, the rest stay.
    static func load() -> [AgentRoutine] {
        guard let data = defaults.data(forKey: key),
              let entries = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        let decoder = JSONDecoder()
        return entries.compactMap { entry in
            guard JSONSerialization.isValidJSONObject(entry), let data = try? JSONSerialization.data(withJSONObject: entry) else { return nil }
            return try? decoder.decode(AgentRoutine.self, from: data)
        }
    }

    static func save(_ routines: [AgentRoutine]) {
        guard let data = try? JSONEncoder().encode(routines) else { return }
        defaults.set(data, forKey: key)
    }
}
