import Foundation
import Observation

/// Automations (packages/core/src/ai/agent-routines.ts): an agent run over
/// the vault on a clock, "every morning, prepare my daily brief". The Mac
/// runs a due one headless through the chat's engine with the vault tools,
/// so it can write notes and keep memory, and it journals itself like any
/// other session. Kept per vault in UserDefaults; runs only while the vault
/// is open in Kore Native.
struct Routine: Codable, Identifiable, Hashable, Sendable {
    enum Schedule: Codable, Hashable, Sendable {
        /// `time` is "HH:MM"; weekday 0 = Sunday … 6 = Saturday, as on the desktop.
        case daily(time: String)
        case weekly(weekday: Int, time: String)
    }

    struct Run: Codable, Hashable, Sendable {
        var started: Date
        var ok: Bool
        var error: String?
        var changed: [String]
    }

    var id = UUID()
    var vaultRoot: String
    var name: String
    var agentSlug: String?
    var prompt: String
    var schedule: Schedule
    var enabled = true
    var lastRun: Date?
    var runs: [Run] = []
    var failures = 0
    var retryAt: Date?

    /// The newest time the schedule fired at or before `now`.
    func latestOccurrence(_ now: Date, calendar: Calendar = .current) -> Date {
        let (time, weekday): (String, Int?) = switch schedule {
        case .daily(let time): (time, nil)
        case .weekly(let day, let time): (time, day)
        }
        let hm = time.split(separator: ":").compactMap { Int($0) }
        var candidate = calendar.date(bySettingHour: hm.first ?? 9, minute: hm.count > 1 ? hm[1] : 0, second: 0, of: now) ?? now
        if let weekday {
            let delta = (calendar.component(.weekday, from: candidate) - 1 - weekday + 7) % 7
            candidate = calendar.date(byAdding: .day, value: -delta, to: candidate) ?? candidate
            if candidate > now { candidate = calendar.date(byAdding: .day, value: -7, to: candidate) ?? candidate }
        } else if candidate > now {
            candidate = calendar.date(byAdding: .day, value: -1, to: candidate) ?? candidate
        }
        return candidate
    }

    func isDue(_ now: Date) -> Bool {
        guard enabled else { return false }
        if let retryAt { return now >= retryAt }
        return lastRun.map { $0 < latestOccurrence(now) } ?? true
    }

    var scheduleLabel: String {
        switch schedule {
        case .daily(let time): "Daily at \(time)"
        case .weekly(let day, let time): "\(Calendar.current.weekdaySymbols[max(0, min(6, day))]) at \(time)"
        }
    }

    static let runSuffix = """

    This is a scheduled background run: no user is watching and nobody can answer questions.
    Do the work directly and completely. When a decision is ambiguous, pick the conservative option and note it.
    Finish by appending a short entry to the shared journal describing what you did.
    """
}

/// The desktop's suggested templates, never added until chosen.
enum RoutinePresets {
    static let memoryCurator = (name: "Memory curator", schedule: Routine.Schedule.weekly(weekday: 0, time: "18:00"), prompt: """
    You are this vault’s memory curator. Run a maintenance pass over the agents’ shared memory:

    1. Read agents/memory/log.md. Distill any durable facts or decisions from recent entries into agents/memory/facts.md: one bullet per fact, confidence tag, signed “curator” with today’s date. Update an existing bullet in place rather than adding a contradicting one.
    2. Re-grade the existing facts: promote confidence the journal has since confirmed, demote or delete what proved wrong or stale.
    3. Trim agents/user.md to what is still true about the user.
    4. If any memory file is near its size cap, consolidate it: merge overlapping bullets, rewrite verbose ones shorter.
    5. If the journal has grown very long, compress entries older than a month into a single summary entry; leave recent entries untouched.
    """)

    static let weeklyReview = (name: "Weekly review", schedule: Routine.Schedule.weekly(weekday: 0, time: "17:00"), prompt: """
    You are this vault’s weekly review. Produce one markdown note for the week that just ended.

    1. Read the last seven daily notes. Skip any note whose frontmatter has `private: true`.
    2. From those days, and from notes they wiki-link that are not private, collect open tasks grouped by the project they belong to, and recurring people, projects and themes.
    3. Write or replace `notes/Weekly review YYYY-MM-DD.md` dated today, with the sections: What happened, Open tasks by project, Carry forward. Wiki-link the dailies, the source notes of tasks, and the projects. Do not invent notes or tasks. Do not edit daily notes.
    4. Finish. The run suffix will journal what you did; do not write a second summary note.
    """)
}

@MainActor
@Observable
final class Routines {
    static let shared = Routines()
    private static let key = "kore.mac.routines"
    static let maxFailures = 3, historyLimit = 20

