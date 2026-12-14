import SwiftUI

/// Settings > AI in Kore > Personalities (Tauri's ai-personalities-section.tsx):
/// who the AI is in a chat. Each one is `agents/<slug>/` with a soul (who it
/// is, the user's file) and a memory (what it learns). The active one rides
/// into every chat (shared Chat/AgentProfiles.swift).
struct PersonalitiesSettings: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var profiles: [AgentProfile] = []
    @State private var active = AgentProfiles.activeSlug
    @State private var naming = false
    @State private var name = ""

    private var activeSlug: String? { AgentProfiles.resolve(active, in: profiles)?.slug }

    var body: some View {
        SettingsSection("Personalities") {
            HStack(spacing: MacTokens.space3) {
                Text("A soul (who it is, your file) and a memory (what it learns). The active one rides into every chat.")
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: MacTokens.space2)
                if !naming {
                    SettingsButton(title: "New personality", icon: "Plus", kind: .primary) { naming = true }
                }
            }
            .padding(.horizontal, MacTokens.space4).padding(.vertical, 10)
            if naming {
                HStack(spacing: MacTokens.space2) {
                    SettingsTextField(placeholder: "Name, like Atlas", text: $name, width: 220)
                        .onSubmit(create)
                    SettingsButton(title: "Create", kind: .primary, disabled: name.trimmingCharacters(in: .whitespaces).isEmpty, action: create)
                    SettingsButton(title: "Cancel", kind: .link) { naming = false; name = "" }
                    Spacer()
                }
                .padding(.horizontal, MacTokens.space4).padding(.bottom, 10)
            }
            PersonalityRow(name: "Plain assistant", detail: "No soul, the default memory.", isActive: activeSlug == nil,
                           use: { activate(nil) })
            ForEach(profiles) { profile in
                PersonalityRow(name: profile.name, detail: detail(profile), isActive: activeSlug == profile.slug,
                               use: { activate(profile) },
                               soul: { open(profile.soulPath) },
                               memory: { open(profile.memoryPath) },
                               remove: { remove(profile) })
            }
        }
        .task(id: store.vaultID) { reload() }
    }

    private func detail(_ profile: AgentProfile) -> String {
        "agents/\(profile.slug)" + (profile.provider.map { " · \(Self.providerLabel($0))" } ?? "") + (profile.model.map { " · \($0)" } ?? "")
    }

    static func providerLabel(_ kind: String) -> String {
        switch kind {
        case "claude-cli": "Claude Code"
        case "codex-cli": "Codex"
        case "anthropic": "Anthropic"
        case "openai": "OpenAI"
        case "google": "Google"
        default: kind
        }
    }

    private func reload() {
        let vault = store.vault
        Task {
            profiles = await Task.detached { AgentProfiles.list(in: vault) }.value
        }
    }

    private func activate(_ profile: AgentProfile?) {
        AgentProfiles.activeSlug = profile?.slug
        active = profile?.slug
        // A pinned agent CLI also steers the chat's model, as on the desktop.
        if let kind = profile?.provider, let host = HostEngines.all.first(where: { $0.id == kind }) {
            ChatSettings.model = ChatModelChoice(providerID: host.id, model: profile?.model ?? host.models.first?.id ?? "default")
        }
    }

    private func create() {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, let profile = try? AgentProfiles.create(named: typed, in: store.vault) else { return }
        store.noteChangedOnDisk(profile.soulPath)
        store.noteChangedOnDisk(profile.memoryPath)
        naming = false
        name = ""
        profiles = AgentProfiles.list(in: store.vault)
        activate(profile)
        open(profile.soulPath)
    }

    private func remove(_ profile: AgentProfile) {
        AgentProfiles.remove(profile, in: store.vault)
        if active == profile.slug { active = nil }
        profiles.removeAll { $0.slug == profile.slug }
    }

    private func open(_ path: String) {
        session.showsSettings = false
        session.go(.note(path))
    }
}

