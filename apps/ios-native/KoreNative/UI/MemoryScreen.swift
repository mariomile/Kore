import SwiftUI

/// Closes the Settings sheet. A row in Memory opens the file it came from in
/// the app, which lives behind the sheet.
extension EnvironmentValues {
    @Entry var closeSettings: () -> Void = {}
}

/// Memory (mobile/screens/memory.tsx), pushed from Settings, Agents:
/// Episodes (the sessions agents wrote, or the runs add up to, and one
/// session's detail with the lines it changed) and Overview (NOW, open loops,
/// decisions, recent memory writes), read from the vault's own kit files.
/// Undo runs the kit's Node script, which only the Mac has, so the phone
/// shows episodes and leaves undoing them to the Mac.
struct MemoryScreen: View {
    private enum Phase {
        case loading
        case unset
        case ready(CyberBrainConfig, MemoryOverview)
    }

    private enum View_: Hashable { case episodes, overview }

    @Environment(VaultStore.self) private var store
    @State private var phase = Phase.loading
    @State private var view: View_?

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unset:
                MemoryEmpty(title: "Memory isn’t set up in this vault",
                            detail: "What your agents do and learn shows here once the vault’s AGENTS.md sets up a memory contract.")
            case let .ready(config, overview):
                content(config, overview)
            }
        }
        .background(Color(token: Tokens.surfaceApp))
        .navigationTitle("Memory")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: store.revision) { await load() }
    }

    private func load() async {
        let root = store.vault.root
        let result = await Task.detached(priority: .userInitiated) { () -> (CyberBrainConfig, MemoryOverview)? in
            guard let config = MemoryStore.config(root: root) else { return nil }
            return (config, MemoryStore.overview(root: root, config: config))
        }.value
        phase = result.map { .ready($0.0, $0.1) } ?? .unset
    }

    /// Memory opens on Episodes once there is one, else on the Overview.
    private func shown(_ overview: MemoryOverview) -> View_ {
        view ?? (overview.episodes.isEmpty ? .overview : .episodes)
    }

    @ViewBuilder private func content(_ config: CyberBrainConfig, _ overview: MemoryOverview) -> some View {
        let current = shown(overview)
        List {
            Section {
                Picker("Memory views", selection: Binding(get: { current }, set: { view = $0 })) {
                    Text("Episodes \(overview.episodes.count)").tag(View_.episodes)
                    Text("Overview").tag(View_.overview)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: Tokens.space1, leading: 0, bottom: Tokens.space1, trailing: 0))
            }
            .listRowSeparator(.hidden)
            if current == .overview {
                MemoryOverviewSections(data: overview)
            } else if overview.episodes.isEmpty {
                Section {
                    MemoryEmpty(
                        title: "No episodes yet",
                        detail: config.writesEpisodes
                            ? "Each agent writes one at the end of a working session: what it did, what it learned, and every line it changed."
                            : "This vault runs cyber-brain \(config.version). Agents write one episode per working session from 0.3: update the vault’s kit to start.")
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            } else {
                EpisodeList(episodes: overview.episodes, config: config)
            }
        }
        .font(.inter(15))
        .koreList()
    }
}

