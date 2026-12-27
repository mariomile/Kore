import SwiftUI

extension EnvironmentValues {
    /// Closes Settings, for a row that opens something in the app behind it.
    /// Nil says nothing about where a page is: it does not reach the pages
    /// pushed further down Settings on the Daily stack.
    @Entry var closeSettings: (() -> Void)? = nil

    /// A Memory page that is a route of a tab's stack, not a page of Settings:
    /// what it opens goes over it, as another route.
    @Entry var memoryOnTab = false
}

/// Memory (mobile/screens/memory.tsx), pushed from Notes or from Settings, Agents:
/// Sessions (what agents wrote up, or their log adds up to, and one session's
/// detail with the lines it changed) and Overview (what matters now, is open,
/// decided, waiting and left out), read from the vault's own kit files, in
/// the Mac's words (`MemoryWords`). Undo runs the kit's Node script, which
/// only the Mac has, so the phone leaves undoing a session to the Mac.
struct MemoryScreen: View {
    private enum Phase {
        case loading
        case unset
        case ready(CyberBrainConfig, MemoryOverview)
    }

    private enum Part: Hashable { case sessions, overview }

    /// On a tab's stack: Kore's own back button, as its other pages have.
    var withBack = false
    @Environment(VaultStore.self) private var store
    @State private var phase = Phase.loading
    @State private var part: Part?

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unset:
                MemoryEmpty(title: "Memory isn’t set up in this vault",
                            detail: "What your agents remember, decide and leave open shows here once the vault’s AGENTS.md sets up a memory contract.")
            case let .ready(config, overview):
                content(config, overview)
            }
        }
        .background(Color(token: Tokens.surfaceApp))
        .koreCollectionTitle("Memory", withBack: withBack)
        .environment(\.memoryOnTab, withBack)
        .task(id: store.revision) { await load() }
    }

    private func load() async {
        let result = await MemoryStore.load(root: store.vault.root)
        guard !Task.isCancelled else { return }
        phase = result.map { .ready($0.0, $0.1) } ?? .unset
    }

    /// Memory opens on Sessions once there is one, else on the Overview.
    private func shown(_ overview: MemoryOverview) -> Part {
        part ?? (overview.episodes.isEmpty ? .overview : .sessions)
    }

    @ViewBuilder private func content(_ config: CyberBrainConfig, _ overview: MemoryOverview) -> some View {
        let current = shown(overview)
        KorePage {
            KoreSegmented(
                options: [
                    .init(value: Part.sessions, title: overview.episodes.isEmpty ? "Sessions" : "Sessions \(overview.episodes.count)", label: "Sessions"),
                    .init(value: Part.overview, title: "Overview", label: "Overview"),
                ],
                selection: Binding(get: { current }, set: { part = $0 }),
                fullWidth: true
            )
            if current == .overview {
                MemoryOverviewSections(data: overview)
            } else if overview.episodes.isEmpty {
                MemoryEmpty(
                    title: "No sessions yet",
                    detail: config.writesEpisodes
                        ? "Each agent writes one at the end of a working session: what it did, what it learned, and every line it changed."
                        : "This vault runs cyber-brain \(config.version). Agents write up their sessions from 0.3: update the vault’s kit to start.")
            } else {
                SessionList(episodes: overview.episodes)
            }
        }
    }
}

private struct MemoryEmpty: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: Tokens.space3) {
            KoreIcon(name: "Bot", size: 32).foregroundStyle(Color(token: Tokens.textMuted))
            Text(title).font(.kore(.headline)).foregroundStyle(Color(token: Tokens.text)).multilineTextAlignment(.center)
            Text(detail).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary)).multilineTextAlignment(.center)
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
    /// A row in a card: its content on the 32 column and the row press.
    var inCard = false
    @ViewBuilder let label: () -> Label
    @Environment(\.memoryOnTab) private var onTab
    @Environment(\.closeSettings) private var closeSettings
    @Environment(\.openNote) private var openNote
    @Environment(VaultStore.self) private var store

    var body: some View {
        Button {
            if onTab {
                // Over Memory, so Back returns to it.
                if let note = store.note(at: path) ?? store.vault.summary(of: path) { openNote(note) }
            } else {
                IntentInbox.shared.openPath = path
                closeSettings?()
            }
        } label: { label().padding(.horizontal, inCard ? Tokens.rowPadding : 0).contentShape(Rectangle()) }
            .buttonStyle(KorePressStyle())
            .accessibilityHint("Opens the note")
    }
}

// MARK: - Overview

private struct MemoryOverviewSections: View {
    let data: MemoryOverview

