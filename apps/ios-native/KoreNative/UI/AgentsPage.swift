import SwiftUI

/// Settings, Connect Agents: the apps that can use your notes, the ones you
/// can add, each with one button (AgentSheets.swift), and what your AIs go by.
struct AgentsPage: View {
    var body: some View {
        KorePage {
            AIDirectionHero(intoKore: false).padding(.horizontal, KoreLayout.cardContent)
            AgentsGroup()
            MemoryGroup()
        }
        .koreCollectionTitle("Connect Agents")
    }
}

/// Connected, and Add Kore to (the `agents` search section).
struct AgentsGroup: View {
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(\.scenePhase) private var scenePhase

    private var connected: [ConnectedAgent] { ConnectedAgent.rows(cloud.agents) }

    /// The apps Kore Cloud hasn't let in yet.
    private var others: [AgentDestination] {
        let taken = Set(connected.map(\.id))
        return AgentDestination.known.filter { !taken.contains($0.id) }
    }

    var body: some View {
        Group {
            if let link = cloud.connectorURL {
                if !connected.isEmpty {
                    KoreSection(label: "Connected") {
                        ForEach(connected) { agent in
                            row(agent.name, detail: agent.summary, mark: agent.mark) { ConnectedAgentSheet(agent: agent) }
                        }
                    }
                }
                KoreSection(label: "Add Kore to") {
                    ForEach(others) { agent in
                        row(agent.name, detail: agent.detail, mark: agent.mark) { ConnectAgentSheet(agent: agent, link: link) }
                    }
                    row(AgentDestination.anyOther.name, detail: "Link and key", mark: nil) { AnyOtherAppSheet(link: link) }
                }
            } else {
                KoreSection { needsCloud }
                KoreSection(label: "Add Kore to") {
                    ForEach(AgentDestination.known) { agent in
                        face(agent.name, detail: "Needs Kore Cloud", mark: agent.mark, opens: false)
                    }
                }
                .opacity(0.5)
            }
        }
        .animation(.koreSnappy, value: connected.map(\.id))
        .task(id: [cloud.connected, scenePhase == .active]) {
            if scenePhase == .active { await cloud.watchAgents() }
        }
    }

    private var needsCloud: some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            VStack(alignment: .leading, spacing: Tokens.space1) {
                Text("Turn on Kore Cloud first").font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text))
                Text("Claude, ChatGPT and Grok reach your notes through it. Free, in your own Cloudflare.")
                    .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            NavigationLink { SyncPage() } label: { KorePillLabel(title: "Set up", kind: .primary) }
                .buttonStyle(PressScaleStyle())
                .accessibilityIdentifier("agents-set-up-cloud")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Tokens.rowPadding)
        .padding(.vertical, Tokens.space3)
    }

    private func row(_ name: String, detail: String, mark: String?, @ViewBuilder sheet: @escaping () -> some View) -> some View {
        SheetRow { face(name, detail: detail, mark: mark, opens: true) } sheet: { sheet() }
            .buttonStyle(KorePressStyle())
            .accessibilityIdentifier("agent-\(name)")
    }

    private func face(_ name: String, detail: String, mark: String?, opens: Bool) -> some View {
        KoreRow(leading: AnyView(AgentLogo(mark: mark, size: KoreLayout.glyphSlot)), title: name, subtitle: detail, accessory: opens ? .chevron : .none)
            .padding(.horizontal, Tokens.rowPadding)
    }
}

/// What the agents go by: Rules, About you and Memory (the `memory` search section).
struct MemoryGroup: View {
    @Environment(VaultStore.self) private var store
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(GitHubSync.self) private var github
    @Environment(\.closeSettings) private var close
    @Environment(\.openNote) private var openNote
    @State private var rulesPrivate = false

    var body: some View {
        let memory = KoreRow(glyph: "Notebook", title: "Memory", subtitle: "Facts, open loops and sessions your AIs save on their own.", accessory: .chevron)
        KoreSection(label: "What your AIs go by", footer: "Kept as notes in your vault. Your AIs read them, and you can edit them any time.") {
            KoreButtonRow(row: KoreRow(glyph: "Checklist", title: "Rules", subtitle: AgentRules.summary(isPrivate: rulesPrivate), accessory: .chevron)) { openRules() }
                .accessibilityIdentifier("agent-rules")
            KoreButtonRow(row: KoreRow(glyph: "User", title: "About you", subtitle: "Who you are and how you work. Your AIs keep it current.", accessory: .chevron)) { openAboutYou() }
                .accessibilityIdentifier("about-you")
            if openNote.onTab {
                KoreButtonRow(row: memory) { openNote.route(.memory) }
            } else {
                KoreLinkRow(row: memory) { MemoryScreen() }
            }
        }
        .onAppear { rulesPrivate = AgentRules.isPrivate(in: store.vault) }
    }

    private func openRules() {
        Task {
            let onCloud = await cloud.arriving, onGitHub = await github.arriving
            open("the rules") { try AgentRules.open(in: store.vault, arriving: onCloud || onGitHub) }
        }
    }

    private func openAboutYou() {
        open("About you") { AgentRules.Place(path: try AgentRules.openProfile(in: store.vault)) }
    }

    /// Leaves Settings for the note `place` finds or makes.
    private func open(_ name: String, _ place: () throws -> AgentRules.Place) {
        do {
            let place = try place()
            IntentInbox.shared.anchor = place.heading.map { NoteAnchor(path: place.path, spot: .fragment($0)) }
            IntentInbox.shared.openPath = place.path
            close?()
        } catch {
            Operations.shared.fail("Opening \(name)", error.localizedDescription)
        }
    }
}

struct ConnectedPill: View {
    var body: some View {
        HStack(spacing: Tokens.space1) {
            KoreIcon(name: "Check", size: 14)
            Text("Connected").font(.kore(.meta, .medium))
        }
        .foregroundStyle(Color(token: Tokens.success))
        .padding(.horizontal, Tokens.space2)
        .padding(.vertical, Tokens.space1)
        .background(Capsule().fill(Color(token: Tokens.success).opacity(0.14)))
    }
}

/// An agent's logo, or the generic plug for one Kore has no logo for.
struct AgentLogo: View {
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
            .accessibilityHidden(true)
        }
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

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(Color(token: Tokens.surfaceActive))
            AgentGlyph(agent: agent, size: size * 0.5)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// `AgentTile`'s logo without the tile, `size` points across.
struct AgentGlyph: View {
    let agent: String
    let size: CGFloat
    var ink = Tokens.text
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if let mark = AgentLook.mark(agent) {
                // Kore's mark is light on dark: it inverts on a light page.
                let side = size * (mark == "MarkKore" ? 0.84 : 1)
                Image(mark).resizable().scaledToFit().frame(width: side, height: side)
                    .foregroundStyle(Color(token: ink))
                    .inverted(if: mark == "MarkKore" && scheme == .light)
            } else {
                KoreIcon(name: "Bot", size: size).foregroundStyle(Color(token: Tokens.textSecondary))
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