private struct MemoryEmpty: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: Tokens.space3) {
            KoreIcon(name: "Bot", size: 32).foregroundStyle(Color(token: Tokens.textMuted))
            Text(title).font(.inter(17, .semibold)).foregroundStyle(Color(token: Tokens.text)).multilineTextAlignment(.center)
            Text(detail).font(.inter(15)).foregroundStyle(Color(token: Tokens.textSecondary)).multilineTextAlignment(.center)
        }
        .padding(.horizontal, Tokens.space6)
        .padding(.vertical, Tokens.space6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Opening a file

/// A row that opens the vault file it came from, in the app.
private struct FileButton<Label: View>: View {
    let path: String
    @ViewBuilder let label: () -> Label
    @Environment(\.closeSettings) private var close

    var body: some View {
        Button {
            IntentInbox.shared.openPath = path
            close()
        } label: { label().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the note")
    }
}

// MARK: - Overview

private struct MemoryOverviewSections: View {
    let data: MemoryOverview

    var body: some View {
        nowSection
        if !data.transit.isEmpty { transitSection }
        loopsSection
        decisionsSection
        if !data.exclusions.isEmpty { exclusionsSection }
        runsSection
    }

    private func muted(_ text: String) -> some View {
        Text(text).font(.inter(15)).foregroundStyle(Color(token: Tokens.textMuted)).frame(minHeight: 44, alignment: .leading)
    }

    private func meta(_ text: String) -> some View {
        Text(text).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
    }

    @ViewBuilder private var nowSection: some View {
        Section {
            if let now = data.now {
                FileButton(path: now.path) {
                    Text(now.body).font(.inter(15)).foregroundStyle(Color(token: Tokens.text)).lineLimit(6)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            } else { muted("NOW.md is empty.") }
        } header: { SectionTitle(text: "Now") }
            .listRowSeparator(.hidden)
    }

    private var transitSection: some View {
        Section {
            ForEach(Array(data.transit.prefix(20).enumerated()), id: \.offset) { _, entry in
                FileButton(path: entry.path) {
                    HStack(alignment: .top, spacing: Tokens.space3) {
                        Text(entry.kind).font(.inter(12, .medium)).foregroundStyle(Color(token: Tokens.textSecondary))
                            .padding(.horizontal, Tokens.space2).frame(height: 22)
                            .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.text).font(.inter(15)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                            meta(entry.agent + (entry.target != "?" ? " → \(entry.target)" : ""))
                        }
                        Spacer(minLength: Tokens.space2)
                        meta(entry.since ?? "")
                    }
                    .frame(minHeight: 44)
                }
            }
        } header: { SectionTitle(text: "In transit (\(data.transit.count))") }
            .listRowSeparator(.hidden)
    }

    private var loopsSection: some View {
        Section {
            if data.openLoops.isEmpty { muted("No open loops.") }
            ForEach(data.openLoops, id: \.id) { loop in
                FileButton(path: data.loopsPath) {
                    HStack(alignment: .top, spacing: Tokens.space3) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(loop.title).font(.inter(15)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                            if let state = loop.state, state != "open" { meta(state) }
                        }
                        Spacer(minLength: Tokens.space2)
                        meta((loop.status == "waiting-user" ? "waiting on you · " : "")
                             + (loop.owner.map { $0 != "user" ? "\($0) · " : "" } ?? "")
                             + (loop.resurface ?? loop.opened ?? ""))
                    }
                    .frame(minHeight: 44)
                }
            }
        } header: { SectionTitle(text: "Open loops (\(data.openLoops.count))") } footer: {
            if data.closedLoops > 0 { Text("\(data.closedLoops) closed, not archived yet").font(.inter(13)) }
        }
        .listRowSeparator(.hidden)
    }

    private var decisionsSection: some View {
        Section {
            if data.decisions.isEmpty { muted("No decisions recorded.") }
            ForEach(data.decisions.prefix(20), id: \.path) { decision in
                FileButton(path: decision.path) {
                    HStack(alignment: .top, spacing: Tokens.space3) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(decision.title).font(.inter(15)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                            if !decision.description.isEmpty { meta(decision.description) }
                        }
                        Spacer(minLength: Tokens.space2)
                        meta(decision.date ?? "")
                    }
                    .frame(minHeight: 44)
                }
            }
        } header: { SectionTitle(text: "Decisions (\(data.decisions.count))") }
            .listRowSeparator(.hidden)
    }

    private var exclusionsSection: some View {
        Section {
            ForEach(data.exclusions, id: \.topic) { exclusion in
                FileButton(path: data.exclusionsPath) {
                    HStack(alignment: .top, spacing: Tokens.space3) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exclusion.topic).font(.inter(15)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                            if let reason = exclusion.reason { meta(reason) }
                        }
                        Spacer(minLength: Tokens.space2)
                        meta(exclusion.since ?? "")
                    }
                    .frame(minHeight: 44)
                }
            }
        } header: { SectionTitle(text: "Exclusions (\(data.exclusions.count))") }
            .listRowSeparator(.hidden)
    }

    private var runsSection: some View {
        Section {
            if data.runs.isEmpty { muted("No agent has written memory yet.") }
            ForEach(data.runs, id: \.key) { run in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                        (Text(run.agent).font(.inter(13, .medium)).foregroundStyle(Color(token: Tokens.textSecondary))
                         + Text(" \(run.skill)").font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)))
                            .lineLimit(1)
                        Spacer(minLength: Tokens.space2)
                        meta(String(run.at.prefix(16)).replacingOccurrences(of: "T", with: " ") + (run.commit.map { " · \($0.prefix(7))" } ?? ""))
                    }
                    Text(run.summary).font(.inter(15)).foregroundStyle(Color(token: Tokens.text))
                    ForEach(run.writes, id: \.path) { write in
                        FileButton(path: write.path) {
                            HStack(spacing: Tokens.space2) {
                                KoreIcon(name: "Note", size: 18).foregroundStyle(Color(token: Tokens.textMuted))
                                Text(MemoryText.stem(write.path)).font(.inter(15)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }
                .padding(.vertical, Tokens.space1)
            }
        } header: { SectionTitle(text: "Recent memory writes") }
            .listRowSeparator(.hidden)
    }
}

