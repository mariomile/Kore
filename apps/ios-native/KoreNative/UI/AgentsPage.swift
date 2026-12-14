import SwiftUI

/// Settings, Connect Agents (settings-agents-group.tsx, agents-connect-dialog.tsx):
/// your Kore link and key on top, then every agent Kore can join, each
/// opening its own numbered steps, and what they know about you.
struct AgentsPage: View {
    /// How Kore gets into an agent (`AddKoreBy`, agent-destinations.tsx).
    enum AddBy {
        /// Its connector dialog with Kore filled in.
        case install(url: (String) -> String, howTo: String)
        /// A page of its own where the link is pasted.
        case connector(url: String, howTo: String)
        /// A message that asks the agent to add Kore itself.
        case message
        /// Lines to run or paste on the Mac, built from the link.
        /// Tauri's RemoteCodingSteps (core cloud/agent-setup.ts); a nil value is a step with no button.
        case mac([(text: String, label: String, value: ((String) -> String)?)])
        /// Any other app: the link where it asks for a server URL.
        case other
    }

    /// One row of the Agents list (`CLOUD_AGENTS`, `MAC_AGENTS`).
    struct Destination: Identifiable {
        let name: String
        let detail: String
        /// A brand mark; nil wears the generic plug.
        let mark: String?
        let addBy: AddBy
        /// The sites it signs in from, and the name pattern for older grants.
        var hosts: [String] = []
        var matches: String?
        var id: String { name }

        func serves(_ agent: CloudAgent) -> Bool {
            if let host = agent.host { return hosts.contains { host == $0 || host.hasSuffix(".\($0)") } }
            return matches.map { agent.name.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil } ?? false
        }
    }

    /// Claude's Add custom connector dialog with Kore filled in (`claudeConnectorInstallUrl`).
    static func claudeInstallURL(_ link: String) -> String {
        var c = URLComponents(string: "https://claude.ai/customize/connectors")!
        c.queryItems = [.init(name: "modal", value: "add-custom-connector"), .init(name: "connectorName", value: "Kore"), .init(name: "connectorUrl", value: link)]
        return c.url!.absoluteString
    }

    /// The message that asks an agent to add Kore by itself (`agentSetupMessage`).
    static func setupMessage(_ link: String) -> String {
        "Add this remote MCP server and call it Kore: \(link). It uses streamable HTTP with OAuth sign-in."
    }

    static let known = [
        Destination(name: "Claude", detail: "Web, desktop and iPhone", mark: "MarkClaude",
                    addBy: .install(url: claudeInstallURL, howTo: "Claude opens Add custom connector with Kore filled in: press Add."),
                    hosts: ["claude.ai", "claude.com"], matches: "claude"),
        Destination(name: "ChatGPT", detail: "Web and app", mark: "MarkOpenAI",
                    addBy: .connector(url: "https://chatgpt.com/plugins", howTo: "In ChatGPT, open Plugins, press +, choose Add custom MCP server and paste the link as the Server URL."),
                    hosts: ["chatgpt.com", "openai.com"], matches: "chatgpt|openai"),
        Destination(name: "Grok", detail: "Web and app", mark: "MarkGrok",
                    addBy: .connector(url: "https://grok.com/connectors", howTo: "In Grok, open Connectors, choose New Connector, then Custom, and paste the link."),
                    hosts: ["grok.com", "x.ai"], matches: "grok|xai"),
        Destination(name: "Instinct", detail: "WhatsApp and iMessage", mark: nil, addBy: .message,
                    hosts: ["instinct.com", "instinct.co"], matches: "instinct"),
        Destination(name: "Claude Code", detail: "On your Mac", mark: "MarkClaude",
                    addBy: .mac([
                        (text: "On your computer, run this in Terminal.", label: "Copy command", value: { "claude mcp add --transport http kore \($0)" }),
                        (text: "In Claude Code, type /mcp, choose kore and sign in.", label: "", value: nil),
                    ]),
                    matches: "claude code|claude-code"),
        Destination(name: "Codex", detail: "On your Mac", mark: "MarkOpenAI",
                    addBy: .mac([(text: "On your computer, run this in Terminal. It signs Codex in.", label: "Copy command",
                                  value: { "codex mcp add kore --url \($0) && codex mcp login kore" })]),
                    matches: "codex"),
        Destination(name: "Cursor", detail: "On your Mac", mark: "MarkCursor",
                    addBy: .mac([(text: "In Cursor, open Settings, then MCP, add a new server and paste this.", label: "Copy JSON",
                                  value: { "{\n  \"mcpServers\": {\n    \"kore\": {\n      \"url\": \"\($0)\"\n    }\n  }\n}" })]),
                    hosts: ["cursor.com", "cursor.sh"], matches: "cursor"),
    ]
    static let anyOther = Destination(name: "Any other app", detail: "Anything that supports MCP", mark: nil, addBy: .other)

