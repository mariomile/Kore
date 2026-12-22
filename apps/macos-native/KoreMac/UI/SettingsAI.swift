import AppKit
import SwiftUI

/// Settings > AI in Kore (Tauri's ai-providers-section.tsx, ai-chat-section.tsx,
/// audio-memos-section.tsx): who answers, how it works, voice memos. Keys go
/// to the Keychain through the shared AIStore.
struct AISettings: View {
    @Environment(MacSession.self) private var session
    @State private var store = AIStore.shared
    @State private var cursor: Bool?
    @State private var adding = false
    @State private var instructions = ChatSettings.customInstructions

    var body: some View {
        DirectionHero(from: ["Logo-claude", "Logo-openai", "Logo-gemini"], to: ["Kore"])
            .padding(.top, -MacTokens.space4)
            .padding(.bottom, MacTokens.space8)
        SettingsSection("Who answers") {
            ForEach(CLISignIn.allCases) { flow in CLIAccountRow(flow: flow) }
            CLIRow(name: "Cursor", logo: "MarkCursor", installed: cursor,
                   ready: "On this Mac · answers on your Cursor plan, read-only: it never edits your notes",
                   missing: "Not installed. Get the Cursor CLI at cursor.com/cli, then run `cursor-agent login` once in Terminal.")
            ForEach(store.providers) { config in ProviderRow(config: config, store: store) }
            if adding {
                AddProvider(store: store) { adding = false }
            } else {
                SettingsButton(title: "Add provider", icon: "Plus", kind: .link) { adding = true }
                    .padding(.horizontal, MacTokens.space4 + 4).padding(.vertical, 10)
            }
        }
        SettingsSection("How it works") {
            LabeledRow("Changes notes for you", "Directly, with an Undo in the chat. Private notes stay off limits.") {
                SettingsPill(text: "Always on")
            }
            SettingsField("Instructions", "Sent with every AI chat (up to 20,000 characters). Kore’s note-search, citation, and privacy rules still apply.") {
                TextEditor(text: $instructions)
                    .font(MacTokens.font(MacTokens.textSm))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(height: 110)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(MacTokens.textMuted.opacity(0.22), lineWidth: 1).allowsHitTesting(false))
                    .overlay(alignment: .topLeading) {
                        if instructions.isEmpty {
                            Text("Be concise. Challenge my assumptions and ask clarifying questions.")
                                .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textMuted)
                                .padding(.horizontal, 13).padding(.vertical, 8).allowsHitTesting(false)
                        }
                    }
                    .onChange(of: instructions) { ChatSettings.customInstructions = instructions }
                HStack {
                    Spacer()
                    SettingsButton(title: "Use default", kind: .link, disabled: instructions.isEmpty) { instructions = "" }
                }
            }
        }
        PromptsSettings()
        McpToolsSettings()
        if let vault = session.store {
            PersonalitiesSettings().environment(vault)
            AutomationsSettings().environment(vault)
        }
        SettingsSection("Voice memos") {
            SettingsSwitch("Transcription auto-format", "Use AI to add punctuation, paragraphs, and light Markdown while preserving the original meaning.",
                           isOn: Binding(get: { store.transcriptionFormat }, set: { store.transcriptionFormat = $0 }))
            let configured = store.configuredTranscriptionProviders
            if configured.isEmpty {
                SettingsNote("Add an OpenAI or Google provider above to choose the model that transcribes your voice notes.")
            }
            ForEach(configured, id: \.self) { provider in
                SettingsField("\(AICatalog.info(provider).label) transcription model", "The speech-to-text model for voice notes. Pick a listed one or type any model id the provider accepts — chat models are a separate choice and never used here.") {
                    // Empty follows the provider's default, shown as the placeholder.
                    ModelCombo(model: Binding(get: { store.transcriptionModels[provider.rawValue] ?? "" },
                                              set: { store.setTranscriptionModel(provider, $0.trimmingCharacters(in: .whitespaces)) }),
                               options: AICatalog.transcriptionModels(provider), placeholder: AICatalog.defaultTranscriptionModel(provider),
                               label: "\(AICatalog.info(provider).label) transcription model")
                }
            }
        }
        .task {
            cursor = await Task.detached { CursorEngine.installed }.value
        }
    }
}

