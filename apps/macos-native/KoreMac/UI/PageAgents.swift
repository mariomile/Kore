import SwiftUI

/// "Agents" in the page's ••• (Tauri's agents-section.tsx): which agents
/// worked on the page this week, when, and the reason they gave. A note has a
/// row per run, a folder one per agent. Nothing when none did.
struct PageAgents: View {
    let page: Page
    @State private var ink = AgentInk.shared

    enum Page: Equatable { case note(String), folder(String) }

    var body: some View {
        let rows = Row.rows(on: page, ink: ink)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                Text(title)
                    .font(MacTokens.font(MacTokens.textXs, .medium))
                    .foregroundStyle(MacTokens.textMuted)
                ForEach(rows) { AgentWorkRow(row: $0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MacTokens.space2)
            .padding(.top, MacTokens.space3)
            .padding(.bottom, MacTokens.space1)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("page.agents")
        }
    }

    private var title: String {
        switch page {
        case .note: "Agents"
        case .folder: "Agents in this folder"
        }
    }

    struct Row: Identifiable, Equatable {
        let id: String
        let agent: String
        let action: String
        let end: Date
        /// The last notes it touched, on a folder.
        var notes: String?
        let why: String?

        /// The newest three; older runs are in the version history.
        @MainActor static func rows(on page: Page, ink: AgentInk) -> [Row] {
            let rows = switch page {
            case .note(let path): note(path, ink.touches(of: path))
            case .folder(let folder): Self.folder(folder + "/", ink.touches { $0.hasPrefix(folder + "/") })
            }
            return Array(rows.prefix(3))
        }

        private static func note(_ path: String, _ runs: [AgentRun]) -> [Row] {
            runs.map { run in
                Row(id: run.id, agent: run.agent, action: run.kind(of: path) == .added ? "created this note" : "edited it",
                    end: ended(run), why: run.reason { $0 == path })
            }
        }

        /// One agent's runs together, its newest first.
        private static func folder(_ prefix: String, _ runs: [AgentRun]) -> [Row] {
            AgentInk.byAgent(runs).map { agent, runs in
                var notes: [String] = []
                for run in runs {
                    for path in run.writes.reversed().map(\.path) where path.hasPrefix(prefix) && run.kind(of: path) != .deleted && !notes.contains(path) {
                        notes.append(path)
                    }
                }
                let names = notes.prefix(2).map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
                return Row(id: agent, agent: agent, action: "worked on \(notes.count) note\(notes.count == 1 ? "" : "s")",
                           end: ended(runs[0]), notes: names.joined(separator: ", "), why: runs[0].reason(where: notes.contains))
            }
        }

        private static func ended(_ run: AgentRun) -> Date { Date(timeIntervalSince1970: Double(run.endMs) / 1000) }
    }
}

private struct AgentWorkRow: View {
    let row: PageAgents.Row

    var body: some View {
        HStack(alignment: .top, spacing: MacTokens.space2) {
            AgentAvatar(agent: row.agent, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                (Text(row.agent).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text)
                    + Text(" " + row.action).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary))
                Text([RelativeDay.recency(row.end), row.notes].compactMap { $0 }.joined(separator: " · "))
                    .font(MacTokens.font(MacTokens.text2xs))
                    .foregroundStyle(MacTokens.textMuted)
                    .lineLimit(1)
                if let why = row.why {
                    Text("Why: \(why)")
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("page.agents.row")
    }
}
