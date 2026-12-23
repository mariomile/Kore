import SwiftUI

/// An agent's logo on a soft disc, or on a disc of the page's
/// surface, so two side by side overlap cleanly on a card's tone.
struct MemoryAgentTile: View {
    let agent: String
    var size: CGFloat = 32
    var disc = false

    var body: some View {
        ZStack {
            if disc {
                Circle().fill(MacTokens.surface)
                    .overlay(Circle().strokeBorder(MacTokens.border, lineWidth: 1))
            } else {
                Circle().fill(MacTokens.surfaceHover)
            }
            if let mark = MemoryFormat.agentMark(agent) {
                AgentLogo(mark: mark, size: size * (disc ? 0.66 : 0.5))
            } else {
                KoreIcon(name: "Bot", size: size * 0.5).foregroundStyle(MacTokens.textSecondary)
            }
        }
        .frame(width: size, height: size)
    }
}

/// The sessions by day, newest first.
struct MemorySessionList: View {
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
                VStack(alignment: .leading, spacing: MacTokens.space1) {
                    Text(group.label).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
                        .padding(.horizontal, MacTokens.space3)
                    VStack(spacing: 2) {
                        ForEach(group.episodes) { entry in
                            SessionRow(entry: entry, lit: entry.path == selected) { select(entry.path) }
                        }
                    }
                }
            }
        }
    }

    private struct SessionRow: View {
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
                        Text(MemoryWords.row(entry.episode)).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, MacTokens.space3)
                .frame(minHeight: 52)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                    .fill(lit ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .onPointer { hovering = $0 }
        }
    }
}

/// One session: what the agent did, what it learned, every line it changed.
struct MemorySessionDetail: View {
    let entry: MemoryEpisodeEntry
    let config: CyberBrainConfig
    /// The kit undid it: read the memory again.
    let undone: () -> Void
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var busy = false
    /// What the kit answered, kept until another session opens.
    @State private var result: (text: String, failed: Bool)?
    private var episode: MemoryEpisode { entry.episode }
    private var changes: [MemoryFileChange] { MemoryParse.fileChanges(entry.writes) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(episode.title).font(MacTokens.font(MacTokens.textXl, .semibold)).foregroundStyle(MacTokens.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: MacTokens.space2) {
                MemoryAgentTile(agent: episode.agent, size: 18)
                Text(MemoryWords.meta(episode)).lineLimit(1)
            }
            .font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
            .padding(.top, 6)
            if result?.failed != false {
                HStack(spacing: MacTokens.space2) {
                    SettingsButton(title: entry.recorded == .runs ? "Open the log" : "Open its note", icon: "ArrowRight", kind: .soft) { session.go(.note(source)) }
                    if MemoryUndo.canUndo(entry, config) {
                        SettingsButton(title: busy ? "Undoing…" : "Undo…", icon: "Undo", kind: .soft, disabled: busy) { askUndo() }
                            .accessibilityIdentifier("memory.undo")
                    }
                }
                .padding(.top, MacTokens.space3)
            }
            if let result { answer(result.text, failed: result.failed) }
            if !episode.summary.isEmpty {
                Text(episode.summary).font(MacTokens.font(15)).lineSpacing(5).foregroundStyle(MacTokens.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, MacTokens.space4)
            }
            if entry.recorded == .runs {
                Text(MemoryWords.fromTheLog).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, MacTokens.space2)
            }
            if !episode.learned.isEmpty {
                section("What it learned") {
                    ForEach(episode.learned, id: \.text) { learned($0) }
                }
            }
            if !changes.isEmpty {
                section("What it changed") {
                    VStack(alignment: .leading, spacing: MacTokens.space2) {
                        ForEach(changes, id: \.path) { FileChangeCard(change: $0) }
                    }
                }
            }
        }
    }

    private func answer(_ text: String, failed: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
            KoreIcon(name: failed ? "AlertTriangle" : "Undo", size: 14)
                .foregroundStyle(failed ? MacTokens.destructive : MacTokens.textSecondary)
            Text(text).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: MacTokens.rowSingle)
        .padding(.top, MacTokens.space3)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("memory.undo.result")
        .accessibilityValue(text)
    }

    private func learned(_ fact: MemoryEpisodeFact) -> some View {
        HStack(spacing: MacTokens.space4) {
            Text(fact.text).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let note = fact.note {
                NoteLink(name: note, path: changes.first { MemoryText.stem($0.path) == note }?.path)
            } else {
                Text(MemoryWords.unfiled(fact)).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary).fixedSize()
            }
        }
        .padding(.vertical, MacTokens.space1)
        .frame(minHeight: 36)
    }

    private func askUndo() {
        session.show(ConfirmDialog(
            title: "Undo this session?",
            message: "Kore takes out the lines this session wrote and puts back the ones it replaced. Lines you changed since stay as they are. What comes out is kept in the archive.",
            ok: "Undo session", kind: .danger) { Task { await undo() } })
    }

    /// A session put together from its log has no note: its record is the month's log.
    private var source: String {
        entry.recorded == .runs ? MemoryFiles.runLog(of: episode.started ?? "", in: config) : entry.path
    }

    private func undo() async {
        busy = true
        result = nil
        defer { busy = false }
        print("[kore-mac] memory_undo \(entry.path)")
        switch await MemoryUndo.run(entry.path, config: config, root: store.vault.root) {
        case .undone(let kept):
            let text = kept.map { $0 == 1 ? "Undone. 1 line you changed since was left as it is." : "Undone. \($0) lines you changed since were left as they are." }
                ?? "Undone. What came out is kept in the archive."
            result = (text, false)
            session.notify(text)
            undone()
        case .failed(let message):
            result = ("Couldn’t undo the session: \(message)", true)
            session.notify(result!.text, failed: true)
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, MacTokens.space2)
            content()
        }
        .padding(.top, 28)
    }
}

