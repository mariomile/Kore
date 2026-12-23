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
            ChatSettings.model = ChatModelChoice(providerID: host.id, model: host.modelID(profile?.model))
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
                    .buttonStyle(.korePlain)
                    .iconHelp("Delete \(name)")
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
                RoutineEditor(routine: editing, profiles: profiles, types: store.types.map(\.tag)) { saved in
                    if let saved {
                        if routines.all.contains(where: { $0.id == saved.id }) { routines.update(saved.id) { $0.edit(as: saved) } }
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
        if !routine.enabled, routine.failures >= Routine.maxFailures { parts.append("paused after repeated failures") }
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
                icon("Pencil", "Edit", edit).accessibilityIdentifier("automation.edit.\(routine.name)")
                if running {
                    icon("Stop", "Stop") { Routines.shared.stop() }
                } else {
                    icon("Play", "Run now") { Routines.shared.run(routine.id) }
                }
                Toggle(routine.name, isOn: Binding(get: { routine.enabled }, set: { on in
                    Routines.shared.update(routine.id) { $0.enabled = on; if on { $0.failures = 0; $0.retryAt = nil } }
                }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(MacTokens.accentFill)
                icon("Trash", "Delete") { Routines.shared.remove(routine.id) }.accessibilityIdentifier("automation.delete.\(routine.name)")
            }
            if showsHistory {
                VStack(alignment: .leading, spacing: MacTokens.space1) {
                    ForEach(routine.runs, id: \.started) { run in
                        HStack(spacing: MacTokens.space2) {
                            Circle().fill(run.skipped == true ? MacTokens.textMuted : run.ok ? MacTokens.success : MacTokens.destructive).frame(width: 6, height: 6)
                            Text(run.started.formatted(date: .abbreviated, time: .shortened))
                                .font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text)
                            Text(run.error ?? (run.skipped == true ? "Skipped: the gate script found nothing to do" : run.changed.isEmpty ? "No notes changed" : run.changed.joined(separator: ", ")))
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
        .buttonStyle(.korePlain)
        .iconHelp(help)
    }
}

/// New or edit: name, prompt, who runs it, when, and its gate script
/// (Tauri's new-routine-dialog.tsx).
private struct RoutineEditor: View {
    @State var routine: Routine
    let profiles: [AgentProfile]
    /// The vault's types, for "When a note of a type changes".
    let types: [String]
    let done: (Routine?) -> Void
    /// Which schedule the editor shows; the menu's tags are its raw values.
    private enum Kind: String, CaseIterable {
        case daily, weekly, event
        var label: String {
            switch self {
            case .daily: "Daily"
            case .weekly: "Weekly"
            case .event: "When a note of a type changes"
            }
        }
    }

    @State private var kind = Kind.daily
    @State private var weekday = 0
    @State private var time = "08:00"
    @State private var event = Routine.Event.rowCreated
    @State private var tag = ""
    @State private var script = ""

    private var canSave: Bool {
        !routine.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !routine.prompt.trimmingCharacters(in: .whitespaces).isEmpty
            && (kind != .event || !tag.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            SettingsTextField(placeholder: "Name, like Morning brief", text: $routine.name, width: 320)
            field($routine.prompt, placeholder: "What should the agent do on each run?", height: 120)
            HStack(spacing: MacTokens.space2) {
                SettingsMenu(selection: Binding(get: { routine.agentSlug ?? "" }, set: { routine.agentSlug = $0.isEmpty ? nil : $0 }),
                             options: [("", "Default assistant")] + profiles.map { ($0.slug, $0.name) }, width: 160)
                SettingsMenu(selection: Binding(get: { kind.rawValue }, set: { kind = Kind(rawValue: $0) ?? .daily }),
                             options: Kind.allCases.map { ($0.rawValue, $0.label) }, width: kind == .event ? 262 : 110)
                if kind == .weekly {
                    SettingsMenu(selection: Binding(get: { String(weekday) }, set: { weekday = Int($0) ?? 0 }),
                                 options: Calendar.current.weekdaySymbols.enumerated().map { (String($0.offset), $0.element) }, width: 130)
                }
                if kind != .event {
                    SettingsMenu(selection: $time, options: Self.times.map { ($0, $0) }, width: 90)
                }
                Spacer()
            }
            // On a line of its own: beside the others it pushed the card out of the page's column.
            if kind == .event {
                HStack(spacing: MacTokens.space2) {
                    SettingsMenu(selection: Binding(get: { event.rawValue }, set: { event = Routine.Event(rawValue: $0) ?? .rowCreated }),
                                 options: [(Routine.Event.rowCreated.rawValue, "Note created"), (Routine.Event.rowUpdated.rawValue, "Note updated")], width: 160)
                    SettingsMenu(selection: $tag, options: [("", "Type")] + typeOptions.map { ($0, "#" + $0) }, width: 262)
                    Spacer()
                }
            }
            field($script, placeholder: "Gate script (optional), like git log --since=yesterday --oneline", height: 44, mono: true)
            Text("Runs through Claude Code, Codex or your provider with the chosen agent’s soul and memory. Clock schedules need Kore Native open at (or after) the time; type events fire while it is open, when a note of that type arrives from another app or device, new or changed. With a gate script, each run starts with the script in the vault folder: no output means nothing to do, so the run is skipped and no AI runs, while output wakes the agent with it as context.")
                .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: MacTokens.space2) {
                Spacer()
                SettingsButton(title: "Cancel", kind: .link) { done(nil) }
                SettingsButton(title: "Save", kind: .primary, disabled: !canSave) {
                    routine.schedule = switch kind {
                    case .daily: .daily(time: time)
                    case .weekly: .weekly(weekday: weekday, time: time)
                    case .event: .event(event, tag: tag)
                    }
                    routine.name = routine.name.trimmingCharacters(in: .whitespaces)
                    let gate = script.trimmingCharacters(in: .whitespacesAndNewlines)
                    routine.script = gate.isEmpty ? nil : gate
                    done(routine)
                }
            }
        }
        .padding(MacTokens.space3)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MacTokens.surface))
        .padding(.horizontal, MacTokens.space2).padding(.bottom, MacTokens.space2)
        .onAppear {
            script = routine.script ?? ""
            switch routine.schedule {
            case .daily(let at): kind = .daily; time = at
            case .weekly(let day, let at): kind = .weekly; weekday = day; time = at
            case .event(let fired, let type): kind = .event; event = fired; tag = type
            }
        }
    }

    /// The vault's types, plus one an imported routine names that is not a type here.
    private var typeOptions: [String] {
        let known = types.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return tag.isEmpty || known.contains(tag) ? known : [tag] + known
    }

    private func field(_ text: Binding<String>, placeholder: String, height: CGFloat, mono: Bool = false) -> some View {
        let font = mono ? Font(MacTokens.mono(MacTokens.textXs)) : MacTokens.font(MacTokens.textSm)
        return TextEditor(text: text)
            .font(font)
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surfaceApp))
            .overlay(alignment: .topLeading) {
                if text.wrappedValue.isEmpty {
                    Text(placeholder)
                        .font(font).foregroundStyle(MacTokens.textMuted)
                        .padding(.horizontal, 13).padding(.vertical, 8).allowsHitTesting(false)
                }
            }
    }

    /// Every half hour, as a menu.
    static let times: [String] = (0..<48).map { String(format: "%02d:%02d", $0 / 2, ($0 % 2) * 30) }
}

