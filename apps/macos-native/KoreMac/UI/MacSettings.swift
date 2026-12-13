import SwiftUI

/// Settings (⌘,), as the Kore app's (components/settings/sections.ts): the
/// pages down the left, each with its glyph, one plain sentence under its
/// title, then its sections. Pages with nothing to set on this Mac yet stay out.
struct MacSettings: View {
    enum Page: String, CaseIterable, Identifiable {
        case sync, ai, agents, appearance, writing, vault, about
        var id: String { rawValue }

        var title: String {
            switch self {
            case .sync: "Sync"
            case .ai: "AI in Kore"
            case .agents: "Other AIs"
            case .appearance: "Appearance"
            case .writing: "Writing"
            case .vault: "Vault"
            case .about: "About Kore"
            }
        }

        var icon: String {
            switch self {
            case .sync: "Refresh"
            case .ai: "Sparkles"
            case .agents: "Bot"
            case .appearance: "Sun"
            case .writing: "Pencil"
            case .vault: "Folder"
            case .about: "Info"
            }
        }

        var detail: String {
            switch self {
            case .sync: "Keep your notes the same on every device, and get them back if something goes wrong."
            case .ai: "The AI that answers you inside Kore. It changes your notes for you, always one Undo away."
            case .agents: "Give your other AIs your Kore memory. Notes marked private never leave your devices."
            case .appearance: "How Kore looks: light or dark, its accent and the size of your notes."
            case .writing: "How the editor behaves while you write."
            case .vault: "The folder your notes live in, and how Kore reads it."
            case .about: "Version, updates and privacy."
            }
        }

        /// A new cluster starts here (SETTINGS_GROUP_BREAKS).
        var breaks: Bool { self == .appearance || self == .vault }
    }

    @Environment(MacSession.self) private var session
    @AppStorage("kore.mac.settingsPage") private var page = Page.sync
    @AppStorage(MacGlass.key) private var glass = false
    @State private var autoUpdate = Updates.shared.installsAutomatically

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Page.allCases) { entry in
                    if entry.breaks { Color.clear.frame(height: MacTokens.space3) }
                    PageRow(page: entry, lit: entry == page) { page = entry }
                }
                Spacer()
            }
            .padding(MacTokens.space2)
            .padding(.top, MacTokens.space2)
            .frame(width: 200)
            .background(MacTokens.surfaceApp)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(page.title).font(MacTokens.font(MacTokens.textXl, .semibold)).foregroundStyle(MacTokens.text)
                    Text(page.detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 30)
                .padding(.top, MacTokens.space6)
                Form { content }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(MacTokens.surface)
        }
        .frame(width: 760, height: 560)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .sync:
            if let cloud = session.cloud {
                KoreCloudSettings(cloud: cloud)
            } else {
                Section("Kore Cloud") { muted("Open a vault to sync it.") }
            }
        case .ai:
            AISettings()
        case .agents:
            OtherAIsSettings()
        case .appearance:
            AppearanceSettings()
        case .writing:
            WritingSettings()
        case .vault:
            Section("Folder") {
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    Text(session.store?.vault.root.path ?? "None open")
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                        .textSelection(.enabled)
                    HStack {
                        Button("Open another vault…") { session.chooseVault() }
                        if session.store != nil { Button("Close vault") { session.closeVault() } }
                    }
                }
            }
        case .about:
            Section("About") {
                LabeledContent("Version") {
                    Text("Kore Native for Mac \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                }
                LabeledContent("Release notes") {
                    Button("What’s new") {
                        session.showsWhatsNew = true
                        NSApp.windows.first { $0.isVisible && $0.title != "Settings" && $0.identifier?.rawValue.contains("Settings") != true }?.makeKeyAndOrderFront(nil)
                    }
                }
                muted("Your notes stay plain Markdown files in your folder. Notes marked private never leave this Mac.")
            }
            Section("Updates") {
                Toggle("Install updates automatically", isOn: $autoUpdate)
                    .toggleStyle(.switch)
                    .disabled(!Updates.shared.available)
                    .onChange(of: autoUpdate) { _, on in Updates.shared.installsAutomatically = on }
                LabeledContent("New version") {
                    Button("Check now") { Updates.shared.check() }.disabled(!Updates.shared.available)
                }
                muted(Updates.shared.available
                    ? "Kore downloads new versions in the background and opens the new one the next time you start it."
                    : "This build doesn’t update itself. Install the signed DMG from the Kore releases page.")
            }
            Section("Look") {
                Toggle("Liquid Glass (preview)", isOn: $glass).toggleStyle(.switch)
                muted("The window takes on your desktop through Kore's own tone; tabs, round buttons and search become glass. Pages stay solid so reading never sits on glass.")
            }
        }
    }

    private func muted(_ text: String) -> some View {
        Text(text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private struct PageRow: View {
        let page: Page
        let lit: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: page.icon, size: 16).foregroundStyle(lit ? MacTokens.accent : MacTokens.textSecondary)
                    Text(page.title).font(MacTokens.font(MacTokens.textSm, lit ? .medium : .regular)).foregroundStyle(MacTokens.text)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                    .fill(lit ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
        }
    }
}