/// Tauri's ai-direction-hero.tsx: the AIs on one side, an arrow, Kore on the other.
struct DirectionHero: View {
    let from: [String]
    let to: [String]

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            stack(from)
            KoreIcon(name: "ArrowRight", size: 14).foregroundStyle(MacTokens.textMuted)
            stack(to)
        }
    }

    private func stack(_ marks: [String]) -> some View {
        HStack(spacing: -8) {
            ForEach(marks, id: \.self) { mark in
                ZStack {
                    Circle().fill(MacTokens.surfaceActive)
                    Circle().strokeBorder(MacTokens.surface, lineWidth: 2)
                    if mark == "Kore" {
                        Image("KoreLogo").resizable().scaledToFit().frame(width: 16, height: 16).foregroundStyle(MacTokens.text)
                    } else {
                        Image(mark).resizable().scaledToFit().frame(width: 16, height: 16)
                    }
                }
                .frame(width: 36, height: 36)
            }
        }
    }
}

/// Tauri's ModelCombobox: a model id typed freely, or picked from the listed
/// ones in the menu at its end. An empty field falls back to the default.
struct ModelCombo: View {
    @Binding var model: String
    let options: [AIModelOption]
    let placeholder: String
    let label: String
    var width: CGFloat = 300

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            SettingsTextField(placeholder: placeholder, text: $model, mono: true, width: width - 32)
                .accessibilityLabel(label)
            Menu {
                ForEach(options, id: \.id) { option in
                    Toggle(option.label, isOn: Binding(get: { option.id == (model.isEmpty ? placeholder : model) }, set: { _ in model = option.id }))
                }
            } label: {
                KoreIcon(name: "ChevronDown", size: 12, spoken: "Listed models").foregroundStyle(MacTokens.textMuted)
                    .frame(width: 28, height: 28).contentShape(Circle())
            }
            .menuStyle(.button).buttonStyle(.korePlain).menuIndicator(.hidden).fixedSize()
            .iconHelp("Listed models")
        }
    }
}

/// An agent CLI on this Mac: its logo, name and whether chat can use it.
private struct CLIRow: View {
    let name: String
    let logo: String
    let installed: Bool?
    let ready: String
    let missing: String

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            SettingsTile(icon: nil, image: logo)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(name).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                    Text("CLI").font(MacTokens.font(11, .medium)).foregroundStyle(MacTokens.textMuted)
                        .padding(.horizontal, 5).frame(height: 16)
                        .background(RoundedRectangle(cornerRadius: 4).fill(MacTokens.surfaceActive))
                }
                Text(installed == nil ? "Checking…" : installed == true ? ready : missing)
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: MacTokens.space2)
            if installed == true { SettingsPill(text: "Ready") }
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, 10)
    }
}