/// One personality: its mark, name and folder, Active or Use, and the soul,
/// memory and delete actions (Tauri's two-line row).
private struct PersonalityRow: View {
    let name: String
    let detail: String
    let isActive: Bool
    let use: () -> Void
    var soul: (() -> Void)? = nil
    var memory: (() -> Void)? = nil
    var remove: (() -> Void)? = nil
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            HStack(spacing: MacTokens.space3) {
                SettingsTile(icon: "Bot")
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                    Text(detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                }
                Spacer(minLength: MacTokens.space2)
                if isActive {
                    Text("Active").font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.accent)
                } else {
                    SettingsButton(title: "Use", action: use)
                }
            }
            if let soul, let memory, let remove {
                HStack(spacing: MacTokens.space4) {
                    SettingsButton(title: "Soul", kind: .link, action: soul)
                    SettingsButton(title: "Memory", kind: .link, action: memory)
                    Spacer()
                    Button(action: remove) {
                        KoreIcon(name: "Trash", size: 14).foregroundStyle(MacTokens.textMuted)
                            .frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Delete \(name)")
                }
                .padding(.leading, 32 + MacTokens.space3)
            }
        }
        .padding(.horizontal, MacTokens.space4 - 4).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(isActive ? MacTokens.surface : hovering ? MacTokens.surfaceHover : .clear))
        .padding(.horizontal, 4)
        .onHover { hovering = $0 }
        .contentShape(Rectangle())
        .onTapGesture { if !isActive { use() } }
    }
}

/// Settings > AI in Kore > Automations (Tauri's agent-routines-section.tsx):
/// scheduled runs of an agent over this vault, with the two suggested
/// templates, Run now, a switch, and the last runs.
struct AutomationsSettings: View {
    @Environment(VaultStore.self) private var store
    @State private var routines = Routines.shared
    @State private var editing: Routine?
    @State private var profiles: [AgentProfile] = []
    @State private var history: UUID?

    private var root: String { store.vault.root.path }
    private var mine: [Routine] { routines.mine(root) }

    var body: some View {
        SettingsSection("Automations") {
            HStack(alignment: .top, spacing: MacTokens.space3) {
                Text("Automations run only in this vault, while Kore Native has it open. Runs and their changes appear here. Suggested templates are never added until you choose them.")
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: MacTokens.space2)
            }
            .padding(.horizontal, MacTokens.space4).padding(.top, 10)
            HStack(spacing: MacTokens.space2) {
                if !mine.contains(where: { $0.name == RoutinePresets.memoryCurator.name }) {
                    SettingsButton(title: "Add Memory curator") { add(RoutinePresets.memoryCurator) }
                }
                if !mine.contains(where: { $0.name == RoutinePresets.weeklyReview.name }) {
                    SettingsButton(title: "Add Weekly review") {
                        editing = draft(RoutinePresets.weeklyReview.name, RoutinePresets.weeklyReview.prompt, RoutinePresets.weeklyReview.schedule)
                    }
                }
                Spacer()
                SettingsButton(title: "New automation", icon: "Plus", kind: .primary) {
                    editing = draft("", "", .daily(time: "08:00"))
                }
            }
            .padding(.horizontal, MacTokens.space4).padding(.vertical, 10)
            if let editing {
                RoutineEditor(routine: editing, profiles: profiles) { saved in
                    if let saved {
                        if routines.all.contains(where: { $0.id == saved.id }) { routines.update(saved.id) { $0 = saved } }
                        else { routines.add(saved) }
                    }
                    self.editing = nil
                }
            }
            ForEach(mine) { routine in
                RoutineRow(routine: routine, agent: agentName(routine.agentSlug), running: routines.running == routine.id,
                           showsHistory: history == routine.id,
                           toggleHistory: { history = history == routine.id ? nil : routine.id },
                           edit: { editing = routine })
            }
        }
        .task(id: store.vaultID) {
            let vault = store.vault
            profiles = await Task.detached { AgentProfiles.list(in: vault) }.value
        }
    }

    private func agentName(_ slug: String?) -> String {
        guard let slug else { return "default assistant" }
        return profiles.first { $0.slug == slug }?.name ?? slug
    }

    private func draft(_ name: String, _ prompt: String, _ schedule: Routine.Schedule) -> Routine {
        // A new routine waits for its next occurrence instead of firing at once.
        Routine(vaultRoot: root, name: name, agentSlug: nil, prompt: prompt, schedule: schedule, lastRun: Date())
    }

    private func add(_ preset: (name: String, schedule: Routine.Schedule, prompt: String)) {
        routines.add(draft(preset.name, preset.prompt, preset.schedule))
    }
}

private struct RoutineRow: View {
    let routine: Routine
    let agent: String
    let running: Bool
    let showsHistory: Bool
    let toggleHistory: () -> Void
    let edit: () -> Void