/// Settings > AI in Kore > Tools (Tauri's mcp-section.tsx): MCP servers the
/// chat's Claude Code and Codex runs may use. Tokens go to the Keychain.
struct McpToolsSettings: View {
    @Environment(MacSession.self) private var session
    @State private var servers = McpServers.shared
    @State private var ownMcp = false
    @State private var adding = false
    @State private var name = ""
    @State private var remote = false
    @State private var command = ""
    @State private var url = ""
    @State private var envKey = ""
    @State private var envValue = ""

    var body: some View {
        SettingsSection("Tools") {
            SettingsField("MCP servers", "Tools Kore’s chat and automations can use, from MCP servers you add. Tokens go to this Mac’s Keychain. To let your other AIs use this vault, see Connect Agents.") {
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    ForEach(servers.all) { server in
                        HStack(spacing: MacTokens.space3) {
                            KoreIcon(name: "Plug", size: 16).foregroundStyle(MacTokens.textMuted)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(server.name).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                                Text(Self.detail(server)).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                            }
                            Spacer(minLength: MacTokens.space2)
                            Toggle(server.name, isOn: Binding(get: { server.enabled }, set: { servers.setEnabled(server.id, $0) }))
                                .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(MacTokens.accentFill)
                            Button { servers.remove(server.id) } label: {
                                KoreIcon(name: "Trash", size: 14).foregroundStyle(MacTokens.textMuted)
                                    .frame(width: 26, height: 26).contentShape(Rectangle())
                            }
                            .buttonStyle(.korePlain).iconHelp("Delete \(server.name)")
                        }
                        .padding(MacTokens.space3)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surface))
                    }
                    if adding { form } else {
                        SettingsButton(title: "Add MCP server", icon: "Plus") { adding = true }
                    }
                }
            }
            if let root = session.store?.vault.root.path {
                SettingsSwitch("Let Kore chat use your own MCP servers and connectors",
                               "In this vault, Claude Code and Codex chat also get the servers and connectors you set up in those apps, like Gmail or Granola. Your messages and the notes the agent reads can reach them. Private notes stay locked, unless a server reads your files itself.",
                               isOn: $ownMcp)
                    .onAppear { ownMcp = OwnMcp.optedIn(root) }
                    .onChange(of: ownMcp) { _, on in OwnMcp.set(root, on) }
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            HStack(spacing: MacTokens.space2) {
                SettingsTextField(placeholder: "Name, like linear", text: $name, width: 180)
                SettingsMenu(selection: Binding(get: { remote ? "http" : "stdio" }, set: { remote = $0 == "http" }),
                             options: [("stdio", "Command"), ("http", "Remote URL")], width: 140)
            }
            if remote {
                SettingsTextField(placeholder: "https://mcp.example.com/mcp", text: $url, mono: true, width: 420)
                    .accessibilityLabel("Server URL")
            } else {
                SettingsTextField(placeholder: "npx -y @modelcontextprotocol/server-github", text: $command, mono: true, width: 420)
            }
            HStack(spacing: MacTokens.space2) {
                SettingsTextField(placeholder: "Env variable (optional)", text: $envKey, mono: true, width: 180)
                SettingsTextField(placeholder: "Its value", text: $envValue, width: 232, secure: true)
            }
            HStack(spacing: MacTokens.space2) {
                Spacer()
                SettingsButton(title: "Cancel", kind: .link) { reset() }
                SettingsButton(title: "Add", kind: .primary, disabled: !valid) { add() }
            }
        }
        .padding(MacTokens.space3)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surface))
    }

    private var valid: Bool {
        let slug = McpServer.slug(name)
        return !slug.isEmpty && !servers.all.contains { $0.name == slug }
            && (remote ? url.hasPrefix("http") : !command.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func add() {
        let words = command.split(separator: " ").map(String.init)
        let key = envKey.trimmingCharacters(in: .whitespaces)
        let server = McpServer(name: McpServer.slug(name),
                               transport: remote ? .http(url: url.trimmingCharacters(in: .whitespaces)) : .stdio(command: words.first ?? "", args: Array(words.dropFirst())),
                               envKeys: key.isEmpty ? [] : [key])
        servers.add(server, secrets: key.isEmpty ? [:] : [key: envValue])
        reset()
    }

    private func reset() {
        adding = false
        name = ""; command = ""; url = ""; envKey = ""; envValue = ""; remote = false
    }

    static func detail(_ server: McpServer) -> String {
        let reach: String = switch server.transport {
        case .stdio(let command, let args): ([command] + args).joined(separator: " ")
        case .http(let url): url
        }
        return reach + (server.envKeys.isEmpty ? "" : " · \(server.envKeys.joined(separator: ", ")) in Keychain")
    }
}

/// Settings > AI in Kore > Prompts (Tauri's ai-prompts-section.tsx): your
/// own prompts, listed before the built-ins in the editor's ⌘⇧J menu
/// (kept by the shared AIStore, as on the iPhone).
struct PromptsSettings: View {
    @State private var store = AIStore.shared
    @State private var editing: AIPrompt?
    @State private var isNew = false

    var body: some View {
        SettingsSection("Prompts") {
            if store.prompts.isEmpty && editing == nil {
                SettingsNote("No saved prompts. Select text in a note and press ⌘⇧J to run the built-in prompts; prompts you save here appear before them.")
            }
            ForEach(store.prompts) { prompt in
                if editing?.id == prompt.id {
                    editor
                } else {
                    LabeledRow(prompt.label, prompt.mode == .replace ? "Replaces the selection" : "Adds below the selection") {
                        HStack(spacing: MacTokens.space2) {
                            SettingsButton(title: "Edit", kind: .link) { isNew = false; editing = prompt }
                            Button { store.removePrompt(prompt.id) } label: {
                                KoreIcon(name: "Trash", size: 14).foregroundStyle(MacTokens.textMuted)
                                    .frame(width: 26, height: 26).contentShape(Rectangle())
                            }
                            .buttonStyle(.korePlain).iconHelp("Delete \(prompt.label)")
                        }
                    }
                }
            }
            if isNew, editing != nil { editor }
            if editing == nil {
                SettingsButton(title: "Add prompt", icon: "Plus", kind: .link) {
                    isNew = true
                    editing = AIPrompt(id: "", label: "", body: "", mode: .replace)
                }
                .padding(.horizontal, MacTokens.space4 + 4).padding(.vertical, 10)
            }
        }
    }

    @ViewBuilder private var editor: some View {
        if let draft = editing {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                SettingsTextField(placeholder: "Name, like Translate to Italian", text: Binding(get: { editing?.label ?? "" }, set: { editing?.label = $0 }), width: 320)
                TextEditor(text: Binding(get: { editing?.body ?? "" }, set: { editing?.body = $0 }))
                    .font(MacTokens.font(MacTokens.textSm))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(height: 110)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surfaceApp))
                    .overlay(alignment: .topLeading) {
                        if draft.body.isEmpty {
                            Text("Translate {{selectedText}} to Italian.")
                                .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textMuted)
                                .padding(.horizontal, 13).padding(.vertical, 8).allowsHitTesting(false)
                        }
                    }
                HStack(spacing: MacTokens.space2) {
                    SettingsMenu(selection: Binding(get: { editing?.mode.rawValue ?? "replace" }, set: { editing?.mode = AIPrompt.Mode(rawValue: $0) ?? .replace }),
                                 options: [("replace", "Replaces the selection"), ("append", "Adds below")], width: 200)
                    Spacer()
                    SettingsButton(title: "Cancel", kind: .link) { editing = nil; isNew = false }
                    SettingsButton(title: "Save", kind: .primary,
                                   disabled: draft.label.trimmingCharacters(in: .whitespaces).isEmpty || draft.body.trimmingCharacters(in: .whitespaces).isEmpty) {
                        let label = draft.label.trimmingCharacters(in: .whitespaces)
                        if isNew { store.addPrompt(label: label, body: draft.body, mode: draft.mode) }
                        else { store.updatePrompt(draft.id, label: label, body: draft.body, mode: draft.mode) }
                        editing = nil
                        isNew = false
                    }
                }
                Text("{{selectedText}} stands for the selection; without it, the selection is sent after your prompt.")
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            }
            .padding(MacTokens.space3)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MacTokens.surface))
            .padding(.horizontal, MacTokens.space2).padding(.bottom, MacTokens.space2)
        }
    }
}