/// Claude Code or Codex on this Mac, with its own sign-in (Tauri's
/// CliSignIn): the CLI runs its login, Kore relays the page and reads back
/// who is signed in.
private struct CLIAccountRow: View {
    let flow: CLISignIn
    @State private var installed: Bool?
    @State private var status: CLISignIn.Status?
    @State private var problem: String?
    @State private var signing: Task<Void, Never>?
    @State private var page: URL?
    @State private var signFailed: String?

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            SettingsTile(icon: nil, image: flow == .claude ? "Logo-claude" : "Logo-openai")
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(flow.cliName).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                    Text("CLI").font(MacTokens.font(11, .medium)).foregroundStyle(MacTokens.textMuted)
                        .padding(.horizontal, 5).frame(height: 16)
                        .background(RoundedRectangle(cornerRadius: 4).fill(MacTokens.surfaceActive))
                }
                Text(detail)
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(problem == nil ? MacTokens.textMuted : MacTokens.destructive)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: MacTokens.space2)
            actions
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, 10)
        .task { await refresh() }
        .onDisappear { signing?.cancel() }
    }

    private var detail: String {
        if let problem { return problem }
        if signing != nil { return "Finish signing in with \(flow.accountName) in your browser…" }
        guard let installed else { return "Checking \(flow.cliName) sign-in…" }
        if !installed { return "Not installed. Install it with `\(flow.installCommand)` in Terminal." }
        guard let status else { return "Checking \(flow.cliName) sign-in…" }
        if status.loggedIn { return status.detail.isEmpty ? "Signed in with \(flow.accountName)." : status.detail }
        return "Not signed in. Chat uses your \(flow.accountName) subscription through \(flow.cliName)."
    }

    @ViewBuilder private var actions: some View {
        if signing != nil {
            if flow.cliOpensBrowser, let page {
                SettingsButton(title: "Open page", kind: .link) { NSWorkspace.shared.open(page) }
            }
            SettingsButton(title: "Cancel") { cancel() }
        } else if installed == false || (installed == true && status == nil && problem != nil) {
            SettingsButton(title: "Check again") { Task { await refresh() } }
        } else if let status {
            if status.loggedIn {
                SettingsButton(title: "Sign out") { signOut() }
            } else {
                SettingsButton(title: "Sign in with \(flow.accountName)", kind: .primary) { signIn() }
            }
        }
    }

    /// Reads the CLI's sign-in again. A sign-in's own failure stays shown
    /// unless the CLI now reports it signed in after all.
    private func refresh() async {
        let flow = flow
        installed = await Task.detached { flow.installed }.value
        guard installed == true else { status = nil; return }
        do {
            let read = try await flow.status()
            status = read
            if read.loggedIn || signFailed == nil { problem = nil }
            signFailed = nil
        } catch {
            status = nil
            problem = "Couldn’t run \(flow.cliName) (\(error.localizedDescription))."
        }
    }

    private func signIn() {
        problem = nil
        page = nil
        let flow = flow
        signing = Task {
            do {
                let failed = try await flow.signIn { url in
                    Task { @MainActor in
                        page = url
                        if !flow.cliOpensBrowser { NSWorkspace.shared.open(url) }
                    }
                }
                signFailed = failed
            } catch {
                signFailed = error.localizedDescription
            }
            // Cancelled: the row has moved on, maybe to a new sign-in.
            if Task.isCancelled { signFailed = nil; return }
            signing = nil
            problem = signFailed
            await refresh()
        }
    }

    private func cancel() {
        signing?.cancel()
        signing = nil
        Task { await refresh() }
    }

    private func signOut() {
        let flow = flow
        Task {
            await flow.signOut()
            await refresh()
        }
    }
}

/// A provider added with a key: its mark, key hint, model menu, Default, remove.
private struct ProviderRow: View {
    let config: AIProviderConfig
    let store: AIStore

    var body: some View {
        let isDefault = store.defaultProvider?.id == config.id
        HStack(spacing: MacTokens.space3) {
            SettingsTile(icon: "Sparkles", image: config.info.logo)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(config.label).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                    Text(signedIn ? "Plan" : "API key").font(MacTokens.font(11, .medium)).foregroundStyle(MacTokens.textMuted)
                        .padding(.horizontal, 5).frame(height: 16)
                        .background(RoundedRectangle(cornerRadius: 4).fill(MacTokens.surfaceActive))
                }
                Text(detail)
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            }
            Spacer(minLength: MacTokens.space2)
            SettingsMenu(selection: Binding(get: { config.model }, set: { store.setDefaultModel(config.id, $0) }),
                         options: store.models(for: config).map { ($0.id, $0.label) }, width: 190)
            if isDefault {
                Text("Default").font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.accentSoftText)
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(Capsule().fill(MacTokens.accentSoft))
            } else {
                SettingsButton(title: "Make default", kind: .link) { store.makeDefault(config.id) }
            }
            StripButton(icon: "Close", help: "Remove \(config.label)") { remove() }
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, 10)
    }

    private var signedIn: Bool { config.provider == .chatgpt }

    private var detail: String {
        if signedIn {
            guard let session = ChatGPTAuth.session else { return "Signed out · add it again to sign in" }
            return session.email.map { "Signed in as \($0)" } ?? "Signed in with ChatGPT"
        }
        return config.keyHint.isEmpty ? "No API key" : "API key ·····\(config.keyHint)"
    }

    /// The last ChatGPT provider takes its sign-in with it (revoked, then forgotten).
    private func remove() {
        let lastPlan = signedIn && store.providers.filter { $0.provider == .chatgpt }.count == 1
        store.remove(config.id)
        if lastPlan { Task { await ChatGPTAuth.signOut() } }
    }
}

