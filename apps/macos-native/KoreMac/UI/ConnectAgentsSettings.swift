import SwiftUI

/// Settings > Connect Agents: the apps that can use your notes, the ones you
/// can add, each with one button (AgentDialogs.swift), and what they know
/// about you. The iPhone's AgentsPage, plus the agents that run on this Mac.
struct ConnectAgentsSettings: View {
    @Environment(MacSession.self) private var session
    @AppStorage(SettingsSheet.pageKey) private var settingsPage = SettingsSheet.Page.sync.rawValue
    @State private var dialog: Dialog?
    /// The agents on this Mac that have Kore in their own config.
    @State private var local: Set<MCPClients.Client> = []
    @State private var busy: MCPClients.Client?
    @State private var problem: (client: MCPClients.Client, text: String)?
    /// Counts the returns to Kore, from the browser where an app finishes connecting.
    @State private var returns = 0

    /// What makes the connected apps worth reading again.
    private struct Watch: Equatable {
        let shown: Bool
        let connected: Bool?
        let returns: Int
        let approving: String?
    }

    private var watch: Watch {
        Watch(shown: session.showsSettings, connected: session.cloud?.connected, returns: returns, approving: session.approving?.id)
    }

    private enum Dialog: Identifiable {
        case connected(ConnectedAgent)
        case local(MCPClients.Client)
        case connect(AgentDestination, link: String)
        case codex(cli: String)
        case anyOther(link: String)
        case newKey(KoreAppCloud.Owner, link: String)

        var id: String {
            switch self {
            case .connected(let agent): "connected \(agent.id)"
            case .local(let client): "local \(client.rawValue)"
            case .connect(let agent, _): "connect \(agent.id)"
            case .codex: "codex"
            case .anyOther: "any other"
            case .newKey: "new key"
            }
        }
    }

    private var connected: [ConnectedAgent] { ConnectedAgent.rows(session.cloud?.agents ?? []) }
    private var localConnected: [MCPClients.Client] { MCPClients.Client.allCases.filter(local.contains) }

    /// The apps Kore Cloud hasn't let in yet.
    private var others: [AgentDestination] {
        let taken = Set(connected.map(\.id))
        return AgentDestination.cloud.filter { !taken.contains($0.id) }
    }

