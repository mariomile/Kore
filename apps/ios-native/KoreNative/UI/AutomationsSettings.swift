import SwiftUI

// Settings, AI in Kore, Automations (components/agents/ai-automations-section.tsx,
// agent-routines-section.tsx, new-routine-dialog.tsx): scheduled agent runs
// over the vault. The definitions are Kore's own settings entries
// (`AgentRoutineStore`). A run goes through a Claude Code or Codex provider in
// edit mode, which only the Mac app has, so this iPhone keeps the list and
// the schedules but has no runner.

/// The Automations card: the vault's routines with their switch and delete,
/// the two recommended templates, and New automation.
struct AutomationsControls: View {
    @Environment(VaultStore.self) private var store
    @State private var routines = AgentRoutineStore.load()
    @State private var profiles: [AgentProfile] = []
    @State private var draft: RoutineDraft?

    private var root: String { store.vault.root.path }

    /// This vault's routines, and any not yet bound to one.
    private var shown: [AgentRoutine] { routines.filter { $0.graphRoot == nil || $0.graphRoot == root } }

    private var footer: String {
        "Automations run only in \(store.vault.root.lastPathComponent), while it is open in Kore. Suggested templates are never added until you choose them. Running needs a Claude Code or Codex provider, which only the Mac app has: on this iPhone automations are saved, not run."
    }

    var body: some View {
        KoreSection(label: "Automations", footer: footer) {
            ForEach(shown) { routine in
                row(routine)
            }
            if !shown.contains(where: { $0.name == AgentRoutine.memoryCurator.name }) {
                KoreButtonRow(row: KoreRow(glyph: "Plus", title: "Add Memory curator", tint: Tokens.accent, glyphTint: Tokens.accent)) {
                    update { $0.append(.instantiate(AgentRoutine.memoryCurator, graphRoot: root)) }
                }
                .accessibilityIdentifier("automation-add-curator")
            }
            if !shown.contains(where: { $0.name == AgentRoutine.weeklyReview.name }) {
                KoreButtonRow(row: KoreRow(glyph: "Plus", title: "Add Weekly review", tint: Tokens.accent, glyphTint: Tokens.accent)) {
                    draft = RoutineDraft(preset: AgentRoutine.weeklyReview)
                }
                .accessibilityIdentifier("automation-add-weekly")
            }
            KoreButtonRow(row: KoreRow(glyph: "Plus", title: "New automation", tint: Tokens.accent, glyphTint: Tokens.accent)) {
                draft = RoutineDraft()
            }
            .accessibilityIdentifier("automation-new")
        }
        .task { profiles = AgentProfiles.list(in: store.vault) }
        .sheet(item: $draft) { draft in
            RoutineSheet(draft: draft, profiles: profiles) { save($0) }
        }
    }

    @ViewBuilder private func row(_ routine: AgentRoutine) -> some View {
        HStack(spacing: 0) {
            Button { draft = RoutineDraft(editing: routine) } label: {
                KoreRow(title: routine.name, subtitle: meta(routine)).padding(.leading, Tokens.rowPadding)
            }
            .buttonStyle(KorePressStyle())
            if routine.graphRoot == nil {
                KoreTextButton(title: "Assign to this vault") {
                    patch(routine.id) { $0.graphRoot = root; $0.enabled = false; $0.retryAtMs = nil; $0.retryContext = nil }
                }
            } else {
                Toggle(routine.name, isOn: Binding(get: { routine.enabled }, set: { on in
                    // Re-enabling forgives the strikes that paused it.
                    patch(routine.id) { $0.enabled = on; if on { $0.consecutiveFailures = 0; $0.retryAtMs = nil; $0.retryContext = nil } }
                }))
                .labelsHidden()
                .tint(Color(token: Tokens.accentFill))
            }
            KoreIconButton(icon: "Trash", label: "Delete \(routine.name)", kind: .content, tint: Tokens.textSecondary) {
                update { $0.removeAll { $0.id == routine.id } }
            }
        }
        .padding(.trailing, Tokens.space1)
        .accessibilityIdentifier("automation-\(routine.id)")
    }

    private func meta(_ routine: AgentRoutine) -> String {
        let agent = routine.agentSlug.map { slug in profiles.first { $0.slug == slug }?.name ?? slug } ?? "default assistant"
        var parts = [routine.scheduleLabel, agent, routine.lastRunLabel()]
        if !routine.enabled, routine.consecutiveFailures >= AgentRoutine.maxConsecutiveFailures { parts.append("paused after repeated failures") }
        if !routine.lastChangedPaths.isEmpty {
            parts.append("last run edited \(routine.lastChangedPaths.count) note\(routine.lastChangedPaths.count == 1 ? "" : "s")")
        }
        return parts.joined(separator: " · ")
    }

    private func update(_ change: (inout [AgentRoutine]) -> Void) {
        var next = AgentRoutineStore.load()
        change(&next)
        AgentRoutineStore.save(next)
        routines = next
    }

    private func patch(_ id: String, _ change: (inout AgentRoutine) -> Void) {
        update { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return }
            change(&list[index])
        }
    }

    /// Editing merges only the dialog's fields onto the live entry, so a run's
    /// bookkeeping is never overwritten by the opened snapshot.
    private func save(_ routine: AgentRoutine) {
        update { list in
            if let index = list.firstIndex(where: { $0.id == routine.id }) {
                list[index].name = routine.name
                list[index].prompt = routine.prompt
                list[index].script = routine.script
                list[index].agentSlug = routine.agentSlug
                list[index].schedule = routine.schedule
            } else {
                list.append(routine)
            }
        }
    }
}