    private var detail: String {
        var parts = [routine.scheduleLabel, agent, running ? "running now" : routine.lastRun.map { "last ran " + $0.formatted(.relative(presentation: .named)) } ?? "never ran"]
        if !routine.enabled, routine.failures >= Routines.maxFailures { parts.append("paused after repeated failures") }
        if let changed = routine.runs.first?.changed.count, changed > 0 { parts.append("last run edited \(changed) note\(changed == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            HStack(spacing: MacTokens.space3) {
                SettingsTile(icon: "CalendarClock")
                VStack(alignment: .leading, spacing: 1) {
                    Text(routine.name).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                    Text(detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                }
                Spacer(minLength: MacTokens.space2)
                if !routine.runs.isEmpty { icon("History", "Run history", toggleHistory) }
                icon("Pencil", "Edit", edit)
                if running {
                    icon("Stop", "Stop") { Routines.shared.stop() }
                } else {
                    icon("Play", "Run now") { Routines.shared.run(routine.id) }
                }
                Toggle(routine.name, isOn: Binding(get: { routine.enabled }, set: { on in
                    Routines.shared.update(routine.id) { $0.enabled = on; if on { $0.failures = 0; $0.retryAt = nil } }
                }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(MacTokens.accentFill)
                icon("Trash", "Delete") { Routines.shared.remove(routine.id) }
            }
            if showsHistory {
                VStack(alignment: .leading, spacing: MacTokens.space1) {
                    ForEach(routine.runs, id: \.started) { run in
                        HStack(spacing: MacTokens.space2) {
                            Circle().fill(run.ok ? MacTokens.success : MacTokens.destructive).frame(width: 6, height: 6)
                            Text(run.started.formatted(date: .abbreviated, time: .shortened))
                                .font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text)
                            Text(run.error ?? (run.changed.isEmpty ? "No notes changed" : run.changed.joined(separator: ", ")))
                                .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(run.ok ? MacTokens.textMuted : MacTokens.destructive)
                                .lineLimit(2)
                        }
                    }
                }
                .padding(.leading, 32 + MacTokens.space3)
            }
        }
        .padding(MacTokens.space3)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MacTokens.surface))
        .padding(.horizontal, MacTokens.space2).padding(.bottom, MacTokens.space1)
    }

    private func icon(_ name: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            KoreIcon(name: name, size: 14).foregroundStyle(MacTokens.textMuted)
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// New or edit: name, prompt, who runs it, when.
private struct RoutineEditor: View {
    @State var routine: Routine
    let profiles: [AgentProfile]
    let done: (Routine?) -> Void
    @State private var weekly = false
    @State private var weekday = 0
    @State private var time = "08:00"

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            SettingsTextField(placeholder: "Name, like Morning brief", text: $routine.name, width: 320)
            TextEditor(text: $routine.prompt)
                .font(MacTokens.font(MacTokens.textSm))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 120)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surfaceApp))
                .overlay(alignment: .topLeading) {
                    if routine.prompt.isEmpty {
                        Text("What should the agent do on each run?")
                            .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textMuted)
                            .padding(.horizontal, 13).padding(.vertical, 8).allowsHitTesting(false)
                    }
                }
            HStack(spacing: MacTokens.space2) {
                SettingsMenu(selection: Binding(get: { routine.agentSlug ?? "" }, set: { routine.agentSlug = $0.isEmpty ? nil : $0 }),
                             options: [("", "Default assistant")] + profiles.map { ($0.slug, $0.name) }, width: 180)
                SettingsMenu(selection: Binding(get: { weekly ? "weekly" : "daily" }, set: { weekly = $0 == "weekly" }),
                             options: [("daily", "Daily"), ("weekly", "Weekly")], width: 110)
                if weekly {
                    SettingsMenu(selection: Binding(get: { String(weekday) }, set: { weekday = Int($0) ?? 0 }),
                                 options: Calendar.current.weekdaySymbols.enumerated().map { (String($0.offset), $0.element) }, width: 130)
                }
                SettingsMenu(selection: $time, options: Self.times.map { ($0, $0) }, width: 90)
                Spacer()
            }
            HStack(spacing: MacTokens.space2) {
                Spacer()
                SettingsButton(title: "Cancel", kind: .link) { done(nil) }
                SettingsButton(title: "Save", kind: .primary,
                               disabled: routine.name.trimmingCharacters(in: .whitespaces).isEmpty || routine.prompt.trimmingCharacters(in: .whitespaces).isEmpty) {
                    routine.schedule = weekly ? .weekly(weekday: weekday, time: time) : .daily(time: time)
                    routine.name = routine.name.trimmingCharacters(in: .whitespaces)
                    done(routine)
                }
            }
        }
        .padding(MacTokens.space3)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MacTokens.surface))
        .padding(.horizontal, MacTokens.space2).padding(.bottom, MacTokens.space2)
        .onAppear {
            switch routine.schedule {
            case .daily(let t): weekly = false; time = t
            case .weekly(let d, let t): weekly = true; weekday = d; time = t
            }
        }
    }

    /// Every half hour, as a menu.
    static let times: [String] = (0..<48).map { String(format: "%02d:%02d", $0 / 2, ($0 % 2) * 30) }
}