    var body: some View {
        DirectionHero(from: ["Kore"], to: ["Logo-claude", "Logo-openai", "MarkGrok"])
            .padding(.top, -MacTokens.space4)
            .padding(.bottom, MacTokens.space8)
            .task { refreshLocal() }
            .task(id: watch) { if watch.shown { await session.cloud?.watchAgents() } }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in returns += 1 }
            .koreDialog(item: $dialog, content: shown)
            // The app being connected has come to ask: its dialog has done its work.
            .onChange(of: session.approving) { _, link in if link != nil { dialog = nil } }
        if session.cloud?.connectorURL == nil { needsCloud }
        if !connected.isEmpty || !local.isEmpty {
            SettingsSection("Connected") {
                ForEach(connected) { agent in
                    openRow(agent.name, agent.summary, mark: agent.mark) { dialog = .connected(agent) }
                }
                ForEach(localConnected, id: \.self) { client in
                    openRow(client.rawValue, "On this Mac", mark: client.mark) { dialog = .local(client) }
                }
            }
        }
        SettingsSection("Add Kore to") {
            if let link = session.cloud?.connectorURL {
                ForEach(others) { agent in
                    connectRow(agent.name, agent.detail, mark: agent.mark) { dialog = .connect(agent, link: link) }
                }
            } else {
                ForEach(AgentDestination.cloud) { agent in
                    row(agent.name, "Needs Kore Cloud", mark: agent.mark) { EmptyView() }
                }
                .opacity(0.5)
            }
            ForEach(MCPClients.Client.allCases.filter { !local.contains($0) }, id: \.self) { client in
                connectRow(client.rawValue, "On this Mac", mark: client.mark, busy: busy == client, disabled: MCPClients.cliPath == nil || busy != nil) { connect(client) }
                if let problem, problem.client == client {
                    Text(problem.text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, MacTokens.space4).padding(.bottom, MacTokens.space2)
                }
            }
            if let link = session.cloud?.connectorURL {
                connectRow(AgentDestination.anyOther.name, AgentDestination.anyOther.detail, mark: nil) { dialog = .anyOther(link: link) }
            }
            localNote
        }
        SettingsSection("What they know about you") {
            openRow("About you", "Who you are and how you work. Your AIs keep it current.", icon: "User", action: openAboutYou)
            openRow("Memory", "Facts, open loops and sessions your AIs save on their own.", icon: "Book") {
                close()
                session.go(.memory)
            }
        }
        AgentsAdvancedSettings()
    }

    // MARK: Parts

    private var needsCloud: some View {
        HStack(spacing: MacTokens.space4) {
            SettingsLabel(title: "Turn on Kore Cloud first", detail: "Claude, ChatGPT and Grok reach your notes through it. Free, in your own Cloudflare.")
            Spacer(minLength: 0)
            SettingsButton(title: "Set up", kind: .primary) { settingsPage = SettingsSheet.Page.sync.rawValue }
                .accessibilityIdentifier("agents-set-up-cloud")
        }
        .padding(MacTokens.space4)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceApp))
        .padding(.bottom, MacTokens.space8)
    }

    /// What keeps this Mac's agents from Kore, or from its latest notes.
    @ViewBuilder private var localNote: some View {
        if MCPClients.cliPath == nil {
            SettingsNote("The agents on this Mac run the `kore` command, and this build of Kore has none.")
        } else if AgentIndex.shared.state == .noNode {
            SettingsNote("Install Node.js so your agents see this vault’s latest notes, links and tags: Kore keeps the index they read with it.")
        } else if case .failed(let why) = AgentIndex.shared.state {
            SettingsNote("Your agents may miss this vault’s latest changes: the index they read could not be updated (\(why)). Kore tries again in a few minutes.")
        }
    }

    private func row(_ name: String, _ detail: String, mark: String? = nil, icon: String = "Plug", @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: MacTokens.space3) {
            SettingsTile(icon: icon, image: mark)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                Text(detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            }
            Spacer(minLength: MacTokens.space2)
            trailing()
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, 10)
    }

    private func openRow(_ name: String, _ detail: String, mark: String? = nil, icon: String = "Plug", action: @escaping () -> Void) -> some View {
        Button(action: action) {
            row(name, detail, mark: mark, icon: icon) {
                KoreIcon(name: "ChevronRight", size: 14).foregroundStyle(MacTokens.textMuted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("agent-\(name)")
    }

    private func connectRow(_ name: String, _ detail: String, mark: String?, busy: Bool = false, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        row(name, detail, mark: mark) {
            SettingsButton(title: busy ? "Connecting…" : "Connect", disabled: disabled, action: action)
                .accessibilityLabel("Connect \(name)")
                .accessibilityIdentifier("connect-\(name)")
        }
    }

    // MARK: Dialogs

    @ViewBuilder private func shown(_ dialog: Dialog) -> some View {
        switch dialog {
        case .connected(let agent):
            ConnectedAgentDialog(name: agent.name, mark: agent.mark, facts: Self.facts(agent)) { [cloud = session.cloud] in
                try await cloud?.disconnect(agent)
            }
        case .local(let client):
            ConnectedAgentDialog(name: client.rawValue, mark: client.mark, facts: [("Can", "Read and edit notes"), ("Runs on", "This Mac")]) {
                defer { refreshLocal() }
                try await Task.detached { try MCPClients.disconnect(client) }.value
            }
        case .connect(let agent, let link):
            if let setup = agent.setup?(link) {
                ConnectAgentDialog(agent: agent, detail: "Works even when your Mac is off. You choose what it can do when it asks.", setup: setup,
                                   pluginLink: agent.id == AgentDestination.chatGPT ? link : nil)
            }
        case .codex(let cli):
            if let codex = AgentDestination.mac.first(where: { $0.name == MCPClients.Client.codex.rawValue }) {
                ConnectAgentDialog(agent: codex, detail: "It reads and edits the notes on this Mac.",
                                   setup: .init(button: "Copy command", copies: MCPClients.codexCommand(cli), steps: ["Open Terminal, paste it and press Return."]))
            }
        case .anyOther(let link):
            if let cloud = session.cloud {
                AnyOtherAppDialog(link: link, cloud: cloud) { self.dialog = .newKey($0, link: link) }
            }
        case .newKey(let owner, let link):
            if let cloud = session.cloud {
                NewKeyDialog(owner: owner, cloud: cloud) { self.dialog = .anyOther(link: link) }
            }
        }
    }

    private static func facts(_ agent: ConnectedAgent) -> [(label: String, value: String)] {
        var facts: [(label: String, value: String)] = []
        if let access = agent.access { facts.append(("Can", access == .write ? "Read and edit notes" : "Read notes")) }
        if !agent.hosts.isEmpty { facts.append(("Signed in from", agent.hosts.formatted(.list(type: .and)))) }
        return facts
    }

    // MARK: This Mac's agents

    private func refreshLocal() {
        withAnimation(MacTokens.snappy) { local = Set(MCPClients.Client.allCases.filter(MCPClients.connected)) }
    }

    private func connect(_ client: MCPClients.Client) {
        if client == .codex {
            if let cli = MCPClients.cliPath { dialog = .codex(cli: cli) }
            return
        }
        busy = client
        problem = nil
        Task {
            do { try await Task.detached { try MCPClients.connect(client) }.value } catch { problem = (client, error.localizedDescription) }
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

private extension MCPClients.Client {
    /// Its brand mark (the shared `AgentDestination`).
    var mark: String? { AgentDestination.mac.first { $0.name == rawValue }?.mark }
}