    private(set) var all: [Routine] = []
    private(set) var running: UUID?
    private var timer: Timer?
    private var task: Task<Void, Never>?
    private weak var store: VaultStore?
    /// Off while the Tauri app runs, like the connectors.
    var holds: () -> Bool = { false }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode([Routine].self, from: data) { all = stored }
    }

    func mine(_ root: String) -> [Routine] { all.filter { $0.vaultRoot == root } }

    func attach(_ store: VaultStore) {
        self.store = store
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { Routines.shared.tick() }
        }
        timer?.tolerance = 20
    }

    func add(_ routine: Routine) { all.append(routine); save() }

    func update(_ id: UUID, _ change: (inout Routine) -> Void) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        change(&all[index])
        save()
    }

    func remove(_ id: UUID) {
        if running == id { stop() }
        all.removeAll { $0.id == id }
        save()
    }

    func stop() {
        task?.cancel()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: Self.key)
    }

    private func tick() {
        guard running == nil, !holds(), let store else { return }
        let now = Date()
        guard let due = all.first(where: { $0.vaultRoot == store.vault.root.path && $0.isDue(now) }) else { return }
        run(due.id)
    }

    /// Runs one now, whatever its schedule ("Run now" in Settings).
    func run(_ id: UUID) {
        guard running == nil, let store, let routine = all.first(where: { $0.id == id }) else { return }
        guard let engine = Self.engine(for: routine, vault: store.vault) else {
            finish(id, started: Date(), error: "Install Claude Code or Codex, or add a provider in Settings > AI in Kore.", changed: [])
            return
        }
        running = id
        let started = Date()
        // The occurrence is spent when the attempt starts, as on the desktop.
        update(id) { $0.lastRun = started }
        let tools = VaultTools(vault: store.vault, allowPrivate: false)
        let asked = [ChatMessage(role: .user, text: routine.prompt + Routine.runSuffix)]
        task = Task { [weak self] in
            var changed: [String] = []
            var failure: String?
            do {
                // Automations stay on Kore's own tools: the user's own MCP
                // servers are for chats they watch (Tauri keeps routines strict).
                let reply = OwnMcp.$strict.withValue(true) { engine.reply(to: asked, tools: tools) }
                for try await event in reply {
                    if Task.isCancelled { failure = "Stopped from Settings before it finished."; break }
                    if case .wrote(let path) = event, !changed.contains(path) {
                        changed.append(path)
                        store.noteChangedOnDisk(path)
                    }
                }
            } catch {
                failure = Task.isCancelled ? "Stopped from Settings before it finished." : error.localizedDescription
            }
            self?.finish(id, started: started, error: failure, changed: changed)
        }
    }

    private func finish(_ id: UUID, started: Date, error: String?, changed: [String]) {
        running = nil
        task = nil
        update(id) { routine in
            routine.runs = Array(([Routine.Run(started: started, ok: error == nil, error: error, changed: changed)] + routine.runs).prefix(Self.historyLimit))
            if error == nil {
                routine.failures = 0
                routine.retryAt = nil
            } else {
                routine.failures += 1
                if routine.failures >= Self.maxFailures {
                    routine.enabled = false
                    routine.retryAt = nil
                } else {
                    routine.retryAt = started.addingTimeInterval(30 * pow(2, Double(routine.failures - 1)))
                }
            }
        }
    }

    private static func engine(for routine: Routine, vault: Vault) -> ChatEngine? {
        let profile = AgentProfiles.resolve(routine.agentSlug, in: AgentProfiles.list(in: vault))
        let memoryKit = VaultTools(vault: vault, allowPrivate: false).memory != nil
        var system = ChatSettings.systemPrompt(today: Date.now.formatted(date: .complete, time: .omitted), onDevice: false, memory: memoryKit)
        system += "\n" + AgentProfiles.promptLines(vault: vault, profile: profile, canEdit: true, memoryKit: memoryKit).joined(separator: "\n")
        return MacChatEngine.make(system: system, profile: profile, vault: vault)
    }
}

/// Which engine a run without a chat window uses: a personality's pinned
/// CLI, else the chat's chosen model, else any provider with a key, else
/// any agent CLI. `preferAPI` puts a provider first (a selection prompt is
/// one short answer: no need to start an agent).
enum MacChatEngine {
    @MainActor
    static func make(system: String, profile: AgentProfile?, vault: Vault, preferAPI: Bool = false) -> ChatEngine? {
        // A read-only CLI (Cursor) can't do an automation's work.
        let hosts = HostEngines.all.filter(\.canEdit)
        func host(_ id: String?) -> HostEngine? { hosts.first { $0.id == id } }
        if let pinned = host(profile?.provider) {
            return pinned.make(system, profile?.model ?? pinned.models.first?.id ?? "default")
        }
        let choice = ChatSettings.model
        func provider() -> ChatEngine? {
            guard var config = choice.config ?? AIStore.shared.providers.first, let key = AIStore.shared.apiKey(for: config) else { return nil }
            if choice.config != nil { config.model = choice.model }
            return ProviderEngine.make(config, key: key, system: system, effort: ChatSettings.effort)
        }
        if preferAPI, let api = provider() { return api }
        if let chosen = host(choice.providerID) { return chosen.make(system, choice.model) }
        if let api = provider() { return api }
        return hosts.first.map { $0.make(system, $0.models.first?.id ?? "default") }
    }
}
