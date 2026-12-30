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
    /// The agent CLI a new personality answers with, "" for the chat's own model.
    @State private var provider = ""

    private var activeSlug: String? { AgentProfiles.resolve(active, in: profiles)?.slug }

    var body: some View {
        SettingsSection("Personalities", footer: "A soul (who it is, your file) and a memory (what it learns). The active one rides into every chat.") {
            PersonalityRow(name: "Plain assistant", detail: "No soul, the default memory.", isActive: activeSlug == nil,
                           use: { activate(nil) })
            ForEach(profiles) { profile in
                PersonalityRow(name: profile.name, detail: profile.folder, isActive: activeSlug == profile.slug,
                               use: { activate(profile) },
                               own: .init(pinned: profile, pin: { pin($0, to: profile) },
                                          soul: { open(profile.soulPath) },
                                          memory: { open(profile.memoryPath) },
                                          trash: { FileActions.trashPersonality(profile, store: store, session: session) }))
            }
            if naming {
                SettingsForm {
                    ChipFlow(spacing: MacTokens.space2) {
                        SettingsTextField(placeholder: "Name, like Atlas", text: $name, width: 220)
                            .onSubmit(create)
                        PersonalityModelMenu(provider: provider, inForm: true) { provider = $0 ?? "" }
                            .accessibilityIdentifier("personality.model")
                    }
                    HStack(spacing: MacTokens.space2) {
                        SettingsButton(title: "Create", kind: .primary, disabled: name.trimmingCharacters(in: .whitespaces).isEmpty, action: create)
                        SettingsButton(title: "Cancel", kind: .quiet, action: endNaming)
                    }
                }
            } else {
                SettingsAddRow("New personality", tile: true) { naming = true }
            }
        }
        // Again with every change to the notes: a soul edited, trashed or put back.
        .task(id: "\(store.vaultID)#\(store.revision)") {
            let vault = store.vault
            let found = await Task.detached { AgentProfiles.list(in: vault) }.value
            guard !Task.isCancelled else { return }
            profiles = found
            active = AgentProfiles.activeSlug
        }
    }

    /// The menu on a personality's row: its soul note keeps the pick, and the
    /// active one answers with it from the next question.
    private func pin(_ provider: String?, to profile: AgentProfile) {
        var text = ""
        let wrote = FileActions.edit(profile.soulPath, store: store, session: session) {
            text = AgentProfiles.pinning(provider, in: $0)
            return text
        }
        guard wrote, let place = profiles.firstIndex(of: profile) else { return }
        profiles[place] = AgentProfiles.profile(profile.slug, soul: text)
        if activeSlug == profile.slug { activate(profiles[place]) }
    }

    private func activate(_ profile: AgentProfile?) {
        AgentProfiles.activeSlug = profile?.slug
        active = profile?.slug
        // A pinned agent CLI also steers the chat's model, as on the desktop.
        if let kind = profile?.provider, let host = HostEngines.all.first(where: { $0.id == kind }) {
            ChatSettings.model = ChatModelChoice(providerID: host.id, model: host.modelID(profile?.model))
            session.chat.model = ChatSettings.model
        }
    }

    private func create() {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, let profile = try? AgentProfiles.create(named: typed, provider: provider.isEmpty ? nil : provider, in: store.vault) else { return }
        store.noteChangedOnDisk(profile.soulPath)
        store.noteChangedOnDisk(profile.memoryPath)
        endNaming()
        profiles = AgentProfiles.list(in: store.vault)
        activate(profile)
        open(profile.soulPath)
    }

    private func endNaming() {
        naming = false
        name = ""
        provider = ""
    }

    private func open(_ path: String) {
        session.showsSettings = false
        session.go(.note(path))
    }
}

/// The model a personality answers with: the chat's own, any engine of this
/// Mac, or one written by hand in its soul note, there until another is picked.
private struct PersonalityModelMenu: View {
    let provider: String
    var model: String? = nil
    var inForm = false
    let pick: (String?) -> Void

    private var host: HostEngine? { HostEngines.find(provider) }
    /// Not one the menu offers: a provider or a model typed in the soul note.
    private var byHand: String? {
        let name = provider.isEmpty ? nil : AgentProfiles.name(ofProvider: provider)
        if let model { return [name, model].compactMap { $0 }.joined(separator: " · ") }
        return AIStore.shared.hosts.contains { $0.id == provider } ? nil : name
    }
    private var label: String { byHand ?? host?.name ?? Self.chats }
    private static let chats = "Chat’s current model"

