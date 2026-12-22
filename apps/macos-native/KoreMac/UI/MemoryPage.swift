import SwiftUI

/// Memory (components/memory/memory-screen.tsx): what a cyber-brain vault
/// remembers, read from the kit's own files (the shared `MemoryStore`).
/// Episodes (each agent working session, with the lines it changed) beside
/// the selected one's detail; Overview (NOW, in transit, open loops,
/// decisions, exclusions, recent memory writes). Every row opens its file.
struct MemoryPage: View {
    private enum Phase { case loading, unset, ready(CyberBrainConfig, MemoryOverview) }
    private enum Shown: Hashable { case episodes, overview }

    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility
    @State private var loadedRevision: Int?
    @State private var phase = Phase.loading
    @State private var view: Shown?
    @State private var selected: String?
    @State private var prompts: MemoryPromptsRequest?

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unset:
                VStack(spacing: 0) {
                    header(nil, nil)
                    EmptyState(icon: "Bot", title: "Memory isn’t set up in this vault",
                               detail: "What your agents remember, decide and leave open shows here once the vault’s AGENTS.md sets up a memory contract.")
                    Spacer()
                }
            case let .ready(config, overview):
                content(config, overview)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .koreDialog(item: $prompts) { request in
            MemoryPromptsSheet(vaultName: store.vault.root.lastPathComponent, systemPath: systemPath, tab: request.tab)
        }
        .task(id: visibility.front ? store.revision : nil) {
            guard visibility.front, loadedRevision != store.revision else { return }
            let revision = store.revision
            let result = await MemoryStore.load(root: store.vault.root)
            guard !Task.isCancelled, visibility.front, revision == store.revision else { return }
            loadedRevision = revision
            phase = result.map { .ready($0.0, $0.1) } ?? .unset
        }
    }

    private func header(_ config: CyberBrainConfig?, _ overview: MemoryOverview?) -> some View {
        AdaptiveToolbar(title: "Memory") {
            HStack(spacing: MacTokens.space3) {
                HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                    Text("Memory").font(MacTokens.headline).foregroundStyle(MacTokens.text).fixedSize()
                    if let config {
                        ViewThatFits(in: .horizontal) {
                            Text("What your agents did and learned, written as notes in this vault · cyber-brain \(config.version)")
                                .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).lineLimit(1).fixedSize()
                            Color.clear.frame(width: 0, height: 0)
                        }
                    }
                }
                Spacer(minLength: MacTokens.space3)
                if let overview { tabs(overview) }
                if config != nil {
                    headerPill("Import memories") { prompts = MemoryPromptsRequest(tab: .importPrompt) }
                    headerPill("Agent instructions") { prompts = MemoryPromptsRequest(tab: .instructions) }
                }
            }
        }
        .padding(.leading, NotesTable.inset)
        .padding(.trailing, MacTokens.space6)
        .frame(height: 56)
    }

    private func identity(_ config: CyberBrainConfig) -> [MemoryIdentityLink] {
        [MemoryIdentityLink(label: "Open USER.md", path: "\(config.systemPath)/identity/USER.md"),
         MemoryIdentityLink(label: "Open SOUL.md", path: "\(config.systemPath)/identity/SOUL.md")]
            .filter { FileManager.default.fileExists(atPath: store.vault.url(for: $0.path).path) }
    }

    private var systemPath: String {
        if case let .ready(config, _) = phase { return config.systemPath }
        return "System"
    }

    /// A header action, as small as the Episodes | Overview pill beside it.
    private func headerPill(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                .padding(.horizontal, 10).frame(height: 28)
                .background(Capsule().fill(MacTokens.surfaceHover))
                .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .fixedSize()
    }

    private func shown(_ overview: MemoryOverview) -> Shown { view ?? (overview.episodes.isEmpty ? .overview : .episodes) }

    /// Episodes | Overview, a pill of two (MemoryViewTabs).
    private func tabs(_ overview: MemoryOverview) -> some View {
        HStack(spacing: 2) {
            ForEach([Shown.episodes, .overview], id: \.self) { entry in
                let lit = shown(overview) == entry
                Button { view = entry } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(entry == .episodes ? "Episodes" : "Overview").font(MacTokens.secondary)
                        if entry == .episodes {
                            Text("\(overview.episodes.count)").font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted)
                        }
                    }
                    .foregroundStyle(lit ? MacTokens.text : MacTokens.textMuted)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Capsule().fill(lit ? MacTokens.surface : .clear).shadow(color: .black.opacity(lit ? 0.08 : 0), radius: 1, y: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.korePlain)
            }
        }
        .padding(2)
        .background(Capsule().fill(MacTokens.surfaceHover))
        .fixedSize()
    }

    @ViewBuilder private func content(_ config: CyberBrainConfig, _ overview: MemoryOverview) -> some View {
        VStack(spacing: 0) {
            header(config, overview)
            if shown(overview) == .episodes {
                if overview.episodes.isEmpty {
                    EmptyState(icon: "Bot", title: "No episodes yet",
                               detail: config.writesEpisodes
                                   ? "Each agent writes one at the end of a working session: what it did, what it learned, and every line it changed."
                                   : "This vault runs cyber-brain \(config.version). Agents write one episode per session from 0.3: update the vault’s kit to start.")
                    Spacer()
                } else {
                    let entry = overview.episodes.first { $0.path == selected } ?? overview.episodes[0]
                    GeometryReader { geo in
                        // Narrow (a split pane or a small window): the list, and
                        // a picked episode in its place with a way back.
                        let narrow = geo.size.width < 700
                        HStack(alignment: .top, spacing: MacTokens.space6) {
                            if !narrow || selected == nil {
                                ScrollView {
                                    MemoryEpisodeList(episodes: overview.episodes, selected: narrow ? "" : entry.path) { selected = $0 }
                                        .padding(.bottom, MacTokens.space8)
                                }
                                .scrollIndicators(.never)
                                .frame(width: narrow ? nil : min(320, max(240, geo.size.width * 0.32)))
                                .frame(maxWidth: narrow ? 520 : nil, alignment: .leading)
                            }
                            if !narrow || selected != nil {
                                ScrollView {
                                    VStack(alignment: .leading, spacing: MacTokens.space3) {
                                        if narrow {
                                            Button { selected = nil } label: {
                                                HStack(spacing: 4) {
                                                    KoreIcon(name: "ChevronLeft", size: 14)
                                                    Text("Episodes").font(MacTokens.secondary)
                                                }
                                                .foregroundStyle(MacTokens.textSecondary)
                                            }
                                            .buttonStyle(.korePlain)
                                        }
                                        MemoryEpisodeDetail(entry: entry, config: config) { loadedRevision = nil; store.noteChangedOnDisk(entry.path) }.id(entry.path)
                                    }
                                    .padding(.leading, narrow ? MacTokens.space3 : MacTokens.space4)
                                    .padding(.top, MacTokens.space2)
                                    .padding(.bottom, MacTokens.space8)
                                    .frame(maxWidth: 720, alignment: .leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .scrollIndicators(.never)
                            }
                        }
                    }
                    .padding(.leading, NotesTable.inset - MacTokens.space3)
                    .padding(.trailing, MacTokens.space6)
                }
            } else {
                ScrollView {
                    MemoryOverviewSections(data: overview, identity: identity(config))
                        .frame(maxWidth: 720, alignment: .leading)
                        .padding(.leading, NotesTable.inset - 10)
                        .padding(.trailing, MacTokens.space6)
                        .padding(.bottom, MacTokens.space12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// An agent's logo on a soft tile (AgentTile).
struct MemoryAgentTile: View {
    let agent: String
    var size: CGFloat = 32
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(MacTokens.surfaceActive)
            if let mark = MemoryFormat.agentMark(agent) {
                Image(mark).resizable().scaledToFit()
                    .frame(width: size * (mark == "MarkKore" ? 0.42 : 0.5), height: size * (mark == "MarkKore" ? 0.42 : 0.5))
                    .colorInvert(mark == "MarkKore" && scheme == .light)
            } else {
                KoreIcon(name: "Bot", size: size * 0.5).foregroundStyle(MacTokens.textSecondary)
            }
        }
        .frame(width: size, height: size)
    }
}

private extension View {
    @ViewBuilder func colorInvert(_ on: Bool) -> some View {
        if on { colorInvert() } else { self }
    }
}

/// A row that opens the vault file it came from.
private struct MemoryRow<Label: View>: View {
    let path: String
    @ViewBuilder let label: () -> Label
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        Button { session.go(.note(path)) } label: {
            label()
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
    }
}

private struct MemoryEpisodeList: View {
    let episodes: [MemoryEpisodeEntry]
    let selected: String
    let select: (String) -> Void

    private var groups: [(label: String, episodes: [MemoryEpisodeEntry])] {
        var out: [(label: String, episodes: [MemoryEpisodeEntry])] = []
        for entry in episodes {
            let label = MemoryFormat.dayLabel(MemoryFormat.date(entry.episode))
            if out.last?.label == label { out[out.count - 1].episodes.append(entry) } else { out.append((label, [entry])) }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space5) {
            ForEach(groups, id: \.label) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(group.label).font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted)
                        .padding(.horizontal, MacTokens.space3)
                    VStack(spacing: 2) {
                        ForEach(group.episodes) { entry in
                            EpisodeRow(entry: entry, lit: entry.path == selected) { select(entry.path) }
                        }
                    }
                }
            }
        }
    }

    private struct EpisodeRow: View {
        let entry: MemoryEpisodeEntry
        let lit: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: MacTokens.space3) {
                    MemoryAgentTile(agent: entry.agent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                        Text(subtitle).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, MacTokens.space3)
                .frame(minHeight: 56)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                    .fill(lit ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .onHover { hovering = $0 }
        }

        private var subtitle: String {
            var text = MemoryFormat.agentName(entry.episode.agent)
            if let date = MemoryFormat.date(entry.episode) { text += " · " + MemoryFormat.time(date) }
            let touched = entry.episode.touched.count
            if touched > 0 { text += " · " + (touched == 1 ? "1 note" : "\(touched) notes") }
            return text
        }
    }
}

/// One episode: what the agent did, what it learned, every line it changed.
private struct MemoryEpisodeDetail: View {
    let entry: MemoryEpisodeEntry
    let config: CyberBrainConfig
    /// The kit undid it: read the memory again.
    let undone: () -> Void
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var confirming = false
    @State private var busy = false
    /// What the kit answered, kept under the actions until another episode opens.
    @State private var result: (text: String, failed: Bool)?
    private var episode: MemoryEpisode { entry.episode }
    private var changes: [MemoryFileChange] { MemoryParse.fileChanges(entry.writes) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(episode.title).font(MacTokens.font(MacTokens.textXl, .semibold)).foregroundStyle(MacTokens.text)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                MemoryAgentTile(agent: episode.agent, size: 18)
                Text(meta).lineLimit(1)
            }
            .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            .padding(.top, 6)
            HStack(spacing: MacTokens.space2) {
                pill(entry.recorded == .runs ? "Open run log" : "Open note", icon: "ExternalLink") { session.go(.note(source)) }
                if MemoryUndo.canUndo(entry, config) {
                    pill(busy ? "Undoing…" : "Undo", icon: "Undo") { confirming = true }
                        .disabled(busy)
                        .accessibilityIdentifier("memory.undo")
                }
            }
            .padding(.top, MacTokens.space3)
            if let result {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    KoreIcon(name: result.failed ? "AlertTriangle" : "Check", size: 13)
                        .foregroundStyle(result.failed ? MacTokens.destructive : MacTokens.accent)
                    Text(result.text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, MacTokens.space2)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("memory.undo.result")
                .accessibilityValue(result.text)
            }
            if entry.recorded == .runs {
                HStack(spacing: 6) {
                    KoreIcon(name: "History", size: 14)
                    let count = episode.runKeys.count
                    Text("Put together from \(count == 1 ? "1 run" : "\(count) runs"): no episode written")
                }
                .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                .padding(.horizontal, 10).frame(height: 28)
                .background(Capsule().fill(MacTokens.surfaceHover))
                .padding(.top, MacTokens.space3)
            }
            if !episode.summary.isEmpty {
                Text(episode.summary).font(MacTokens.font(15)).lineSpacing(5).foregroundStyle(MacTokens.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, MacTokens.space4)
            }
            if !episode.learned.isEmpty {
                section("What it learned") {
                    VStack(alignment: .leading, spacing: MacTokens.space4) {
                        ForEach(episode.learned, id: \.text) { fact in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(fact.text).font(MacTokens.row).foregroundStyle(MacTokens.text)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let note = fact.note {
                                    NoteChip(label: note, path: changes.first { MemoryText.stem($0.path) == note }?.path)
                                } else {
                                    Text(fact.queued ? "Waiting for the nightly dream" : "No note yet")
                                        .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                                }
                            }
                        }
                    }
                }
            }
            if !changes.isEmpty {
                section("Changes") {
                    VStack(alignment: .leading, spacing: MacTokens.space2) {
                        ForEach(changes, id: \.path) { FileChangeCard(change: $0) }
                    }
                }
            }
        }
        .alert("Undo this episode?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Undo") { Task { await undo() } }
        } message: {
            Text("Kore runs the vault’s memory script (\(MemoryUndo.scriptPath(config))) to take out the lines this episode wrote and put back the ones it replaced. They stay in the archive.")
        }
    }

    /// A session put together from runs has no note: its record is the month's run log.
    private var source: String {
        entry.recorded == .runs ? "\(config.systemPath)/runs/\((episode.started ?? "").prefix(7)).md" : entry.path
    }

    private func pill(_ title: String, icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                KoreIcon(name: icon, size: 13)
                Text(title).font(MacTokens.secondary)
            }
            .foregroundStyle(MacTokens.textSecondary)
            .padding(.horizontal, 10).frame(height: 28)
            .background(Capsule().fill(MacTokens.surfaceHover))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .fixedSize()
    }

    private func undo() async {
        busy = true
        result = nil
        defer { busy = false }
        print("[kore-mac] memory_undo \(entry.path)")
        switch await MemoryUndo.run(entry.path, config: config, root: store.vault.root) {
        case .undone(let kept):
            let text = kept.map { "Episode undone. \($0) line\($0 == 1 ? "" : "s") changed since were left as they are." }
                ?? "Episode undone. Its lines are out of your notes and kept in the archive."
            result = (text, false)
            session.notify(text)
            undone()
        case .failed(let message):
            result = ("Couldn’t undo the episode: \(message)", true)
            session.notify(result!.text, failed: true)
        }
    }

    private var meta: String {
        var parts = [MemoryFormat.agentName(episode.agent)]
        if let date = MemoryFormat.date(episode) { parts.append("\(MemoryFormat.dayLabel(date)) \(MemoryFormat.time(date))") }
        if let minutes = episode.durationMin, minutes > 0 { parts.append("\(minutes) min") }
        return parts.joined(separator: " · ")
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            Text(title).font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted)
            content()
        }
        .padding(.top, 28)
    }
}

