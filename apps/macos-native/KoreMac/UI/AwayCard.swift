import AppKit
import SwiftUI

/// "While you were away" over today's daily (Tauri's agent-ink/away-card.tsx,
/// the iPhone's AwayCard): what agents did since you last wrote, one
/// sentence per agent, on one line with See changes (Activity) first, then
/// Keep (the ink goes) and Undo (one agent's work, a pick when several
/// worked). In a narrow pane the buttons go under the words. Nothing when
/// no agent worked since.
struct MacAwayCard: View {
    @State private var ink = AgentInk.shared
    @State private var undoing = false
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        let away = ink.away
        if !away.isEmpty {
            let agents = Self.byAgent(away)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: MacTokens.space3) {
                    words(away, agents)
                    Spacer(minLength: 0)
                    actions(away, agents)
                }
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    words(away, agents)
                    actions(away, agents)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, MacTokens.space3)
            .padding(.leading, MacTokens.space4)
            .padding(.trailing, MacTokens.space3)
            .background(RoundedRectangle(cornerRadius: MacTokens.radius2xl, style: .continuous).fill(MacTokens.surfaceHover))
            .padding(.bottom, MacTokens.space5)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("away.card")
            .transition(.opacity)
        }
    }

    private func words(_ away: [AgentRun], _ agents: [(agent: String, runs: [AgentRun])]) -> some View {
        HStack(spacing: MacTokens.space2) {
            HStack(spacing: -MacTokens.space1) {
                ForEach(agents.map { $0.agent }, id: \.self) { MemoryAgentTile(agent: $0.lowercased(), size: 24, disc: true).accessibilityLabel($0) }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(AgentInk.summary(away).joined(separator: " "))
                    .font(MacTokens.row)
                    .foregroundStyle(MacTokens.text)
                    .accessibilityIdentifier("away.summary")
                Text("Since \(Self.since(away)), while you were away")
                    .font(MacTokens.meta)
                    .foregroundStyle(MacTokens.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func actions(_ away: [AgentRun], _ agents: [(agent: String, runs: [AgentRun])]) -> some View {
        HStack(spacing: 2) {
            SettingsButton(title: "See changes") { session.go(.activity) }
                .padding(.trailing, 2)
            SettingsButton(title: "Keep", kind: .quiet) { withAnimation(MacTokens.snappy) { ink.keep(away.map(\.id)) } }
            SettingsButton(title: "Undo", kind: .quiet) {
                if agents.count == 1 { undo(agents[0]) } else { undoing = true }
            }
            .popover(isPresented: $undoing, arrowEdge: .bottom) {
                ChoicePicker(prompt: "Undo whose changes?", empty: "No agent.", rows: { query in
                    agents.filter { query.isEmpty || $0.agent.localizedStandardContains(query) }.map { entry in
                        PickerChoice(id: entry.agent, title: entry.agent, face: .icon("Undo"),
                                     trailing: "\(entry.runs.count) run\(entry.runs.count == 1 ? "" : "s")") { undo(entry) }
                    }
                }, close: { undoing = false }, width: 240)
            }
        }
    }

    /// Tauri's UndoSittingDialog: asks first, then puts each note back as
    /// it was before the agent, keeping what was written since.
    private func undo(_ entry: (agent: String, runs: [AgentRun])) {
        let notes = Set(entry.runs.flatMap(\.paths)).count
        let one = notes == 1
        session.show(ConfirmDialog(title: "Undo \(entry.agent)’s changes?",
                                   message: "\(one ? "1 note goes" : "\(notes) notes go") back to how \(one ? "it was" : "they were") before \(entry.agent) worked. What you wrote since stays.",
                                   ok: "Undo changes") { putBack(entry) })
    }

    private func putBack(_ entry: (agent: String, runs: [AgentRun])) {
        let vault = store.vault
        Task {
            // Saves under way land first, so the undo sees them.
            for path in Set(entry.runs.flatMap(\.paths)) { _ = await NoteWrites.shared.settled(vault.url(for: path)) }
            let result = ink.undo(entry.runs, in: vault)
            for path in result.changed {
                if Vault.present(vault.url(for: path)) { store.noteChangedOnDisk(path) } else { store.noteRemovedOnDisk(path) }
            }
            session.apply(await store.gone(among: result.changed.map { Departure(path: $0) }))
            session.notify(result.words, failed: !result.left.isEmpty)
        }
    }

    /// The runs per agent, in the order agents last worked.
    static func byAgent(_ away: [AgentRun]) -> [(agent: String, runs: [AgentRun])] {
        var order: [String] = []
        var runs: [String: [AgentRun]] = [:]
        for run in away {
            if runs[run.agent] == nil { order.append(run.agent) }
            runs[run.agent, default: []].append(run)
        }
        return order.map { ($0, runs[$0] ?? []) }
    }

    /// "7:55am", or "yesterday 7:55am" for a run that started before today.
    static func since(_ runs: [AgentRun]) -> String {
        let start = Date(timeIntervalSince1970: Double(runs.map(\.startMs).min() ?? 0) / 1000)
        let time = DatePrefs.time(start)
        return Calendar.current.isDateInToday(start) ? time : "yesterday \(time)"
    }
}