    var body: some View {
        Menu {
            option(Self.chats, icon: KoreIcon.asset("Chat", size: 16), isOn: provider.isEmpty && byHand == nil) { pick(nil) }
            ForEach(AIStore.shared.hosts, id: \.id) { host in
                option(host.name, icon: host.logo, isOn: provider == host.id && byHand == nil) { pick(host.id) }
            }
            if let byHand { option("\(byHand), from its soul note", icon: KoreIcon.asset("Pencil", size: 16), isOn: true) {} }
        } label: {
            SettingsMenuLabel(text: label, inForm: inForm) {
                if let logo = host?.logo { ProviderMark(logo: logo, size: 14, brand: true).foregroundStyle(MacTokens.text) }
            }
        }
        .settingsMenu(inForm: inForm)
        .accessibilityLabel("Personality model: \(label)")
    }

    private func option(_ title: String, icon: String?, isOn: Bool, choose: @escaping () -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { _ in choose() })) {
            Label { Text(title) } icon: { if let image = icon.flatMap(Self.glyph) { Image(nsImage: image) } }.menuIcon()
        }
    }

    /// Logos and icons at one size, in the menu's own ink.
    private static func glyph(_ asset: String) -> NSImage? {
        let image = NSImage.tinted(asset, size: 16, color: .black)
        image?.isTemplate = true
        return image
    }
}

/// One personality: its mark, name and folder, then its model, soul, memory
/// and trash, and the check of the active one or Use.
private struct PersonalityRow: View {
    let name: String
    let detail: String
    let isActive: Bool
    let use: () -> Void
    /// What only a personality with a folder has; the plain assistant doesn't.
    var own: Own? = nil

    struct Own {
        let pinned: AgentProfile
        let pin: (String?) -> Void
        let soul: () -> Void
        let memory: () -> Void
        let trash: () -> Void
    }