    @Environment(KoreCloudSync.self) private var cloud
    @Environment(VaultStore.self) private var store
    @Environment(\.closeSettings) private var close
    @State private var agents: [CloudAgent]?
    @State private var deviceKey: String?
    @State private var connecting: Destination?

    /// Agents Kore Cloud let in that are none of the known ones.
    private var others: [CloudAgent] {
        (agents ?? []).filter { agent in !Self.known.contains { $0.serves(agent) } }
    }

    var body: some View {
        List {
            PageIntro(page: .agents)
            Section { KoreLinkCard(link: cloud.connectorURL, key: deviceKey) }
                .listRowSeparator(.hidden)
            Section {
                ForEach(Self.known) { agent in
                    agentRow(agent, connected: agents?.contains(where: agent.serves) == true)
                }
                ForEach(others) { agent in
                    agentRow(Destination(name: agent.name, detail: agent.host ?? "Connected through Kore Cloud", mark: nil, addBy: .other, matches: NSRegularExpression.escapedPattern(for: agent.name)), connected: true)
                }
                agentRow(Self.anyOther, connected: false)
            } header: { SectionTitle(text: "Agents") }
            .listRowSeparator(.hidden)
            Section {
                Button { openAboutYou() } label: {
                    knowledgeRow(icon: "User", title: "About you", detail: "Who you are and how you work. Your AIs keep it current.")
                }
                .accessibilityIdentifier("about-you")
                NavigationLink {
                    MemoryScreen()
                } label: {
                    knowledgeRow(icon: "Book", title: "Memory", detail: "Facts, open loops and sessions your AIs save on their own.")
                }
            } header: { SectionTitle(text: "What they know about you") } footer: {
                Text("Kept as notes in your vault. Your AIs read them and keep them current.").font(.inter(13))
            }
            .listRowSeparator(.hidden)
        }
        .font(.inter(15))
        .koreList()
        .navigationTitle("Connect Agents")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $connecting) { agent in ConnectAgentSheet(agent: agent, deviceKey: deviceKey) }
        .task(id: cloud.connected) {
            agents = cloud.connected ? try? await cloud.agents() : nil
            deviceKey = await cloud.keyForAgents()
        }
    }

    // MARK: Rows

    private func agentRow(_ agent: Destination, connected: Bool) -> some View {
        Button { connecting = agent } label: {
            HStack(spacing: Tokens.space3) {
                AgentLogo(mark: agent.mark, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(agent.name).font(.inter(15, .medium)).foregroundStyle(Color(token: Tokens.text))
                    Text(agent.detail).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                }
                Spacer(minLength: Tokens.space2)
                if connected { ConnectedPill() }
                KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
            }
            .frame(minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("agent-\(agent.name)")
    }

    private func knowledgeRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: Tokens.space3) {
            ZStack {
                Circle().fill(Color(token: Tokens.surfaceActive))
                KoreIcon(name: icon, size: 18).foregroundStyle(Color(token: Tokens.textSecondary))
            }
            .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.inter(15, .medium)).foregroundStyle(Color(token: Tokens.text))
                Text(detail).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// Opens the About you profile (`agents/user.md`), seeding it first.
    private func openAboutYou() {
        let path = "agents/user.md"
        if !store.exists(path) {
            try? store.vault.append("# About you\n\nWhat your agents know about you — name, role, preferences, how you like to work. Agents keep this current; edit it any time.", to: path)
        }
        IntentInbox.shared.openPath = path
        close()
    }
}

/// "Your Kore link" (`AgentsKoreLink`): the one link every agent adds, and
/// the key its sign-in asks for. On a paired iPhone the key is this
/// iPhone's own (Worker 0.8.8); an older Worker takes the Mac's, so the
/// sign-in is approved there.
private struct KoreLinkCard: View {
    let link: String?
    let key: String?