private struct NoteChip: View {
    let label: String
    let path: String?
    @Environment(MacSession.self) private var session

    var body: some View {
        Button { if let path { session.go(.note(path)) } } label: {
            HStack(spacing: 6) {
                KoreIcon(name: "Note", size: 14)
                Text(label).font(MacTokens.font(MacTokens.textXs)).lineLimit(1)
            }
            .foregroundStyle(MacTokens.textSecondary)
            .padding(.horizontal, 10).frame(height: 26)
            .background(Capsule().fill(MacTokens.surfaceHover))
        }
        .buttonStyle(.korePlain)
        .disabled(path == nil)
    }
}

/// One file's changed lines as a diff: plus in the success ink, minus
/// struck through in the destructive one, on the sunken surface.
private struct FileChangeCard: View {
    let change: MemoryFileChange
    @Environment(MacSession.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            HStack(spacing: MacTokens.space2) {
                Button { session.go(.note(change.path)) } label: {
                    Text(change.path).font(MacTokens.secondary).foregroundStyle(MacTokens.text)
                        .lineLimit(1).truncationMode(.middle)
                }
                .buttonStyle(.korePlain)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    if change.added > 0 { Text("+\(change.added)").foregroundStyle(MacTokens.success) }
                    if change.removed > 0 { Text("−\(change.removed)").foregroundStyle(MacTokens.destructive) }
                }
                .font(MacTokens.font(MacTokens.text2xs, .medium))
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            ForEach(Array(change.lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: MacTokens.space2) {
                    Text(line.added ? "+" : "−").font(MacTokens.secondary)
                        .foregroundStyle(line.added ? MacTokens.success : MacTokens.destructive)
                    Text(line.text).font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(line.added ? MacTokens.text : MacTokens.textSecondary)
                        .strikethrough(!line.added)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, MacTokens.space2).padding(.vertical, MacTokens.space1)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill((line.added ? MacTokens.success : MacTokens.destructive).opacity(0.1)))
            }
        }
        .padding(MacTokens.space2)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceApp))
    }
}

