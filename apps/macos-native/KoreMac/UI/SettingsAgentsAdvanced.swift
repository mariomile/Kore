import AppKit
import SwiftUI

/// Settings > Connect Agents > Advanced (Tauri's agents-advanced-section,
/// folded until opened): the technical ways in, grouped by where the agent
/// runs and when that path works. On this Mac: Kore's agent skills. Without
/// Kore Cloud: remote access through this Mac. With their own computer: the
/// vault's GitHub repository.
struct AgentsAdvancedSettings: View {
    @Environment(MacSession.self) private var session
    @AppStorage(SettingsSheet.pageKey) private var settingsPage = SettingsSheet.Page.sync.rawValue
    @State private var skills: [AgentSkills.Skill] = []
    @State private var problem: String?
    private let backup = GitBackup.shared

    var body: some View {
        SettingsSection("Advanced", collapsed: true) {
            AccessGroup(title: "On this Mac", agents: "Claude Code, Codex, Cursor, Claude Desktop", availability: "While this Mac is on")
            skillsField
            mcpField
            AccessGroup(title: "Without Kore Cloud", agents: "Claude, ChatGPT and Grok through this Mac", availability: "While Kore is open")
            RemoteAccessField(vaultName: vaultName)
            AccessGroup(title: "With their own computer", agents: "Claude Code on the web, Codex cloud", availability: "Always")
            repositoryField
        }
        .task { reloadSkills() }
    }

    private var vaultName: String { session.store?.vault.root.lastPathComponent ?? "your vault" }

    // MARK: MCP server (agents-mcp-field.tsx)

    @State private var mcpReadOnly = false

    @ViewBuilder private var mcpField: some View {
        if let cli = MCPClients.cliPath {
            SettingsField("MCP server", "Give Claude Desktop, Claude Code, Cursor or any MCP client tools to search, read and write your notes. It serves the vault you opened last in Kore, now “\(vaultName)”, so it keeps working if you move or rename it. Private notes stay hidden.") {
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    HStack(spacing: MacTokens.space3) {
                        Toggle("Read-only", isOn: $mcpReadOnly).toggleStyle(.switch).labelsHidden().controlSize(.small).tint(MacTokens.accentFill)
                        Text("Read-only (no tools that write)").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                    }
                    let config = MCPClients.configJSON(cli, readOnly: mcpReadOnly)
                    Text(config)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(MacTokens.textSecondary)
                        .textSelection(.enabled)
                        .padding(MacTokens.space2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(MacTokens.surfaceHover))
                    HStack(spacing: MacTokens.space2) {
                        SettingsCopyButton(text: config, label: "Copy config")
                        SettingsCopyButton(text: MCPClients.addCommand("claude", cli, readOnly: mcpReadOnly), label: "Copy Claude Code command")
                    }
                }
            }
        }
    }

    // MARK: Agent skills

    private var skillsField: some View {
        SettingsField("Agent skills", "Teach Claude Code and other agents to read and write “\(vaultName)” with the kore CLI, and the formats Kore uses: markdown, collections, agent memory.") {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                if MCPClients.cliPath == nil {
                    Text("The skills run the `kore` command, which comes with the Kore app. Install Kore to add them.")
                        .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                } else {
                    Text(AgentSkills.skillsRoot.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(MacTokens.textMuted)
                        .lineLimit(1).truncationMode(.middle)
                    ForEach(skills, id: \.name) { skill in
                        HStack(spacing: MacTokens.space2) {
                            Text(skill.name).font(.system(size: 12, design: .monospaced)).foregroundStyle(MacTokens.text)
                            stateLabel(skill.state)
                        }
                    }
                    HStack(spacing: MacTokens.space2) {
                        if !skills.isEmpty, skills.allSatisfy({ $0.state == .current }) {
                            SettingsPill(text: "Installed")
                        } else if skills.contains(where: { $0.state == .missing || $0.state == .stale }) {
                            SettingsButton(title: skills.contains { $0.state == .stale } ? "Update skills" : "Install skills", kind: .primary) {
                                run { try AgentSkills.install(skills) }
                            }
                        }
                        if skills.contains(where: { $0.state == .current || $0.state == .stale }) {
                            SettingsButton(title: "Remove") { run { try AgentSkills.uninstall(skills) } }
                        }
                    }
                }
                if let problem {
                    Text(problem).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
                }
            }
        }
    }

    @ViewBuilder private func stateLabel(_ state: AgentSkills.InstallState) -> some View {
        switch state {
        case .current:
            HStack(spacing: 4) { KoreIcon(name: "Check", size: 12); Text("Installed") }
                .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
        case .stale: Text("Update available").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
        case .conflict:
            Text("A file Kore doesn’t manage is already there. Move it aside to install.")
                .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
        case .missing: Text("Not installed").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
        }
    }

    private func reloadSkills() {
        guard let root = session.store?.vault.root, let cli = MCPClients.cliPath else { skills = []; return }
        skills = AgentSkills.skills(vault: root, cli: cli)
    }

    private func run(_ action: () throws -> Void) {
        problem = nil
        do { try action() } catch { problem = error.localizedDescription }
        reloadSkills()
    }

    // MARK: GitHub repository

    private var repositoryField: some View {
        let repo = backup.remote.flatMap(Self.githubRepo)
        return SettingsField("GitHub repository", repo == nil
                             ? "These agents read the vault from its GitHub repository. Turn on GitHub sync first."
                             : "Give the agent access to this repository. It reads the notes as Markdown, even when this Mac is off.") {
            if let repo {
                HStack(spacing: MacTokens.space2) {
                    Text(repo).font(.system(size: 12, design: .monospaced)).foregroundStyle(MacTokens.textSecondary).textSelection(.enabled)
                    SettingsCopyButton(text: "https://github.com/\(repo)", label: "Copy repository URL")
                }
            } else {
                SettingsButton(title: "Set up GitHub sync") { settingsPage = SettingsSheet.Page.sync.rawValue }
            }
        }
    }

    /// `owner/name` from an `origin` URL on github.com (https or ssh), else nil.
    static func githubRepo(_ remote: String) -> String? {
        var path = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://github.com/", "http://github.com/", "git@github.com:", "ssh://git@github.com/"] where path.hasPrefix(prefix) {
            path.removeFirst(prefix.count)
            if path.hasSuffix(".git") { path.removeLast(4) }
            let parts = path.split(separator: "/")
            return parts.count == 2 ? parts.joined(separator: "/") : nil
        }
        return nil
    }
}