/// Adding a provider: which one, its model, its key.
private struct AddProvider: View {
    let store: AIStore
    let done: () -> Void
    @State private var provider = AIProviderID.anthropic.rawValue
    @State private var model = ""
    @State private var key = ""
    @State private var baseURL = AICatalog.defaultCompatibleBaseURL
    @State private var signing: Task<Void, Never>?
    private var signingIn: Bool { signing != nil }
    @State private var problem: String?

    private var id: AIProviderID { AIProviderID(rawValue: provider) ?? .anthropic }
    /// ChatGPT pays with the user's plan: a sign-in page instead of a key
    /// (the shared ChatGPTAuth, the iPhone's own flow).
    private var chatgpt: Bool { id == .chatgpt }

    var body: some View {
        SettingsField("Add provider", chatgpt
                      ? "Sign in on OpenAI’s page: your ChatGPT plan pays, no API key. The sign-in stays in this Mac’s Keychain."
                      : "Your key goes to this Mac’s Keychain and is sent only to the provider.") {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                HStack(spacing: MacTokens.space2) {
                    SettingsMenu(selection: $provider, options: AICatalog.providers.map { ($0.id.rawValue, $0.label) }, width: 180)
                    SettingsMenu(selection: $model, options: AICatalog.info(id).models.map { ($0.id, $0.label) }, width: 220)
                }
                if id == .openAICompatible {
                    SettingsTextField(placeholder: "Base URL", text: $baseURL, width: 408)
                }
                if chatgpt {
                    HStack(spacing: MacTokens.space2) {
                        SettingsButton(title: signingIn ? "Finish in your browser…" : "Sign in with ChatGPT", kind: .primary, disabled: signingIn) { signIn() }
                        SettingsButton(title: "Cancel") { signing?.cancel(); done() }
                    }
                    if let problem {
                        Text(problem).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
                    }
                } else {
                    HStack(spacing: MacTokens.space2) {
                        SecureField("", text: $key, prompt: Text(AICatalog.info(id).keyPlaceholder).foregroundStyle(MacTokens.textMuted))
                            .textFieldStyle(.plain)
                            .font(MacTokens.font(MacTokens.textSm))
                            .padding(.horizontal, 10).frame(width: 300, height: 32)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surface))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(MacTokens.textMuted.opacity(0.22), lineWidth: 1).allowsHitTesting(false))
                        SettingsButton(title: "Add", kind: .primary, disabled: AICatalog.requiresKey(id) && key.trimmingCharacters(in: .whitespaces).isEmpty) {
                            _ = store.add(provider: id, model: model.isEmpty ? (AICatalog.info(id).models.first?.id ?? "") : model,
                                          baseURL: id == .openAICompatible ? baseURL : nil, apiKey: key, makeDefault: store.providers.isEmpty)
                            done()
                        }
                        SettingsButton(title: "Cancel", action: done)
                    }
                }
            }
        }
        .onAppear { model = AICatalog.info(id).models.first?.id ?? "" }
        .onChange(of: provider) { model = AICatalog.info(id).models.first?.id ?? ""; problem = nil }
    }

    /// OpenAI's page in the system sign-in sheet; the plan's models decide
    /// which one the provider starts on (the iPhone's AddProviderSheet).
    private func signIn() {
        problem = nil
        signing = Task {
            defer { signing = nil }
            do {
                let chosen = try await ChatGPTAuth.connect(wantedModel: model)
                // Cancel closed the form while the page was still open.
                guard !Task.isCancelled else { return }
                _ = store.add(provider: .chatgpt, model: chosen, baseURL: nil, apiKey: "", makeDefault: store.providers.isEmpty)
                done()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

/// Settings > Connect Agents (agents-section.tsx): the Kore link every agent adds,
/// the agents that reach Kore, then what they know about you.
struct OtherAIsSettings: View {
    @Environment(MacSession.self) private var session
    @State private var cloudAgents: [CloudAgent]?
    @State private var local: [MCPClients.Client: Bool] = [:]
    @State private var busy: MCPClients.Client?
    @State private var problem: (MCPClients.Client, String)?
    @State private var copied: String?
    /// This Mac keeps the owner key of a Kore Cloud (attributes only: macOS asks nothing until Copy key).
    @State private var ownerKeyHere = KoreAppCloud.available
    /// This Mac's own device key, which the sign-in page takes from Worker 0.8.8.
    @State private var deviceKey: String?

    var body: some View {
        DirectionHero(from: ["Kore"], to: ["Logo-claude", "Logo-openai", "Logo-gemini"])
            .padding(.top, -MacTokens.space4)
            .padding(.bottom, MacTokens.space8)
        SettingsSection("Add Kore to") {
            if let url = session.cloud?.connectorURL {
                SettingsField("Your Kore link", "Any app that takes an MCP server by link needs these two: the link, and the key its sign-in asks for. Always on, even when this Mac is off.") {
                    VStack(spacing: MacTokens.space2) {
                        linkField("Link", url, mono: true) { copyButton(url, label: "Copy link") }
                        if ownerKeyHere || deviceKey != nil {
                            linkField("Key", String(repeating: "•", count: 16), mono: false) {
                                SettingsCopyButton(text: agentKey(for: url), label: "Copy key")
                            }
                        } else {
                            Text("Its sign-in asks for your key: approve it from Kore on the Mac that set up Kore Cloud.")
                                .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } else {
                SettingsNote("Your Kore link comes with Kore Cloud: connect it under Sync, then every AI on the web can add your notes.")
            }
            ForEach(AgentDestination.cloud) { agent in
                row(agent.name, agent.detail, mark: agent.mark) {
                    if cloudAgents?.contains(where: agent.serves) == true { SettingsPill(text: "Connected") }
                    else if let link = session.cloud?.connectorURL { addButton(agent, link: link) }
                    else {
                        Text("Needs Kore Cloud")
                            .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                    }
                }
            }
            ForEach(MCPClients.Client.allCases, id: \.self) { client in
                let mark = AgentDestination.mac.first { $0.name == client.rawValue }?.mark
                row(client.rawValue, client == .codex ? "On this Mac · one command in Terminal" : "On this Mac", mark: mark) {
                    if client == .codex {
                        if let cli = MCPClients.cliPath { copyButton(MCPClients.codexCommand(cli), label: "Copy command") }
                    } else if local[client] == true && busy != client {
                        SettingsPill(text: "Connected")
                    } else {
                        SettingsButton(title: busy == client ? "Adding…" : "Add", disabled: busy != nil || MCPClients.cliPath == nil) { add(client) }
                    }
                }
                if let problem, problem.0 == client {
                    Text(problem.1).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
                        .padding(.horizontal, MacTokens.space4)
                }
            }
            if MCPClients.cliPath == nil {
                SettingsNote("The agents on this Mac run the `kore` command, and this build of Kore has none.")
            } else if AgentIndex.shared.state == .noNode {
                SettingsNote("Install Node.js so your agents see this vault’s latest notes, links and tags: Kore keeps the index they read with it.")
            } else if case .failed(let why) = AgentIndex.shared.state {
                SettingsNote("Your agents may miss this vault’s latest changes: the index they read could not be updated (\(why)). Kore tries again in a few minutes.")
            }
        }
        SettingsSection("What they know about you") {
            Button { openAboutYou() } label: { knowledge("User", "About you", "Who you are and how you work. Your AIs keep it current.") }
                .buttonStyle(.korePlain)
            Button { close(); session.go(.memory) } label: { knowledge("Book", "Memory", "Facts, open loops and sessions your AIs save on their own.") }
                .buttonStyle(.korePlain)
        }
        .task {
            refreshLocal()
            if let cloud = session.cloud, cloud.connected {
                cloudAgents = try? await cloud.agents()
                deviceKey = await cloud.keyForAgents()
            }
        }
        AgentsAdvancedSettings()
    }

    private func row<Action: View>(_ name: String, _ detail: String, mark: String?, @ViewBuilder action: () -> Action) -> some View {
        HStack(spacing: MacTokens.space3) {
            SettingsTile(icon: "Plug", image: mark)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                Text(detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            }
            Spacer(minLength: MacTokens.space2)
            action()
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, 10)
    }

    /// The key an agent's sign-in takes (`AgentsKoreLink`): the owner key
    /// where this Mac set up this Kore Cloud, else this Mac's device key.
    /// Read at the click, so the keychain is asked only on Copy key.
    private func agentKey(for url: String) -> String {
        if let owner = KoreAppCloud.owner(), KoreAppCloud.connectorURL(owner) == url { return owner.ownerKey }
        return deviceKey ?? ""
    }

    private func linkField<Copy: View>(_ label: String, _ value: String, mono: Bool, @ViewBuilder copy: () -> Copy) -> some View {
        HStack(spacing: MacTokens.space3) {
            Text(label).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                .frame(width: 28, alignment: .leading)
            Text(value)
                .font(mono ? .system(size: 12, design: .monospaced) : MacTokens.font(MacTokens.textXs))
                .tracking(mono ? 0 : 2)
                .foregroundStyle(MacTokens.textSecondary)
                .lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            copy()
        }
        .padding(.leading, MacTokens.space3).padding(.trailing, 4)
        .frame(minHeight: 36)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surface))
    }

    private func knowledge(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: MacTokens.space3) {
            SettingsTile(icon: icon)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                Text(detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            }
            Spacer(minLength: 0)
            KoreIcon(name: "ChevronRight", size: 14).foregroundStyle(MacTokens.textMuted)
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    /// How Kore gets into this agent (the shared `AgentDestination.AddBy`):
    /// its dialog with Kore filled in, its page with the link on the
    /// clipboard, or the words to send it.
    @ViewBuilder private func addButton(_ agent: AgentDestination, link: String) -> some View {
        switch agent.addBy {
        case .install(let url, _):
            SettingsButton(title: "Add") { open(url(link)) }
        case .connector(let url, _):
            SettingsButton(title: copied == link ? "Link copied" : "Add") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(link, forType: .string)
                copied = link
                open(url)
            }
        case .message:
            copyButton(AgentDestination.setupMessage(link), label: "Copy message")
        case .commands, .other:
            copyButton(link, label: "Copy link")
        }
    }

    private func open(_ url: String) {
        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
    }

    private func copyButton(_ text: String, label: String) -> some View { SettingsCopyButton(text: text, label: label) }

    private func refreshLocal() {
        for client in MCPClients.Client.allCases where client != .codex { local[client] = MCPClients.connected(client) }
    }

    private func add(_ client: MCPClients.Client) {
        busy = client
        problem = nil
        Task {
            let result = await Task.detached { () -> String? in
                do { try MCPClients.connect(client); return nil } catch { return error.localizedDescription }
            }.value
            if let result { problem = (client, result) }
            refreshLocal()
            busy = nil
        }
    }

    private func close() { session.showsSettings = false }

    /// `agents/user.md`, made the first time it is opened (the iPhone's row).
    private func openAboutYou() {
        guard let store = session.store else { return }
        let path = "agents/user.md"
        if !store.exists(path) {
            try? store.vault.append("# About you\n\nWhat your agents know about you — name, role, preferences, how you like to work. Agents keep this current; edit it any time.", to: path)
        }
        close()
        session.go(.note(path))
    }
}