/// The Overview's sections (memory-overview.tsx, the Mac's compact sizes).
/// USER.md or SOUL.md, linked at the top of the overview.
struct MemoryIdentityLink: Hashable {
    let label: String
    let path: String
}

private struct MemoryOverviewSections: View {
    let data: MemoryOverview
    /// USER.md and SOUL.md, where the vault has them (memory-view.ts userPath, soulPath).
    var identity: [MemoryIdentityLink] = []
    @Environment(MacSession.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !identity.isEmpty {
                HStack(spacing: MacTokens.space3) {
                    ForEach(identity, id: \.path) { entry in
                        Button { session.go(.note(entry.path)) } label: {
                            Text(entry.label).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                        }
                        .buttonStyle(.korePlain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, MacTokens.space2)
            }
            section("Now") {
                if let now = data.now {
                    MemoryRow(path: now.path) {
                        Text(now.body).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(6)
                    }
                } else { muted("NOW.md is empty.") }
            }
            if !data.transit.isEmpty {
                section("In transit (\(data.transit.count))") {
                    ForEach(Array(data.transit.prefix(20).enumerated()), id: \.offset) { _, entry in
                        MemoryRow(path: entry.path) {
                            HStack(alignment: .top, spacing: MacTokens.space3) {
                                Text(entry.kind).font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.textSecondary)
                                    .padding(.horizontal, 6).frame(height: 20)
                                    .background(Capsule().fill(MacTokens.surfaceHover))
                                lines(entry.text, entry.agent + (entry.target != "?" ? " → \(entry.target)" : ""))
                                Spacer(minLength: MacTokens.space2)
                                meta(entry.since ?? "")
                            }
                        }
                    }
                }
            }
            section("Open loops (\(data.openLoops.count))") {
                if data.openLoops.isEmpty { muted("No open loops.") }
                ForEach(data.openLoops, id: \.id) { loop in
                    MemoryRow(path: data.loopsPath) {
                        HStack(alignment: .top, spacing: MacTokens.space3) {
                            lines(loop.title, loop.state.flatMap { $0 != "open" ? $0 : nil })
                            Spacer(minLength: MacTokens.space2)
                            meta((loop.status == "waiting-user" ? "waiting on you · " : "")
                                 + (loop.owner.map { $0 != "user" ? "\($0) · " : "" } ?? "")
                                 + (loop.resurface ?? loop.opened ?? ""))
                        }
                    }
                }
                if data.closedLoops > 0 {
                    meta("\(data.closedLoops) closed, not archived yet").padding(.horizontal, 10).padding(.top, MacTokens.space1)
                }
            }
            section("Decisions (\(data.decisions.count))") {
                if data.decisions.isEmpty { muted("No decisions recorded.") }
                ForEach(data.decisions.prefix(20), id: \.path) { decision in
                    MemoryRow(path: decision.path) {
                        HStack(alignment: .top, spacing: MacTokens.space3) {
                            lines(decision.title, decision.description.isEmpty ? nil : decision.description)
                            Spacer(minLength: MacTokens.space2)
                            meta(decision.date ?? "")
                        }
                    }
                }
            }
            if !data.exclusions.isEmpty {
                section("Exclusions (\(data.exclusions.count))") {
                    ForEach(data.exclusions, id: \.topic) { exclusion in
                        MemoryRow(path: data.exclusionsPath) {
                            HStack(alignment: .top, spacing: MacTokens.space3) {
                                lines(exclusion.topic, exclusion.reason)
                                Spacer(minLength: MacTokens.space2)
                                meta(exclusion.since ?? "")
                            }
                        }
                    }
                }
            }
            section("Recent memory writes") {
                if data.runs.isEmpty { muted("No agent has written memory yet.") }
                ForEach(data.runs, id: \.key) { run in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                            (Text(run.agent).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                             + Text(" \(run.skill)").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted))
                                .lineLimit(1)
                            Spacer(minLength: MacTokens.space2)
                            meta(String(run.at.prefix(16)).replacingOccurrences(of: "T", with: " ") + (run.commit.map { " · \($0.prefix(7))" } ?? ""))
                        }
                        .padding(.horizontal, 10)
                        Text(run.summary).font(MacTokens.row).foregroundStyle(MacTokens.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10)
                        ForEach(run.writes, id: \.path) { write in
                            MemoryRow(path: write.path) {
                                HStack(spacing: MacTokens.space2) {
                                    KoreIcon(name: "Note", size: 16).foregroundStyle(MacTokens.textMuted)
                                    Text(MemoryText.stem(write.path)).font(MacTokens.font(15)).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }

    private func section<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            Text(label).font(MacTokens.font(MacTokens.text2xs, .medium)).tracking(0.3).foregroundStyle(MacTokens.textMuted)
                .padding(.horizontal, 10)
            VStack(alignment: .leading, spacing: 0) { content() }
        }
        .padding(.top, 40)
    }

    private func lines(_ title: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
            if let detail { meta(detail) }
        }
    }

    private func meta(_ text: String) -> some View {
        Text(text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
    }

    private func muted(_ text: String) -> some View {
        Text(text).font(MacTokens.row).foregroundStyle(MacTokens.textMuted).padding(.horizontal, 10).padding(.top, MacTokens.space1)
    }
}
