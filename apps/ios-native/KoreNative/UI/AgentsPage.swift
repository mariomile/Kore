import SwiftUI

/// Settings, Other AIs (mobile/settings-agents-group.tsx and the Memory group
/// of mobile/screens/settings.tsx): your Kore link on top, the agents that
/// have Kore through Kore Cloud, and what they know about you. Agents are
/// added from the Mac, which holds Kore Cloud's owner key, so the rows carry
/// no Add button here.
struct AgentsPage: View {
    /// One row of the "Add Kore to" list (`CLOUD_AGENTS`, `MAC_AGENTS`).
    private struct Destination: Identifiable {
        let name: String
        let detail: String
        /// A brand mark; nil wears the generic plug.
        let mark: String?
        /// The sites it signs in from, and the name pattern for older grants.
        var hosts: [String] = []
        var matches: String?
        var id: String { name }

        func serves(_ agent: CloudAgent) -> Bool {
            if let host = agent.host { return hosts.contains { host == $0 || host.hasSuffix(".\($0)") } }
            return matches.map { agent.name.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil } ?? false
        }
    }

    private static let cloudAgents = [
        Destination(name: "Claude", detail: "Web, desktop and iPhone", mark: "MarkClaude", hosts: ["claude.ai", "claude.com"], matches: "claude"),
        Destination(name: "ChatGPT", detail: "Web and app", mark: "MarkOpenAI", hosts: ["chatgpt.com", "openai.com"], matches: "chatgpt|openai"),
        Destination(name: "Grok", detail: "Web and app", mark: "MarkGrok", hosts: ["grok.com", "x.ai"], matches: "grok|xai"),
        Destination(name: "Instinct", detail: "WhatsApp and iMessage", mark: nil, hosts: ["instinct.com", "instinct.co"], matches: "instinct"),
    ]
    private static let macAgents = [
        Destination(name: "Claude Code", detail: "On your Mac", mark: "MarkClaude"),
        Destination(name: "Cursor", detail: "On your Mac", mark: "MarkCursor"),
        Destination(name: "Codex", detail: "On your Mac", mark: "MarkOpenAI"),
    ]

    @Environment(KoreCloudSync.self) private var cloud
    @Environment(VaultStore.self) private var store
    @Environment(\.closeSettings) private var close
    @State private var connectedAgents: [CloudAgent]?
    @State private var copied = false

    var body: some View {
        List {
            PageIntro(page: .agents)
            koreLink
            Section {
                ForEach(Self.cloudAgents) { agent in row(agent, connected: connectedAgents?.contains(where: agent.serves) == true) }
                ForEach(Self.macAgents) { row($0, connected: false) }
            } header: { SectionTitle(text: "Add Kore to") } footer: {
                Text("Add them from Kore on your Mac, which holds your key. Claude on your iPhone then has your notes too.").font(.inter(13))
            }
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
        .navigationTitle("Other AIs")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: cloud.connected) { connectedAgents = cloud.connected ? try? await cloud.agents() : nil }
    }

    // MARK: Kore link

    /// The one link every agent adds (`AgentsKoreLink`). The owner key lives on
    /// the Mac that set Kore Cloud up, so a paired iPhone shows the link only.
    @ViewBuilder private var koreLink: some View {
        Section {
            HStack(spacing: Tokens.space3) {
                ZStack {
                    Circle().fill(Color(token: Tokens.accentSoft))
                    KoreIcon(name: "Cloud", size: 20).foregroundStyle(Color(token: Tokens.accentSoftText))
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your Kore link").font(.inter(15, .semibold)).foregroundStyle(Color(token: Tokens.text))
                    Text(cloud.connected ? "Always on, even when your Mac is off" : "Comes with Kore Cloud, free in your own Cloudflare account")
                        .font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 56)
            if let url = cloud.connectorURL {
                HStack(spacing: Tokens.space3) {
                    Text("Link").font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                    Text(url)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: Tokens.space2)
                    Button {
                        UIPasteboard.general.string = url
                        copied = true
                        Haptics.selection()
                        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                    } label: {
                        HStack(spacing: Tokens.space1) {
                            KoreIcon(name: copied ? "Check" : "Copy", size: 16)
                            Text(copied ? "Copied" : "Copy link").font(.inter(13, .medium))
                        }
                        .foregroundStyle(Color(token: Tokens.textOnAccent))
                        .padding(.horizontal, Tokens.space3)
                        .frame(minHeight: 36)
                        .background(Capsule().fill(Color(token: Tokens.accentFill)))
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityIdentifier("copy-kore-link")
                }
                .frame(minHeight: 44)
                Text("Paste the link in any app that supports MCP. Its sign-in asks for your key, which is in Kore on your Mac.")
                    .font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
            } else {
                Text("Set up Kore Cloud from Kore on your Mac.")
                    .font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
            }
        }
        .listRowSeparator(.hidden)
    }

    // MARK: Rows

    private func row(_ agent: Destination, connected: Bool) -> some View {
        HStack(spacing: Tokens.space3) {
            if let mark = agent.mark {
                AgentMark(asset: mark, size: 36)
            } else {
                ZStack {
                    Circle().fill(Color(token: Tokens.surfaceActive))
                    KoreIcon(name: "Plug", size: 18).foregroundStyle(Color(token: Tokens.text))
                }
                .frame(width: 36, height: 36)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.name).font(.inter(15, .medium)).foregroundStyle(Color(token: Tokens.text))
                Text(agent.detail).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
            }
            Spacer(minLength: Tokens.space2)
            if connected {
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
        .frame(minHeight: 56, alignment: .leading)
        .accessibilityElement(children: .combine)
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