/// Kore Cloud on this Mac: paste the pairing link from the Kore app
/// (Settings, Sync, Add iPhone, Copy link), then the vault syncs while this
/// app is open, the way it does on the iPhone.
private struct KoreCloudSettings: View {
    let cloud: KoreCloudSync
    @Environment(MacSession.self) private var session
    @State private var link = ""
    @State private var joining = false
    @State private var problem: String?

    var body: some View {
        Section("Kore Cloud") {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                if cloud.connected {
                    Text(status)
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                    if case .paused = cloud.status {
                        Button("Apply the deletions") { cloud.confirmDeletions() }
                    }
                    if cloud.status == .needsDeviceVault {
                        Button("Open a vault on this Mac…") { session.chooseVault() }
                    }
                    HStack {
                        Button("Sync now") { cloud.syncSoon(force: true) }
                            .disabled(session.koreAppRunning)
                        Button("Disconnect") { cloud.disconnect() }
                    }
                } else {
                    Text("Paste the pairing link from Kore: Settings, Sync, Add iPhone, Copy link.")
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                    HStack {
                        TextField("", text: $link, prompt: Text("kore://pair?…"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 240)
                        Button(joining ? "Connecting…" : "Connect") { join() }
                            .disabled(joining || link.isEmpty)
                    }
                    if let problem {
                        Text(problem).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
                    }
                }
            }
        }
    }

    private var status: String {
        if session.koreAppRunning { return "Kore is open and syncing this Mac, so this app waits." }
        switch cloud.status {
        case .off: return "Off"
        case .syncing: return "Syncing…"
        case .synced(let at): return "\(cloud.notesInSync) notes in sync · \(RelativeDay.recency(at))"
        case .needsDeviceVault: return "This vault is in iCloud Drive, and Kore Cloud never syncs an iCloud folder. Open a folder on this Mac to sync it."
        case .offline(let why): return "Offline: \(why)"
        case .failed(let why): return "Kore Cloud answered with an error: \(why)"
        case .paused(let held):
            switch held {
            case .incoming(let deleted, let tracked): return "Held: Kore Cloud would delete \(deleted) of \(tracked) notes here."
            case .outgoing(let deleted, let tracked, _): return "Held: this Mac would delete \(deleted) of \(tracked) notes in Kore Cloud."
            }
        }
    }

    private func join() {
        // Kore Cloud and iCloud Drive never carry the same vault (Mario, 2026-12-13).
        if let id = session.store?.vaultID, KoreCloudSync.isICloud(id) {
            problem = "This vault is in iCloud Drive. Kore Cloud syncs a folder on this Mac only: open one first."
            return
        }
        joining = true
        problem = nil
        Task {
            do {
                try await cloud.connect(link: link)
                link = ""
                session.resumeCloud()
            } catch {
                problem = "That link did not work. Make a new one in Kore and paste it here."
            }
            joining = false
        }
    }
}

/// AI (Settings, AI in the Kore app): Claude Code on this Mac's
/// subscription, the providers added with a key, and the chat's own
/// instructions. Keys go to the Keychain through the shared AIStore.
private struct AISettings: View {
    @State private var store = AIStore.shared
    @State private var claudeCode: Bool?
    @State private var codex: Bool?
    @State private var provider: AIProviderID = .anthropic
    @State private var key = ""
    @State private var model = ""
    @State private var baseURL = AICatalog.defaultCompatibleBaseURL
    @State private var instructions = ChatSettings.customInstructions