    var body: some View {
        HStack(spacing: Tokens.space3) {
            ZStack {
                Circle().fill(Color(token: Tokens.accentSoft))
                KoreIcon(name: "Cloud", size: 20).foregroundStyle(Color(token: Tokens.accentSoftText))
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your Kore link").font(.inter(15, .semibold)).foregroundStyle(Color(token: Tokens.text))
                Text(link == nil ? "Comes with Kore Cloud, free in your own Cloudflare account" : "Always on, even when your Mac is off")
                    .font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 56)
        if let link {
            CopyField(label: "Link", text: link, button: "Copy link", id: "copy-kore-link")
            if let key {
                CopyField(label: "Key", text: String(repeating: "•", count: 16), copies: key, button: "Copy key", id: "copy-kore-key")
            } else {
                Text("Its sign-in asks for your key: approve it from Kore on your Mac.")
                    .font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
            }
        } else {
            Text("Connect this iPhone to Kore Cloud in Settings, Sync, and every agent reaches your notes through it.")
                .font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
        }
    }
}

struct ConnectedPill: View {
    var body: some View {
        HStack(spacing: Tokens.space1) {
            KoreIcon(name: "Check", size: 14)
            Text("Connected").font(.inter(12, .medium))
        }
        .foregroundStyle(Color(token: Tokens.success))
        .padding(.horizontal, Tokens.space2)
        .frame(height: 24)
        .background(Capsule().fill(Color(token: Tokens.success).opacity(0.14)))
    }
}

/// An agent's logo, or the generic plug for one Kore has no logo for.
private struct AgentLogo: View {
    let mark: String?
    var size: CGFloat = 36

    var body: some View {
        if let mark {
            AgentMark(asset: mark, size: size)
        } else {
            ZStack {
                Circle().fill(Color(token: Tokens.surfaceActive))
                KoreIcon(name: "Plug", size: size * 0.5).foregroundStyle(Color(token: Tokens.text))
            }
            .frame(width: size, height: size)
        }
    }
}

/// "Connect <name>" (`AgentsConnectDialog`): the logo and whether it is
/// connected (asked again every three seconds while open), numbered steps
/// each with its own button, and the Kore link.
private struct ConnectAgentSheet: View {
    let agent: AgentsPage.Destination
    let deviceKey: String?
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(\.dismiss) private var dismiss
    @State private var connected = false

    private struct Step: Identifiable {
        let text: String
        let label: String
        let action: Action
        var id: String { text }
        enum Action { case copy(String), open(String), none }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: Tokens.space3) {
                        AgentLogo(mark: agent.mark, size: 48)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(agent.name).font(.inter(17, .semibold)).foregroundStyle(Color(token: Tokens.text))
                            if connected {
                                ConnectedPill()
                            } else {
                                Text("Not connected").font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 64)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("agent-status")
                }
                .listRowBackground(Color.clear)
                if let link = cloud.connectorURL {
                    Section {
                        ForEach(Array(steps(link).enumerated()), id: \.offset) { index, step in stepRow(index + 1, step) }
                    } footer: {
                        Text(connected ? "\(agent.name) can use your notes now. Disconnect it from Kore on your Mac." : "Waiting for \(agent.name) to connect…")
                            .font(.inter(13))
                    }
                    Section { CopyField(label: "Your Kore link", text: link, button: "Copy link", id: "copy-sheet-link") }
                } else {
                    Section {
                        Text("Connect this iPhone to Kore Cloud first, in Settings, Sync. Every agent reaches your notes through it, even with your Mac off.")
                            .font(.inter(15)).foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                }
            }
            .listRowSeparator(.hidden)
            .font(.inter(15))
            .koreList()
            .navigationTitle("Connect \(agent.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }.accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.large])
        .task {
            while !Task.isCancelled {
                if cloud.connected, let agents = try? await cloud.agents() { connected = agents.contains(where: agent.serves) }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var keyStep: Step {
        if let deviceKey {
            return Step(text: "Kore opens a page: choose what \(agent.name) may do and paste your key.", label: "Copy key", action: .copy(deviceKey))
        }
        return Step(text: "Kore opens a page: approve it from Kore on your Mac, which holds your key.", label: "", action: .none)
    }

    private func steps(_ link: String) -> [Step] {
        switch agent.addBy {
        case let .install(url, howTo):
            return [Step(text: howTo, label: "Open \(agent.name)", action: .open(url(link))), keyStep]
        case let .connector(url, howTo):
            return [Step(text: "Copy your Kore link.", label: "Copy link", action: .copy(link)),
                    Step(text: howTo, label: "Open \(agent.name)", action: .open(url)), keyStep]
        case .message:
            return [Step(text: "Copy this message and send it to \(agent.name).", label: "Copy message", action: .copy(AgentsPage.setupMessage(link))), keyStep]
        case let .mac(lines):
            return lines.map { line in Step(text: line.text, label: line.label, action: line.value.map { .copy($0(link)) } ?? .none) } + [keyStep]
        case .other:
            // Tauri's OtherAppSteps; the JSON-with-header config needs the owner
            // key, which a paired iPhone never holds, so it is not offered here.
            let key = deviceKey.map { Step(text: "If it opens a Kore page, paste your key there and approve.", label: "Copy key", action: .copy($0)) } ?? keyStep
            return [Step(text: "Where the app asks for a server URL, paste your link.", label: "Copy link", action: .copy(link)), key]
        }
    }

    private func stepRow(_ number: Int, _ step: Step) -> some View {
        HStack(alignment: .top, spacing: Tokens.space3) {
            Text("\(number)")
                .font(.inter(13, .semibold)).monospacedDigit()
                .foregroundStyle(Color(token: Tokens.accentSoftText))
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color(token: Tokens.accentSoft)))
            VStack(alignment: .leading, spacing: Tokens.space2) {
                Text(step.text).font(.inter(15)).foregroundStyle(Color(token: Tokens.text)).fixedSize(horizontal: false, vertical: true)
                switch step.action {
                case let .copy(text): CopyPill(label: step.label, text: text)
                case let .open(url): OpenPill(label: step.label, url: url)
                case .none: EmptyView()
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Tokens.space2)
    }
}

/// A pill that opens an app's page.
private struct OpenPill: View {
    let label: String
    let url: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { if let target = URL(string: url) { openURL(target) } } label: {
            HStack(spacing: Tokens.space1) {
                Text(label).font(.inter(13, .semibold))
                KoreIcon(name: "ExternalLink", size: 14)
            }
            .foregroundStyle(Color(token: Tokens.textOnAccent))
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: 36)
            .background(Capsule().fill(Color(token: Tokens.accentFill)))
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityIdentifier("step-open")
    }
}

/// A pill that copies, and says so for a moment.
private struct CopyPill: View {
    let label: String
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            copied = true
            Haptics.selection()
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        } label: {
            HStack(spacing: Tokens.space1) {
                KoreIcon(name: copied ? "Check" : "Copy", size: 14)
                Text(copied ? "Copied" : label).font(.inter(13, .semibold))
            }
            .foregroundStyle(Color(token: Tokens.accentSoftText))
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: 36)
            .background(Capsule().fill(Color(token: Tokens.accentSoft)))
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityIdentifier("step-copy")
    }
}

/// A line to copy: its label, the text in monospace, and a Copy pill.
private struct CopyField: View {
    let label: String
    let text: String
    var copies: String?
    let button: String
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space1) {
            Text(label).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
            HStack(spacing: Tokens.space3) {
                Text(text)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Tokens.space2)
                CopyPill(label: button, text: copies ?? text).accessibilityIdentifier(id)
            }
        }
        .padding(.vertical, Tokens.space1)
    }
}