    var body: some View {
        KoreSection(label: "Now") {
            if let now = data.now {
                FileButton(path: now.path, inCard: true) {
                    Text(now.body).font(.kore(.control)).foregroundStyle(Color(token: Tokens.text)).lineLimit(6)
                        .multilineTextAlignment(.leading)
                        .padding(.vertical, Tokens.space2)
                        .frame(maxWidth: .infinity, minHeight: KoreLayout.rowSingle, alignment: .leading)
                }
            } else { quiet("Nothing here yet.") }
        }
        KoreSection(label: "Still open", count: shown(data.openLoops.count), footer: data.closedLoops > 0 ? MemoryWords.closed(data.closedLoops) : nil) {
            if data.openLoops.isEmpty { quiet("Nothing is open.") }
            ForEach(data.openLoops, id: \.id) { loop in
                line(loop.title, MemoryWords.waitsFor(loop), date: loop.resurface ?? loop.opened, yours: loop.status == "waiting-user", path: data.loopsPath)
            }
        }
        KoreSection(label: "Decisions", count: shown(data.decisions.count)) {
            if data.decisions.isEmpty { quiet("No decisions yet.") }
            ForEach(data.decisions.prefix(20), id: \.path) { decision in
                line(decision.title, decision.description, date: decision.date, path: decision.path)
            }
        }
        if !data.transit.isEmpty {
            KoreSection(label: "Waiting to be filed", count: data.transit.count) {
                ForEach(Array(data.transit.prefix(20).enumerated()), id: \.offset) { _, entry in
                    line(entry.text, MemoryWords.waiting(entry), date: entry.since, path: entry.path)
                }
            }
        }
        if !data.exclusions.isEmpty {
            KoreSection(label: "Never remembered", count: data.exclusions.count) {
                ForEach(data.exclusions, id: \.topic) { exclusion in
                    line(exclusion.topic, exclusion.reason, date: exclusion.since, path: data.exclusionsPath)
                }
            }
        }
        KoreSection(label: "Latest writes") {
            if data.runs.isEmpty { quiet("No agent has written memory yet.") }
            ForEach(data.runs, id: \.key) { write($0) }
        }
    }

    /// An empty section has its own words, so no zero beside its name.
    private func shown(_ count: Int) -> Int? { count > 0 ? count : nil }

    private func quiet(_ text: String) -> some View {
        Text(text).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
            .frame(maxWidth: .infinity, minHeight: KoreLayout.rowSingle, alignment: .leading)
            .padding(.horizontal, Tokens.rowPadding)
    }

    private func line(_ title: String, _ detail: String?, date: String?, yours: Bool = false, path: String) -> some View {
        FileButton(path: path, inCard: true) { MemoryLine(title: title, detail: detail, trailing: MemoryWords.day(date), yours: yours) }
    }

    /// One agent's write: what it did, then the notes it wrote.
    @ViewBuilder private func write(_ run: MemoryRun) -> some View {
        MemoryLine(title: run.summary, detail: MemoryWords.writer(run), trailing: MemoryWords.moment(run.at), whole: true)
            .padding(.horizontal, Tokens.rowPadding)
            .accessibilityElement(children: .combine)
        ForEach(run.writes, id: \.path) { written in
            FileButton(path: written.path, inCard: true) {
                NoteName(name: MemoryText.stem(written.path))
                    .frame(maxWidth: .infinity, minHeight: KoreLayout.rowSingle, alignment: .leading)
            }
        }
    }
}

/// A line of the memory: its words, a quieter line under them, and the day
/// as people write it, in full ink when it waits for you.
private struct MemoryLine: View {
    let title: String
    let detail: String?
    let trailing: String?
    var yours = false
    /// Nothing opens the rest, so the words are all here.
    var whole = false

    var body: some View {
        let under = detail.flatMap { $0.isEmpty ? nil : $0 }
        HStack(alignment: .firstTextBaseline, spacing: Tokens.space3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).lineLimit(whole ? nil : 2)
                if let under {
                    Text(under).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(1)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing).font(.kore(.secondary)).foregroundStyle(Color(token: yours ? Tokens.text : Tokens.textSecondary)).fixedSize()
            }
        }
        .padding(.vertical, Tokens.space2)
        .frame(minHeight: under == nil ? KoreLayout.rowSingle : KoreLayout.rowDouble)
    }
}

/// A note's name with its icon, small under what was written or learned.
private struct NoteName: View {
    let name: String

    var body: some View {
        HStack(spacing: 6) {
            KoreIcon(name: "Note", size: 14)
            Text(name).font(.kore(.secondary)).lineLimit(1).truncationMode(.middle)
        }
        .foregroundStyle(Color(token: Tokens.textSecondary))
    }
}

// MARK: - Sessions