// MARK: - The dialog

/// The sheet's fields: from a routine, from a recommended preset, or empty.
struct RoutineDraft: Identifiable {
    enum Kind: String, CaseIterable { case daily, weekly, event }

    let id = UUID()
    var editing: AgentRoutine?
    var name = ""
    var prompt = ""
    var script = ""
    var agentSlug = ""
    var kind = Kind.daily
    var weekday = 1
    var time = "08:00"
    var eventKind = AgentRoutine.EventKind.rowCreated
    var tag = ""

    init() {}

    init(preset: AgentRoutine.Preset) {
        name = preset.name
        prompt = preset.prompt
        apply(preset.schedule)
    }

    init(editing routine: AgentRoutine) {
        self.editing = routine
        name = routine.name
        prompt = routine.prompt
        script = routine.script ?? ""
        agentSlug = routine.agentSlug ?? ""
        apply(routine.schedule)
    }

    private mutating func apply(_ schedule: AgentRoutine.Schedule) {
        switch schedule {
        case let .daily(time): kind = .daily; self.time = time
        case let .weekly(weekday, time): kind = .weekly; self.weekday = weekday; self.time = time
        case let .event(event, tag): kind = .event; eventKind = event; self.tag = tag
        }
    }

    var schedule: AgentRoutine.Schedule? {
        switch kind {
        case .daily: .daily(time: time)
        case .weekly: .weekly(weekday: weekday, time: time)
        case .event: tag.trimmingCharacters(in: .whitespaces).isEmpty ? nil : .event(event: eventKind, tag: tag.trimmingCharacters(in: .whitespaces))
        }
    }

    var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && schedule != nil
    }

    /// The routine this draft makes: the edited one with the dialog's fields, or a new one.
    func routine(graphRoot: String) -> AgentRoutine? {
        guard valid, let schedule else { return nil }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines), prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let script = script.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = agentSlug.isEmpty ? nil : agentSlug
        if var routine = editing {
            routine.name = name; routine.prompt = prompt; routine.script = script.isEmpty ? nil : script; routine.agentSlug = slug; routine.schedule = schedule
            return routine
        }
        return .make(name: name, prompt: prompt, agentSlug: slug, script: script.isEmpty ? nil : script, schedule: schedule, graphRoot: graphRoot)
    }
}

private struct RoutineSheet: View {
    @State var draft: RoutineDraft
    let profiles: [AgentProfile]
    let onSave: (AgentRoutine) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    init(draft: RoutineDraft, profiles: [AgentProfile], onSave: @escaping (AgentRoutine) -> Void) {
        _draft = State(initialValue: draft)
        self.profiles = profiles
        self.onSave = onSave
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    private var time: Binding<Date> {
        Binding(get: { Self.clock.date(from: draft.time) ?? .now }, set: { draft.time = Self.clock.string(from: $0) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. Morning brief", text: $draft.name).accessibilityIdentifier("automation-name")
                    TextField("What should the agent do on each run?", text: $draft.prompt, axis: .vertical)
                        .lineLimit(4...12)
                        .accessibilityIdentifier("automation-prompt")
                } header: { SectionTitle(text: "Automation") }
                Section {
                    Picker("Runs as", selection: $draft.agentSlug) {
                        Text("Default assistant").tag("")
                        ForEach(profiles) { Text($0.name).tag($0.slug) }
                    }
                    Picker("Schedule", selection: $draft.kind) {
                        Text("Daily").tag(RoutineDraft.Kind.daily)
                        Text("Weekly").tag(RoutineDraft.Kind.weekly)
                        Text("When a note of a type changes").tag(RoutineDraft.Kind.event)
                    }
                    if draft.kind == .weekly {
                        Picker("Weekday", selection: $draft.weekday) {
                            ForEach(0..<7, id: \.self) { Text(AgentRoutine.weekdays[$0]).tag($0) }
                        }
                    }
                    if draft.kind == .event {
                        Picker("Event", selection: $draft.eventKind) {
                            Text("Note created").tag(AgentRoutine.EventKind.rowCreated)
                            Text("Note updated").tag(AgentRoutine.EventKind.rowUpdated)
                        }
                        TextField("Type, e.g. books", text: $draft.tag)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else {
                        DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                    }
                } header: { SectionTitle(text: "Schedule") }
                Section {
                    TextField("Gate script (optional), e.g. git log --since=yesterday --oneline", text: $draft.script, axis: .vertical)
                        .font(.system(.footnote, design: .monospaced))
                        .lineLimit(2...6)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { SectionTitle(text: "Gate script") } footer: {
                    Text("Runs through your Claude Code or Codex provider in edit mode, with the chosen agent’s soul and memory. Clock schedules need the app open at (or after) the time; collection events fire while the app is open when a row of that type is created or updated. With a gate script, each tick runs the script first in the vault folder: no output means nothing to do, the tick is skipped silently and no AI runs, while output wakes the agent with it as context.")
                        .font(.kore(.secondary))
                }
            }
            .font(.kore(.row))
            .koreList()
            .navigationTitle(draft.editing == nil ? "New automation" : "Edit automation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        if let routine = draft.routine(graphRoot: store.vault.root.path) { onSave(routine); dismiss() }
                    } label: { Label(draft.editing == nil ? "Create automation" : "Save automation", image: "Check") }
                        .tint(Color(token: Tokens.accent))
                        .disabled(!draft.valid)
                        .accessibilityIdentifier("automation-save")
                }
            }
        }
        .presentationDragIndicator(.visible)
        .presentationDetents([.large])
    }
}