/// A group heading inside Advanced: where the agents run, which ones, and when it works.
private struct AccessGroup: View {
    let title: String
    let agents: String
    let availability: String

    var body: some View {
        HStack(alignment: .top, spacing: MacTokens.space3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(MacTokens.font(MacTokens.textXs, .semibold)).foregroundStyle(MacTokens.text)
                Text(agents).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            }
            Spacer(minLength: 0)
            Text(availability).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.textSecondary)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Capsule().fill(MacTokens.surfaceHover))
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.top, MacTokens.space3)
        .padding(.bottom, MacTokens.space1)
    }
}

/// Remote access (agents-remote-access-field.tsx): the switch, read-only,
/// the URL and the setup prompt, the token, then the named agents.
private struct RemoteAccessField: View {
    let vaultName: String
    @State private var enabled = RemoteAccess.enabled
    @State private var readOnly = RemoteAccess.readOnly
    @State private var problem: String?
    private let remote = RemoteAccess.shared

    var body: some View {
        SettingsField("Remote access", "Let Claude on the web and iPhone, ChatGPT, Grok and other cloud agents use “\(vaultName)” over the internet through Tailscale Funnel, behind a token. Needs this Mac awake. Private notes stay hidden.") {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                switchRow("Remote access", isOn: $enabled, label: statusText)
                    .onChange(of: enabled) { _, on in remote.setEnabled(on) }
                switchRow("Block writes from remote agents", isOn: $readOnly, label: "Read-only (agents can’t write)")
                    .onChange(of: readOnly) { _, on in remote.setReadOnly(on) }
                if enabled {
                    if case .error(let message) = remote.phase { note(message, tone: MacTokens.destructive) }
                    if let tunnelNote { note(tunnelNote) }
                    if let url = remote.url {
                        Text(url).font(.system(size: 12, design: .monospaced)).foregroundStyle(MacTokens.textSecondary)
                            .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    }
                    buttons
                    if live {
                        note("Paste the setup prompt into any agent: it reads how to connect and asks you for a key. Give it its own key from the list below, or the token. A new token disconnects every agent that signed in with it.")
                    }
                    RemoteAgentsList()
                }
                if let problem { note(problem, tone: MacTokens.destructive) }
            }
        }
    }

    private var live: Bool { if case .on(_, .on) = remote.phase { true } else { false } }

    private var statusText: String {
        guard enabled else { return "Off" }
        switch remote.phase {
        case .starting: return "Starting…"
        case .on(_, .on): return "On, reachable from the internet"
        case .on: return "On, only on this Mac"
        case .error: return "Not running"
        case .off: return "Off"
        }
    }

    private var tunnelNote: String? {
        guard case .on(_, let tunnel) = remote.phase else { return nil }
        switch tunnel {
        case .on: return nil
        case .noTailscale: return "Install Tailscale and sign in to reach it from outside this Mac. For now it runs only at \(RemoteAccess.localURL)."
        case .needsEnable: return "Funnel is off for your tailnet. Turn it on once, then try again."
        case .offline(let message), .error(let message): return message
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: MacTokens.space2) {
            if let url = remote.url {
                SettingsCopyButton(text: RemoteAccess.setupPrompt(url), label: "Copy setup prompt", kind: .primary)
                SettingsCopyButton(text: url, label: "Copy URL")
            }
            SettingsCopyButton(text: RemoteAccess.token(), label: "Copy token")
            if case .on(_, .needsEnable(let enable)) = remote.phase {
                SettingsButton(title: "Turn on Funnel") { NSWorkspace.shared.open(enable) }
            }
            if !live, remote.phase != .starting {
                SettingsButton(title: "Try again") { remote.restart() }
            }
            SettingsButton(title: "New token", kind: .link) { remote.rotateToken() }
        }
    }

    private func switchRow(_ title: String, isOn: Binding<Bool>, label: String) -> some View {
        HStack(spacing: MacTokens.space3) {
            Toggle(title, isOn: isOn).toggleStyle(.switch).labelsHidden().controlSize(.small).tint(MacTokens.accentFill)
            Text(label).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
        }
    }

    private func note(_ text: String, tone: Color = MacTokens.textMuted) -> some View {
        Text(text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(tone).fixedSize(horizontal: false, vertical: true)
    }
}