    var body: some View {
        // In a window too narrow for its words and all its controls, what it
        // opens and changes stands under them.
        ViewThatFits(in: .horizontal) {
            LabeledRow(name, detail, tile: { tile }) {
                HStack(spacing: MacTokens.space1) {
                    ownControls
                    trash
                    choice
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                LabeledRow(name, detail, tile: { tile }) {
                    HStack(spacing: MacTokens.space1) {
                        trash
                        choice
                    }
                }
                if own != nil {
                    // Its words, not their capsules, stand on the card's margin.
                    ChipFlow(spacing: MacTokens.space1) { ownControls }
                        .padding(.horizontal, SettingsMetrics.inset - SettingsMenuInset.value)
                        .padding(.bottom, MacTokens.space1)
                }
            }
        }
        // A click anywhere on the row picks it too.
        .contentShape(Rectangle())
        .onTapGesture { if !isActive { use() } }
    }

    private var tile: some View { SettingsTile(icon: "Bot") }

    @ViewBuilder private var ownControls: some View {
        if let own {
            PersonalityModelMenu(provider: own.pinned.provider ?? "", model: own.pinned.model, pick: own.pin)
                .accessibilityIdentifier("personality.model.\(own.pinned.slug)")
                // Not at the row's end: its whole capsule stays clear of Soul's.
                .padding(.trailing, SettingsMenuInset.value)
            SettingsButton(title: "Soul", kind: .quiet, action: own.soul)
            SettingsButton(title: "Memory", kind: .quiet, action: own.memory)
        }
    }

    @ViewBuilder private var trash: some View {
        if let own {
            StripButton(icon: "Trash", help: "Move to Trash", action: own.trash)
                .accessibilityIdentifier("personality.trash.\(own.pinned.slug)")
        }
    }

    /// Whether it is the one in use, or the way to make it so.
    @ViewBuilder private var choice: some View {
        if isActive {
            KoreIcon(name: "Check", size: 16, spoken: "Active").foregroundStyle(MacTokens.accent)
                .frame(width: 28, height: 28)
        } else {
            SettingsButton(title: "Use", action: use)
        }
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
        SettingsSection("Automations", footer: "They run only in this vault, while Kore has it open. Each run and what it changed is in its history.") {
            ForEach(mine) { routine in
                RoutineRow(routine: routine, agent: agentName(routine.agentSlug), running: routines.running == routine.id,
                           showsHistory: history == routine.id,
                           toggleHistory: { history = history == routine.id ? nil : routine.id },
                           edit: { editing = routine })
            }
            if let editing {
                RoutineEditor(routine: editing, profiles: profiles, types: store.types.map(\.tag)) { saved in
                    if let saved {
                        if routines.all.contains(where: { $0.id == saved.id }) { routines.update(saved.id) { $0.edit(as: saved) } }
                        else { routines.add(saved) }
                    }
                    self.editing = nil
                }
            }
            if editing == nil {
                if !mine.contains(where: { $0.name == RoutinePresets.memoryCurator.name }) {
                    SettingsAddRow("Add Memory curator", tile: true) { add(RoutinePresets.memoryCurator) }
                }
                if !mine.contains(where: { $0.name == RoutinePresets.weeklyReview.name }) {
                    SettingsAddRow("Add Weekly review", tile: true) {
                        editing = draft(RoutinePresets.weeklyReview.name, RoutinePresets.weeklyReview.prompt, RoutinePresets.weeklyReview.schedule)
                    }
                }
                SettingsAddRow("New automation", tile: true) { editing = draft("", "", .daily(time: "08:00")) }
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
        return parts.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LabeledRow(routine.name, detail, tile: { SettingsTile(icon: "CalendarClock") }) {
                HStack(spacing: MacTokens.space1) {
                    if !routine.runs.isEmpty { StripButton(icon: "History", help: "Run history", active: showsHistory, action: toggleHistory).accessibilityIdentifier("automation.history.\(routine.name)") }
                    StripButton(icon: "Pencil", help: "Edit", action: edit).accessibilityIdentifier("automation.edit.\(routine.name)")
                    if running {
                        StripButton(icon: "Stop", help: "Stop") { Routines.shared.stop() }
                    } else {
                        StripButton(icon: "Play", help: "Run now") { Routines.shared.run(routine.id) }
                            .accessibilityIdentifier("automation.run.\(routine.name)")
                    }
                    StripButton(icon: "Trash", help: "Delete") { Routines.shared.remove(routine.id) }
                        .accessibilityIdentifier("automation.delete.\(routine.name)")
                    SettingsKnob(routine.name, isOn: Binding(get: { routine.enabled }, set: { on in
                        Routines.shared.update(routine.id) { $0.enabled = on; if on { $0.failures = 0; $0.retryAt = nil } }
                    }))
                    .padding(.leading, MacTokens.space1)
                }
            }
            if showsHistory { history }
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            ForEach(routine.runs, id: \.started) { run in
                HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                    Circle().fill(run.skipped == true ? MacTokens.textMuted : run.ok ? MacTokens.success : MacTokens.destructive).frame(width: 6, height: 6)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                    Text(run.started.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(MacTokens.text)
                    Text(run.error ?? (run.skipped == true ? "Skipped: the gate script found nothing to do" : run.changed.isEmpty ? "No notes changed" : run.changed.joined(separator: ", ")))
                        .foregroundStyle(run.ok ? MacTokens.textSecondary : MacTokens.destructive)
                        .lineLimit(2)
                }
            }
        }
        .font(MacTokens.secondary)
        // Under the row's words, past its tile.
        .padding(.leading, SettingsMetrics.inset + SettingsTile.size + MacTokens.space3)
        .padding(.trailing, SettingsMetrics.inset)
        .padding(.vertical, MacTokens.space1)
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
        SettingsForm {
            SettingsTextField(placeholder: "Name, like Morning brief", text: $routine.name, width: 320)
            SettingsTextArea("What should the agent do on each run?", text: $routine.prompt, height: 120, inForm: true)
            HStack(spacing: MacTokens.space2) {
                SettingsMenu(selection: Binding(get: { routine.agentSlug ?? "" }, set: { routine.agentSlug = $0.isEmpty ? nil : $0 }),
                             options: [("", "Default assistant")] + profiles.map { ($0.slug, $0.name) }, inForm: true)
                SettingsMenu(selection: Binding(get: { kind.rawValue }, set: { kind = Kind(rawValue: $0) ?? .daily }),
                             options: Kind.allCases.map { ($0.rawValue, $0.label) }, inForm: true)
                if kind == .weekly {
                    SettingsMenu(selection: Binding(get: { String(weekday) }, set: { weekday = Int($0) ?? 0 }),
                                 options: Calendar.current.weekdaySymbols.enumerated().map { (String($0.offset), $0.element) }, inForm: true)
                }
                if kind != .event {
                    SettingsMenu(selection: $time, options: Self.times.map { ($0, $0) }, inForm: true)
                }
                Spacer()
            }
            // On a line of its own: beside the others it pushed the card out of the page's column.
            if kind == .event {
                HStack(spacing: MacTokens.space2) {
                    SettingsMenu(selection: Binding(get: { event.rawValue }, set: { event = Routine.Event(rawValue: $0) ?? .rowCreated }),
                                 options: [(Routine.Event.rowCreated.rawValue, "Note created"), (Routine.Event.rowUpdated.rawValue, "Note updated")], inForm: true)
                    SettingsMenu(selection: $tag, options: [("", "Type")] + typeOptions.map { ($0, "#" + $0) }, inForm: true)
                    Spacer()
                }
            }
            SettingsTextArea("Gate script (optional), like git log --since=yesterday --oneline", text: $script, height: 44, mono: true, inForm: true)
            Text("Runs through Claude Code, Codex or your provider with the chosen agent’s soul and memory. A clock schedule needs Kore open at that time or after it. A type’s runs start while Kore is open, when a note of that type arrives from another app or device. With a gate script, no output means nothing to do: the run is skipped and no AI is used. Its output goes to the agent.")
                .font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: MacTokens.space2) {
                Spacer()
                SettingsButton(title: "Cancel", kind: .quiet) { done(nil) }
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
        SettingsSection("Tools", footer: "Kore’s chat and automations use these MCP servers. Their tokens stay in this Mac’s Keychain. To let your other AIs use this vault, see Connect Agents.") {
            ForEach(servers.all) { server in
                LabeledRow(server.name, Self.detail(server), tile: { SettingsTile(icon: "Plug") }) {
                    HStack(spacing: MacTokens.space2) {
                        StripButton(icon: "Trash", help: "Delete \(server.name)") { servers.remove(server.id) }
                        SettingsKnob(server.name, isOn: Binding(get: { server.enabled }, set: { servers.setEnabled(server.id, $0) }))
                    }
                }
            }
            if adding { form } else {
                SettingsAddRow("Add MCP server", tile: true) { adding = true }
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
        SettingsForm {
            HStack(spacing: MacTokens.space2) {
                SettingsTextField(placeholder: "Name, like linear", text: $name, width: 180)
                SettingsMenu(selection: Binding(get: { remote ? "http" : "stdio" }, set: { remote = $0 == "http" }),
                             options: [("stdio", "Command"), ("http", "Remote URL")], inForm: true)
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
                SettingsButton(title: "Cancel", kind: .quiet) { reset() }
                SettingsButton(title: "Add", kind: .primary, disabled: !valid) { add() }
            }
        }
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
        return reach + (server.envKeys.isEmpty ? "" : ", \(server.envKeys.joined(separator: ", ")) in Keychain")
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
        SettingsSection("Prompts", footer: "Select text in a note and press ⌘⇧J: your prompts come before the built-in ones.") {
            ForEach(store.prompts) { prompt in
                if editing?.id == prompt.id {
                    editor
                } else {
                    LabeledRow(prompt.label, prompt.mode == .replace ? "Replaces the selection" : "Adds below the selection") {
                        HStack(spacing: MacTokens.space1) {
                            StripButton(icon: "Pencil", help: "Edit \(prompt.label)") { isNew = false; editing = prompt }
                            StripButton(icon: "Trash", help: "Delete \(prompt.label)") { store.removePrompt(prompt.id) }
                        }
                        .padding(.trailing, -6)
                    }
                }
            }
            if isNew, editing != nil { editor }
            if editing == nil {
                SettingsAddRow("Add prompt") {
                    isNew = true
                    editing = AIPrompt(id: "", label: "", body: "", mode: .replace)
                }
            }
        }
    }

    @ViewBuilder private var editor: some View {
        if let draft = editing {
            SettingsForm {
                SettingsTextField(placeholder: "Name, like Translate to Italian", text: Binding(get: { editing?.label ?? "" }, set: { editing?.label = $0 }), width: 320)
                SettingsTextArea("Translate {{selectedText}} to Italian.", text: Binding(get: { editing?.body ?? "" }, set: { editing?.body = $0 }), height: 110, inForm: true)
                HStack(spacing: MacTokens.space2) {
                    SettingsMenu(selection: Binding(get: { editing?.mode.rawValue ?? "replace" }, set: { editing?.mode = AIPrompt.Mode(rawValue: $0) ?? .replace }),
                                 options: [("replace", "Replaces the selection"), ("append", "Adds below")], inForm: true)
                    Spacer()
                    SettingsButton(title: "Cancel", kind: .quiet) { editing = nil; isNew = false }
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
                    .font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