/// The note a learned fact went to.
private struct NoteLink: View {
    let name: String
    let path: String?
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        Button { if let path { session.go(.note(path)) } } label: {
            HStack(spacing: 6) {
                KoreIcon(name: "Note", size: 14)
                Text(name).font(MacTokens.row).lineLimit(1).truncationMode(.middle)
            }
            .foregroundStyle(hovering ? MacTokens.text : MacTokens.textSecondary)
            .frame(maxWidth: 220, minHeight: MacTokens.rowSingle, alignment: .trailing)
            .fixedSize(horizontal: true, vertical: false)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .disabled(path == nil)
        .onPointer { hovering = $0 && path != nil }
    }
}

/// One file's changed lines: a plus in the success ink, a minus in the
/// destructive one with its line struck through.
private struct FileChangeCard: View {
    let change: MemoryFileChange
    @Environment(MacSession.self) private var session
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { session.go(.note(change.path)) } label: {
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: "Note", size: 14).foregroundStyle(MacTokens.textSecondary)
                    Text(MemoryText.stem(change.path)).font(MacTokens.font(MacTokens.textXs, .semibold)).foregroundStyle(MacTokens.text)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if change.added > 0 { Text("+\(change.added)").font(MacTokens.meta).foregroundStyle(MacTokens.success) }
                    if change.removed > 0 { Text("−\(change.removed)").font(MacTokens.meta).foregroundStyle(MacTokens.destructive) }
                }
                .padding(.horizontal, MacTokens.space2)
                .frame(height: MacTokens.rowSingle)
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .help(change.path)
            ForEach(Array(change.lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(line.added ? "+" : "−").font(MacTokens.font(MacTokens.textXs, .medium))
                        .foregroundStyle(line.added ? MacTokens.success : MacTokens.destructive)
                        .frame(width: MacTokens.space2, alignment: .leading)
                    Text(line.text).font(MacTokens.row)
                        .foregroundStyle(line.added ? MacTokens.text : MacTokens.textSecondary)
                        .strikethrough(!line.added)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, MacTokens.space2).padding(.vertical, 5)
            }
        }
        .padding(MacTokens.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(scheme.sunken))
    }
}