/// The agents with their own key (agents-remote-agents-list.tsx): what each
/// may do, its key to copy, removing it; a new one gets a name and access.
private struct RemoteAgentsList: View {
    /// A new agent proposes until you trust it with more (Tauri's NEW_AGENT_ACCESS).
    @State private var newAccess: RemoteAccess.Access = .propose
    @State private var name = ""
    @State private var problem: String?
    private let remote = RemoteAccess.shared

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            Text("Agents with their own key").font(MacTokens.font(MacTokens.textXs, .semibold)).foregroundStyle(MacTokens.text)
                .padding(.top, MacTokens.space2)
            ForEach(remote.agents) { agent in
                HStack(spacing: MacTokens.space2) {
                    Text(agent.name).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                    Spacer(minLength: MacTokens.space2)
                    accessMenu(agent.access) { remote.setAccess(agent.id, $0) }
                        .help("What \(agent.name) may do")
                    SettingsCopyButton(text: agent.key, label: "Copy key")
                    SettingsButton(title: "Remove", kind: .danger) { remote.removeAgent(agent.id) }
                }
            }
            HStack(spacing: MacTokens.space2) {
                SettingsTextField(placeholder: "Agent name, e.g. Grok bot", text: $name, width: 220)
                    .onSubmit(add)
                accessMenu(newAccess) { newAccess = $0 }
                    .help("What the new agent may do")
                SettingsButton(title: "Add agent", disabled: name.trimmingCharacters(in: .whitespaces).isEmpty) { add() }
            }
            if let problem {
                Text(problem).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
            }
        }
    }

    private func accessMenu(_ current: RemoteAccess.Access, pick: @escaping (RemoteAccess.Access) -> Void) -> some View {
        Menu {
            ForEach(RemoteAccess.Access.allCases) { access in
                Button { pick(access) } label: { if access == current { Label(access.label, systemImage: "checkmark") } else { Text(access.label) } }
            }
        } label: {
            Text(current.label).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.textSecondary)
        }
        .menuStyle(.button).buttonStyle(.korePlain).fixedSize()
    }

    private func add() {
        problem = nil
        do {
            _ = try remote.addAgent(name, access: newAccess)
            name = ""
            newAccess = .propose
        } catch { problem = error.localizedDescription }
    }
}

/// Copies `text`, then says so for a moment (Tauri's CopyButton).
struct SettingsCopyButton: View {
    /// Read at the click, so a secret is fetched only when it is copied.
    let text: () -> String
    let label: String
    var kind: SettingsButton.Kind = .plain
    @State private var copied = false

    init(text: @autoclosure @escaping () -> String, label: String, kind: SettingsButton.Kind = .plain) {
        self.text = text
        self.label = label
        self.kind = kind
    }

    var body: some View {
        SettingsButton(title: copied ? "Copied" : label, icon: copied ? "Check" : "Copy", kind: kind) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text(), forType: .string)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        }
    }
}
