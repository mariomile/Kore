import SwiftUI

/// Settings, Agents (mobile/settings-agents-group.tsx and the Memory group of
/// mobile/screens/settings.tsx): the agents that reach the vault through Kore
/// Cloud, with the same words as the Mac's cards, and the way into Memory.
/// Agents are connected from the Mac, which holds Kore Cloud's owner key, so
/// the rows carry no Connect button here.
struct AgentsPage: View {
    /// The agents of `WEB_AGENTS` (components/settings/agent-destinations.tsx).
    private static let agents: [(name: String, detail: String, mark: String)] = [
        ("Claude", "Web, desktop and iPhone", "MarkClaude"),
        ("ChatGPT", "On the web", "MarkOpenAI"),
        ("Grok", "On the web", "MarkGrok"),
    ]

    var body: some View {
        List {
            Section {
                Text("Let Claude, ChatGPT and other agents read and write your notes. Notes marked private never leave your devices.")
                    .font(.inter(15))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: Tokens.space2, bottom: 0, trailing: Tokens.space2))
            }
            .listRowSeparator(.hidden)
            Section {
                ForEach(Self.agents, id: \.name) { agent in
                    HStack(spacing: Tokens.space3) {
                        AgentMark(asset: agent.mark, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(agent.name).font(.inter(15)).foregroundStyle(Color(token: Tokens.text))
                            Text(agent.detail).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                    }
                    .frame(minHeight: 52, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            } header: { SectionTitle(text: "Add Kore to") } footer: {
                Text("Connect them from Kore on your Mac. Claude on your iPhone then has your notes too.").font(.inter(13))
            }
            .listRowSeparator(.hidden)
            Section {
                NavigationLink {
                    MemoryScreen()
                } label: {
                    Text("Memory").font(.inter(15, .medium)).frame(minHeight: 44, alignment: .leading)
                }
            } header: { SectionTitle(text: "Memory") } footer: {
                Text("What agents learn about you, kept as notes in your vault.").font(.inter(13))
            }
            .listRowSeparator(.hidden)
        }
        .font(.inter(15))
        .koreList()
        .navigationTitle("Agents")
        .navigationBarTitleDisplayMode(.inline)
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