    /// ChatGPT sign-in is the iPhone's own flow; the Mac adds keys.
    private static let addable = AICatalog.providers.filter { $0.id != .chatgpt }

    var body: some View {
        Section("Who answers") {
            CLIRow(name: "Claude Code", logo: "Logo-claude", installed: claudeCode,
                   ready: "Installed: chat answers on your Claude subscription.",
                   missing: "Not installed. Get it at claude.com/claude-code, then run `claude` once in Terminal to sign in.")
            CLIRow(name: "Codex", logo: "Logo-openai", installed: codex,
                   ready: "Installed: chat answers on your ChatGPT plan.",
                   missing: "Not installed. Run `npm i -g @openai/codex`, then `codex login` once in Terminal.")
            ForEach(store.providers) { config in
                LabeledContent {
                    HStack {
                        Text(AICatalog.modelLabel(config.provider, config.model) + (config.keyHint.isEmpty ? "" : "  ·  …" + config.keyHint))
                            .font(MacTokens.font(MacTokens.textXs))
                            .foregroundStyle(MacTokens.textSecondary)
                        Spacer()
                        Button("Remove") { store.remove(config.id) }
                    }
                } label: {
                    HStack(spacing: MacTokens.space2) {
                        if let logo = config.info.logo {
                            Image(logo).resizable().scaledToFit().frame(width: 14, height: 14)
                        }
                        Text(config.label)
                    }
                }
            }
            Picker("Add a provider", selection: $provider) {
                ForEach(Self.addable, id: \.id) { Text($0.label).tag($0.id) }
            }
            .onChange(of: provider) { model = AICatalog.info(provider).models.first?.id ?? "" }
            Picker("Model", selection: $model) {
                ForEach(AICatalog.info(provider).models, id: \.id) { Text($0.label).tag($0.id) }
            }
            if provider == .openAICompatible {
                TextField("Base URL", text: $baseURL)
            }
            SecureField("API key", text: $key, prompt: Text(AICatalog.info(provider).keyPlaceholder))
            HStack {
                Spacer()
                Button("Add") {
                    _ = store.add(provider: provider, model: model.isEmpty ? (AICatalog.info(provider).models.first?.id ?? "") : model,
                                  baseURL: provider == .openAICompatible ? baseURL : nil, apiKey: key, makeDefault: store.providers.isEmpty)
                    key = ""
                }
                .disabled(AICatalog.requiresKey(provider) && key.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        Section("How it works") {
            LabeledContent("Instructions") {
                TextEditor(text: $instructions)
                    .font(MacTokens.font(MacTokens.textXs))
                    .frame(height: 64)
                    .onChange(of: instructions) { ChatSettings.customInstructions = instructions }
            }
        }
        .task {
            if model.isEmpty { model = AICatalog.info(provider).models.first?.id ?? "" }
            claudeCode = await Task.detached { ClaudeCodeEngine.installed }.value
            codex = await Task.detached { CodexEngine.installed }.value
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
        LabeledContent {
            Text(installed == nil ? "Checking…" : installed == true ? ready : missing)
                .font(MacTokens.font(MacTokens.textXs))
                .foregroundStyle(MacTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } label: {
            HStack(spacing: MacTokens.space2) {
                Image(logo).resizable().scaledToFit().frame(width: 14, height: 14)
                Text(name)
            }
        }
    }
}

/// Other AIs (settings/agents-section.tsx): the Kore link every agent adds,
/// the agents that reach Kore through Kore Cloud with whether each is in,
/// the coding agents on this Mac added in one click (Codex: one command to
/// paste), then what they know about you.
private struct OtherAIsSettings: View {
    @Environment(MacSession.self) private var session
    @State private var cloudAgents: [CloudAgent]?
    @State private var local: [MCPClients.Client: Bool] = [:]
    @State private var busy: MCPClients.Client?
    @State private var problem: (MCPClients.Client, String)?
    @State private var copied: String?

    var body: some View {
        Section("Your Kore link") {
            if let url = session.cloud?.connectorURL {
                HStack(spacing: MacTokens.space2) {
                    Text(url).font(.system(size: 12, design: .monospaced)).foregroundStyle(MacTokens.textSecondary)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: MacTokens.space2)
                    copyButton(url, label: "Copy link")
                }
                muted("Paste the link in any app that supports MCP. It works even when this Mac is off.")
            } else {
                muted("Comes with Kore Cloud: connect it under Sync, then every AI on the web can add your notes.")
            }
        }
        Section("Add Kore to") {
            ForEach(AgentDestination.cloud) { agent in
                row(agent.name, agent.detail, mark: agent.mark) {
                    if cloudAgents?.contains(where: agent.serves) == true { connectedPill } else {
                        muted(session.cloud?.connected == true ? "Add it from \(agent.name) with your link" : "Needs Kore Cloud")
                    }
                }
            }
            ForEach(MCPClients.Client.allCases, id: \.self) { client in
                let mark = AgentDestination.mac.first { $0.name == client.rawValue }?.mark
                row(client.rawValue, client == .codex ? "On this Mac: paste the command in Terminal once" : "On this Mac", mark: mark) {
                    if client == .codex {
                        if let cli = MCPClients.cliPath { copyButton(MCPClients.codexCommand(cli), label: "Copy command") }
                    } else if local[client] == true && busy != client {
                        connectedPill
                    } else {
                        Button(busy == client ? "Adding…" : "Add") { add(client) }
                            .disabled(busy != nil || MCPClients.cliPath == nil)
                    }
                }
                if let problem, problem.0 == client {
                    Text(problem.1).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
                }
            }
            if MCPClients.cliPath == nil {
                muted("The agents on this Mac run the `kore` command, which comes with the Kore app. Install Kore to add them.")
            }
        }
        Section("What they know about you") {
            Button { openAboutYou() } label: { knowledge("User", "About you", "Who you are and how you work. Your AIs keep it current.") }
                .buttonStyle(.plain)
            Button { session.go(.memory) } label: { knowledge("Book", "Memory", "Facts, open loops and sessions your AIs save on their own.") }
                .buttonStyle(.plain)
        }
        .task {
            refreshLocal()
            if let cloud = session.cloud, cloud.connected { cloudAgents = try? await cloud.agents() }
        }
    }

    private var connectedPill: some View {
        HStack(spacing: 4) {
            KoreIcon(name: "Check", size: 12)
            Text("Connected").font(MacTokens.font(MacTokens.text2xs, .medium))
        }
        .foregroundStyle(MacTokens.success)
        .padding(.horizontal, 8).frame(height: 22)
        .background(Capsule().fill(MacTokens.success.opacity(0.1)))
    }

    private func row<Action: View>(_ name: String, _ detail: String, mark: String?, @ViewBuilder action: () -> Action) -> some View {
        HStack(spacing: MacTokens.space3) {
            ZStack {
                Circle().fill(MacTokens.surfaceHover)
                if let mark { Image(mark).resizable().scaledToFit().frame(width: 14, height: 14) } else {
                    KoreIcon(name: "Plug", size: 14).foregroundStyle(MacTokens.textSecondary)
                }
            }
            .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                Text(detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            }
            Spacer(minLength: MacTokens.space2)
            action()
        }
    }

    private func knowledge(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: MacTokens.space3) {
            KoreIcon(name: icon, size: 16).foregroundStyle(MacTokens.textSecondary).frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                Text(detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            }
            Spacer(minLength: 0)
            KoreIcon(name: "ChevronRight", size: 14).foregroundStyle(MacTokens.textMuted)
        }
        .contentShape(Rectangle())
    }

    private func copyButton(_ text: String, label: String) -> some View {
        Button(copied == text ? "Copied" : label) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = text
            Task { try? await Task.sleep(for: .seconds(1.5)); if copied == text { copied = nil } }
        }
    }

    private func muted(_ text: String) -> some View {
        Text(text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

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

    /// `agents/user.md`, made the first time it is opened (the iPhone's row).
    private func openAboutYou() {
        guard let store = session.store else { return }
        let path = "agents/user.md"
        if !store.exists(path) {
            try? store.vault.append("# About you\n\nWhat your agents know about you — name, role, preferences, how you like to work. Agents keep this current; edit it any time.", to: path)
        }
        session.go(.note(path))
    }
}
