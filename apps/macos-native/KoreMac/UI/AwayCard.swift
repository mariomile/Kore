import AppKit
import SwiftUI

/// "While you were away" over today's daily (Tauri's agent-ink/away-card.tsx,
/// the iPhone's AwayCard): what agents did since you last wrote, one
/// sentence per agent, then See changes (Activity), Keep (the ink goes) and
/// Undo (one agent's work, a pick when several worked). Nothing when no
/// agent worked since.
struct MacAwayCard: View {
    @State private var ink = AgentInk.shared
    @State private var undoing = false
    @Environment(MacSession.self) private var session

    var body: some View {
        let away = ink.away
        if !away.isEmpty {
            let agents = AgentInk.byAgent(away)
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                HStack(spacing: MacTokens.space2) {
                    HStack(spacing: -4) {
                        ForEach(agents.map { $0.agent }, id: \.self) { MemoryAgentTile(agent: $0.lowercased(), size: 18) }
                    }
                    Text("While you were away · since \(Self.since(away))")
                        .font(MacTokens.meta)
                        .foregroundStyle(MacTokens.textMuted)
                        .lineLimit(1)
                }
                Text(ink.awaySummary.joined(separator: " "))
                    .font(MacTokens.row)
                    .foregroundStyle(MacTokens.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("away.summary")
                HStack(spacing: 6) {
                    SettingsButton(title: "See changes", icon: "History") { session.go(.activity) }
                    SettingsButton(title: "Keep", icon: "CheckCircle") {
                        withAnimation(MacTokens.snappy) { ink.keep(away.map(\.id)) }
                    }
                    SettingsButton(title: "Undo", icon: "Undo") {
                        if agents.count == 1 { session.undo(agents[0].runs) } else { undoing = true }
                    }
                    .popover(isPresented: $undoing, arrowEdge: .bottom) {
                        ChoicePicker(prompt: "Undo whose changes?", empty: "No agent.", rows: { query in
                            agents.filter { query.isEmpty || $0.agent.localizedStandardContains(query) }.map { entry in
                                PickerChoice(id: entry.agent, title: entry.agent, face: .icon("Undo"),
                                             trailing: "\(entry.runs.count) run\(entry.runs.count == 1 ? "" : "s")") { session.undo(entry.runs) }
                            }
                        }, close: { undoing = false }, width: 240)
                    }
                }
                .padding(.top, MacTokens.space1)
            }
            .padding(MacTokens.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MacTokens.radius2xl, style: .continuous).fill(MacTokens.surfaceHover))
            .padding(.bottom, MacTokens.space5)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("away.card")
            .transition(.opacity)
        }
    }

    /// "9:41", or "yesterday 9:41" for a run that started before today.
    static func since(_ runs: [AgentRun]) -> String {
        let start = Date(timeIntervalSince1970: Double(runs.map(\.startMs).min() ?? 0) / 1000)
        let time = DatePrefs.time(start)
        return Calendar.current.isDateInToday(start) ? time : "yesterday \(time)"
    }
}