private struct SessionList: View {
    let episodes: [MemoryEpisodeEntry]
    @Environment(\.memoryOnTab) private var onTab
    @Environment(\.openNote) private var openNote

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
            KoreSection(label: group.label) {
                ForEach(group.episodes) { entry in
                    let row = KoreRow(
                        leading: AnyView(AgentTile(agent: entry.agent, size: KoreLayout.glyphSlot).clipShape(Circle())),
                        title: entry.title, subtitle: MemoryWords.row(entry.episode), accessory: .chevron
                    )
                    // A tab's stack holds routes, so a file opened from the session goes over it.
                    if onTab {
                        KoreButtonRow(row: row) { openNote.route(.memorySession(entry)) }
                    } else {
                        KoreLinkRow(row: row) { SessionDetail(entry: entry) }
                    }
                }
            }
        }
    }
}

/// One session: what the agent did, what it learned, and every line it changed.
struct SessionDetail: View {
    let entry: MemoryEpisodeEntry
    /// On a tab's stack, as `MemoryScreen`'s.
    var withBack = false

    private var episode: MemoryEpisode { entry.episode }
    private var changes: [MemoryFileChange] { MemoryParse.fileChanges(entry.writes) }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 0) {
                Text(episode.title)
                    .font(.kore(.title)).foregroundStyle(Color(token: Tokens.text))
                    .tracking(Tokens.trackingSnug * 28)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: Tokens.space2) {
                    AgentGlyph(agent: episode.agent, size: 16)
                    Text(MemoryWords.meta(episode))
                }
                .font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                .accessibilityElement(children: .combine)
                .padding(.top, Tokens.space2)
                if !episode.summary.isEmpty {
                    Text(episode.summary).font(.kore(.body)).lineSpacing(5).foregroundStyle(Color(token: Tokens.text))
                        .padding(.top, Tokens.space4)
                }
                if entry.recorded == .runs {
                    Text(MemoryWords.fromTheLog).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                        .padding(.top, Tokens.space2)
                }
                if !episode.learned.isEmpty {
                    section("What it learned", spacing: 0) {
                        ForEach(episode.learned, id: \.text) { learned($0) }
                    }
                }
                if !changes.isEmpty {
                    section("What it changed", spacing: Tokens.space2) {
                        ForEach(changes, id: \.path) { FileChangeCard(change: $0) }
                    }
                }
                if entry.recorded == .episode {
                    Text("You can undo this session from your Mac.")
                        .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                        .padding(.top, Tokens.space6)
                }
            }
            .padding(.horizontal, Tokens.space6)
            .padding(.vertical, Tokens.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(token: Tokens.surfaceApp))
        .koreCollectionTitle("Session", withBack: withBack)
        .environment(\.memoryOnTab, withBack)
    }

    private func section<Content: View>(_ title: String, spacing: CGFloat, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Text(title).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: spacing, content: content)
        }
        .padding(.top, Tokens.space6)
    }

    /// A fact, and the note it went to: the whole row opens it when this
    /// session changed it.
    @ViewBuilder private func learned(_ fact: MemoryEpisodeFact) -> some View {
        let row = VStack(alignment: .leading, spacing: Tokens.space1) {
            Text(fact.text).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).multilineTextAlignment(.leading)
            if let note = fact.note {
                NoteName(name: note)
            } else {
                Text(MemoryWords.unfiled(fact)).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        if let note = fact.note, let path = changes.first(where: { MemoryText.stem($0.path) == note })?.path {
            FileButton(path: path) { row }
        } else {
            row.accessibilityElement(children: .combine)
        }
    }
}

/// One file's changed lines: a plus in the success ink, a minus in the
/// destructive one with its line struck through.
private struct FileChangeCard: View {
    let change: MemoryFileChange

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FileButton(path: change.path) {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: "Note", size: 16).foregroundStyle(Color(token: Tokens.textSecondary))
                    Text(MemoryText.stem(change.path)).font(.kore(.control, .semibold)).foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: Tokens.space2)
                    if change.added > 0 { Text("+\(change.added)").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.success)) }
                    if change.removed > 0 { Text("−\(change.removed)").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.destructive)) }
                }
                .padding(.horizontal, Tokens.space2)
                .frame(minHeight: KoreLayout.target)
            }
            ForEach(Array(change.lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                    Text(line.added ? "+" : "−").font(.kore(.control, .medium))
                        .foregroundStyle(Color(token: line.added ? Tokens.success : Tokens.destructive))
                        .frame(width: Tokens.space3, alignment: .leading)
                        .accessibilityLabel(line.added ? "added" : "removed")
                    Text(line.text).font(.kore(.control))
                        .foregroundStyle(Color(token: line.added ? Tokens.text : Tokens.textSecondary))
                        .strikethrough(!line.added)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Tokens.space2).padding(.vertical, 6)
            }
        }
        .padding(Tokens.space2)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
    }
}
