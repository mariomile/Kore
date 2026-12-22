import Accessibility
import SwiftUI

/// Agents at work in the vault, a capsule each (Tauri's
/// agent-presence-capsule.tsx): the avatar, one sentence that changes as the
/// agent moves from note to note and opens the note it is about, and, once it
/// stops, Undo for everything it wrote. On the strip at the tabs' end, or
/// under the sidebar's search when the tabs live there.
struct AgentCapsules: View {
    var inSidebar = false
    @Environment(MacSession.self) private var session

    var body: some View {
        let agents = session.agents.picture
        let layout = inSidebar ? AnyLayout(VStackLayout(alignment: .leading, spacing: MacTokens.space1)) : AnyLayout(HStackLayout(spacing: MacTokens.space2))
        layout {
            ForEach(agents) { agent in
                AgentCapsule(agent: agent)
                    .transition(MacTokens.reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .padding(.top, inSidebar && !agents.isEmpty ? MacTokens.space2 : 0)
        .animation(MacTokens.arrive, value: agents.map(\.id))
    }
}

private struct AgentCapsule: View {
    let agent: AgentPresence
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    /// The sentence's room (Tauri's max-w-72).
    private static let lineWidth: CGFloat = 288

    var body: some View {
        let line = agent.line(daily: store.daily)
        HStack(spacing: MacTokens.space2) {
            AgentAvatar(agent: agent.agent, working: agent.isWorking)
            Button {
                if let path = agent.target { session.agents.open(path) }
            } label: {
                WidthCap(width: Self.lineWidth) {
                    ZStack(alignment: .leading) { sentence(line) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .accessibilityLabel("\(agent.agent) \(line)")
            .accessibilityIdentifier("agent.capsule")
            if agent.canUndo {
                AgentUndoButton(what: "what \(agent.agent) wrote", id: "agent.capsule.undo") {
                    session.agents.undo(agent.writes, of: agent.agent)
                }
                .transition(.opacity)
            }
        }
        .padding(.leading, MacTokens.space1)
        .padding(.trailing, agent.canUndo ? MacTokens.space1 : 10)
        .frame(height: 28)
        .background {
            Capsule().fill(MacTokens.surface)
                .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                .overlay { Capsule().strokeBorder(MacTokens.border) }
                .allowsHitTesting(false)
        }
        .animation(MacTokens.smooth, value: line)
        .animation(MacTokens.smooth, value: agent.canUndo)
        // It changes with no input behind it: the pace is held for its
        // spring, and VoiceOver hears the new sentence.
        .onChange(of: line, initial: true) {
            FrameMeter.shared.hold(for: FrameMeter.afterInput)
            AccessibilityNotification.Announcement("\(agent.agent) \(line)").post()
        }
    }

    /// Each new sentence rises in place of the last.
    private func sentence(_ line: String) -> some View {
        (Text(agent.agent).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text)
            + Text(" " + line).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary))
            .lineLimit(1)
            .truncationMode(.tail)
            .id(line)
            .transition(MacTokens.reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 5)), removal: .opacity))
    }
}

/// Takes back what an agent wrote, from its capsule or its mark in a note.
struct AgentUndoButton: View {
    let what: String
    let id: String
    let undo: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: undo) {
            Text("Undo")
                .font(MacTokens.font(MacTokens.textXs, .medium))
                .foregroundStyle(MacTokens.text)
                .padding(.horizontal, MacTokens.space2)
                .frame(height: 20)
                .background(Capsule().fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover).toneFade(hovering))
                .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .accessibilityLabel("Undo \(what)")
        .accessibilityIdentifier(id)
    }
}

/// Its content at its own width, never past `width`: a `maxWidth` frame would
/// take all of it even for a short sentence.
private struct WidthCap: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: min(proposal.width ?? width, width), height: proposal.height)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