/// An agent's real logo in a round tile (`AgentMark`, agent-destinations.tsx):
/// the brand's own mark in the ink, never an initial.
struct AgentMark: View {
    let asset: String
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            Circle().fill(Color(token: Tokens.surfaceActive))
            Image(asset)
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.5, height: size * 0.5)
                .foregroundStyle(Color(token: Tokens.text))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The logo for the agent slugs the kit signs its runs with
/// (`agentBrandPath` in memory-episodes.tsx): Claude, OpenAI, Grok, Gemini,
/// Cursor, the Kore mark for Kore's own chat, and a robot for anything else.
struct AgentTile: View {
    let agent: String
    var size: CGFloat = 36
    @Environment(\.colorScheme) private var scheme

    private var mark: String? {
        if agent.hasPrefix("claude") { return "MarkClaude" }
        if agent == "codex" || agent.hasPrefix("chatgpt") || agent.hasPrefix("openai") { return "MarkOpenAI" }
        if agent.hasPrefix("grok") { return "MarkGrok" }
        if agent.hasPrefix("gemini") { return "MarkGemini" }
        if agent.hasPrefix("cursor") { return "MarkCursor" }
        return nil
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(Color(token: Tokens.surfaceActive))
            if agent.hasPrefix("kore") {
                // The mark is light on dark: it inverts on a light page.
                Image("MarkKore").resizable().scaledToFit().frame(width: size * 0.42, height: size * 0.42)
                    .inverted(if: scheme == .light)
            } else if let mark {
                Image(mark).resizable().scaledToFit().frame(width: size * 0.5, height: size * 0.5)
                    .foregroundStyle(Color(token: Tokens.text))
            } else {
                KoreIcon(name: "Bot", size: size * 0.5).foregroundStyle(Color(token: Tokens.textSecondary))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private extension View {
    @ViewBuilder func inverted(if on: Bool) -> some View {
        if on { colorInvert() } else { self }
    }
}