// MARK: - Episodes

enum MemoryFormat {
    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return f
    }()

    static func date(_ episode: MemoryEpisode) -> Date? {
        (episode.started ?? episode.ended).flatMap(MemoryDates.parse)
    }

    /// `Today`, `Yesterday`, else the weekday and short date.
    static func dayLabel(_ date: Date?) -> String {
        guard let date else { return "Earlier" }
        let cal = Calendar.current
        if cal.isDateInToday(date) || date > Date() { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        return dayFormat.string(from: date)
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// `claude-code` reads as `Claude Code`; an unknown slug as words.
    static func agentName(_ agent: String) -> String {
        let known = ["claude-code": "Claude Code", "claude": "Claude", "codex": "Codex", "chatgpt": "ChatGPT", "grok": "Grok",
                     "gemini": "Gemini", "cursor": "Cursor", "kore": "Kore", "kore-chat": "Kore chat"]
        if let name = known[agent] { return name }
        let words = agent.replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

private struct EpisodeList: View {
    let episodes: [MemoryEpisodeEntry]
    let config: CyberBrainConfig

    /// Grouped by day, newest first, each with its agent's logo.
    private var groups: [(label: String, episodes: [MemoryEpisodeEntry])] {
        var out: [(label: String, episodes: [MemoryEpisodeEntry])] = []
        for entry in episodes {
            let label = MemoryFormat.dayLabel(MemoryFormat.date(entry.episode))
            if out.last?.label == label { out[out.count - 1].episodes.append(entry) } else { out.append((label, [entry])) }
        }
        return out
    }

    var body: some View {
        ForEach(groups, id: \.label) { group in
            Section {
                ForEach(group.episodes) { entry in
                    NavigationLink {
                        EpisodeDetail(entry: entry, config: config)
                    } label: {
                        HStack(spacing: Tokens.space3) {
                            AgentTile(agent: entry.agent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title).font(.inter(17)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                                Text(subtitle(entry.episode)).font(.inter(15)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                            }
                        }
                        .frame(minHeight: 64, alignment: .leading)
                    }
                }
            } header: { SectionTitle(text: group.label) }
                .listRowSeparator(.hidden)
        }
    }

    private func subtitle(_ episode: MemoryEpisode) -> String {
        var text = MemoryFormat.agentName(episode.agent)
        if let date = MemoryFormat.date(episode) { text += " · " + MemoryFormat.time(date) }
        if !episode.touched.isEmpty { text += " · " + (episode.touched.count == 1 ? "1 note" : "\(episode.touched.count) notes") }
        return text
    }
}

/// One episode: what the agent did, what it learned, and every line it changed.
private struct EpisodeDetail: View {
    let entry: MemoryEpisodeEntry
    let config: CyberBrainConfig

    private var episode: MemoryEpisode { entry.episode }
    private var changes: [MemoryFileChange] { MemoryParse.fileChanges(entry.writes) }

    private func path(for note: String) -> String? {
        changes.first { MemoryText.stem($0.path) == note }?.path
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(episode.title)
                    .font(.inter(28, .semibold)).foregroundStyle(Color(token: Tokens.text))
                    .tracking(Tokens.trackingSnug * 28)
                    .fixedSize(horizontal: false, vertical: true)
                metaLine.padding(.top, Tokens.space2)
                if entry.recorded == .runs {
                    HStack(spacing: Tokens.space2) {
                        KoreIcon(name: "History", size: 18)
                        let count = episode.runKeys.count
                        Text("Put together from \(count == 1 ? "1 run" : "\(count) runs"): no episode written").font(.inter(13))
                    }
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .padding(.horizontal, Tokens.space3).frame(minHeight: 32)
                    .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                    .padding(.top, Tokens.space3)
                }
                if !episode.summary.isEmpty {
                    Text(episode.summary).font(.inter(17)).lineSpacing(5).foregroundStyle(Color(token: Tokens.text))
                        .padding(.top, Tokens.space4)
                }
                if !episode.learned.isEmpty { learned }
                if !changes.isEmpty { changesView }
                if entry.recorded == .episode {
                    Text("To undo this episode, open Memory in Kore on your Mac.")
                        .font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                        .padding(.top, Tokens.space6)
                }
            }
            .padding(.horizontal, Tokens.space5)
            .padding(.vertical, Tokens.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(token: Tokens.surfaceApp))
        .navigationTitle(episode.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var metaLine: some View {
        var parts: [String] = []
        if let date = MemoryFormat.date(episode) { parts.append("\(MemoryFormat.dayLabel(date)) \(MemoryFormat.time(date))") }
        if let minutes = episode.durationMin, minutes > 0 { parts.append("\(minutes) min") }
        return HStack(spacing: Tokens.space2) {
            AgentTile(agent: episode.agent, size: 22)
            Text(([MemoryFormat.agentName(episode.agent)] + parts).joined(separator: " · "))
        }
        .font(.inter(15)).foregroundStyle(Color(token: Tokens.textMuted))
        .accessibilityElement(children: .combine)
    }

    private var learned: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Text("What it learned").font(.inter(13, .medium)).foregroundStyle(Color(token: Tokens.textMuted))
            VStack(alignment: .leading, spacing: Tokens.space4) {
                ForEach(episode.learned, id: \.text) { fact in
                    VStack(alignment: .leading, spacing: Tokens.space2) {
                        Text(fact.text).font(.inter(17)).foregroundStyle(Color(token: Tokens.text))
                        if let note = fact.note {
                            if let target = path(for: note) { FileButton(path: target) { NoteChip(label: note) } } else { NoteChip(label: note) }
                        } else {
                            Text(fact.queued ? "Waiting for the nightly dream" : "No note yet")
                                .font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                    }
                }
            }
        }
        .padding(.top, Tokens.space6)
    }

    private var changesView: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Text("Changes").font(.inter(13, .medium)).foregroundStyle(Color(token: Tokens.textMuted))
            ForEach(changes, id: \.path) { change in FileChangeCard(change: change) }
        }
        .padding(.top, Tokens.space6)
    }
}

private struct NoteChip: View {
    let label: String

    var body: some View {
        HStack(spacing: Tokens.space2) {
            KoreIcon(name: "Note", size: 18)
            Text(label).font(.inter(13)).lineLimit(1)
        }
        .foregroundStyle(Color(token: Tokens.textSecondary))
        .padding(.horizontal, Tokens.space3)
        .frame(minHeight: 44)
        .background(Capsule().fill(Color(token: Tokens.surfaceHover)).frame(height: 32))
    }
}

/// One file's changed lines as a diff: plus in the success ink, minus struck
/// through in the destructive one.
private struct FileChangeCard: View {
    let change: MemoryFileChange

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space1) {
            HStack(spacing: Tokens.space2) {
                FileButton(path: change.path) {
                    Text(change.path).font(.inter(13, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1).truncationMode(.middle)
                        .frame(minHeight: 44, alignment: .leading)
                }
                Spacer(minLength: 0)
                HStack(spacing: Tokens.space2) {
                    if change.added > 0 { Text("+\(change.added)").foregroundStyle(Color(token: Tokens.success)) }
                    if change.removed > 0 { Text("−\(change.removed)").foregroundStyle(Color(token: Tokens.destructive)) }
                }
                .font(.inter(12, .medium))
            }
            .padding(.horizontal, Tokens.space2)
            ForEach(Array(change.lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: Tokens.space2) {
                    Text(line.added ? "+" : "−").font(.inter(13, .medium))
                        .foregroundStyle(Color(token: line.added ? Tokens.success : Tokens.destructive))
                        .accessibilityLabel(line.added ? "added" : "removed")
                    Text(line.text).font(.inter(13))
                        .foregroundStyle(Color(token: line.added ? Tokens.text : Tokens.textSecondary))
                        .strikethrough(!line.added)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Tokens.space2).padding(.vertical, Tokens.space1)
                .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous)
                    .fill(Color(token: line.added ? Tokens.success : Tokens.destructive).opacity(0.12)))
            }
        }
        .padding(Tokens.space2)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
    }
}
