import AppKit
import SwiftUI

// ••• > Version history (⌥⌘H), Notion style, over the note in its own pane
// (Mario 2026-12-18, spec native-mac/sidebar-destra-2026-12-18): the picked
// version on the left with what it changed (inserted text on a success wash,
// removed text struck), "Close" and "Restore this version" above it; on the
// right one list of the note as it is now, Kore Cloud's versions and the
// vault's Git history, by day, each with who wrote it. Esc goes back.

/// The history over the note's page; the editor stays mounted under it, so
/// nothing typed is lost.
struct VersionHistoryView: View {
    let path: String
    /// Writes a version as the note's text, as a typed edit.
    let restore: (String) -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var history: NoteHistory?
    @State private var picked: HistoryItem.ID?
    @State private var filter = HistoryFilter.all.rawValue
    /// Texts read so far (Git's are read when picked).
    @State private var texts: [HistoryItem.ID: String] = [:]
    @State private var restoring = false
    @State private var retrying = false

    private var pickedItem: HistoryItem? { history?.items.first { $0.id == picked } }
    /// Still as it is now: nothing to restore.
    private var onNow: Bool { pickedItem?.isNow ?? true }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                bar
                preview
            }
            .frame(maxWidth: .infinity)
            list
                .panelWidth(292)
                .padding(MacTokens.space2)
        }
        .background(MacTokens.surface)
        .task(id: path) { await load() }
        .task(id: picked) { await readPicked() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Version history")
    }

    // MARK: Left: the picked version

    /// The moment and its writer, then the two actions; a narrow pane gets
    /// the short words before it would cut the moment.
    private var bar: some View {
        ViewThatFits(in: .horizontal) {
            barRow(short: false)
            barRow(short: true)
        }
        .padding(.leading, MacTokens.pageGutter)
        .padding(.trailing, MacTokens.space4)
        .frame(height: MacTokens.pageBar)
    }

    private func barRow(short: Bool) -> some View {
        HStack(spacing: MacTokens.space2) {
            if let history {
                if onNow {
                    PageTitle(noteTitle, count: history.isEmpty || short ? nil : pickedItem?.phrase, shortens: true)
                } else if let item = pickedItem {
                    PageTitle(item.moment, count: short ? nil : item.phrase).fixedSize()
                }
            }
            Spacer(minLength: MacTokens.space2)
            SettingsButton(title: "Close", kind: .soft) { close() }
                .keyboardShortcut(.cancelAction)
            if !onNow {
                SettingsButton(title: short ? "Restore" : "Restore this version", kind: .primary, working: restoring,
                               disabled: picked.flatMap { texts[$0] } == nil) { restorePicked() }
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if history?.isEmpty == true {
            EmptyState(icon: "History", title: "No versions yet",
                       detail: "They show up here once Kore Cloud or the vault’s backup keeps your edits.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let diff {
            // The whole column: the text view keeps its own reading width
            // and margins, so a table gets the room it has in the note.
            VersionText(diff: diff, isPrivate: isPrivate)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            Color.clear
        }
    }

    private var noteTitle: String {
        store.note(at: path)?.displayTitle ?? NoteNaming.stem(path)
    }

    /// Private now, or in a version read here.
    private var isPrivate: Bool {
        texts.values.contains(where: NoteText.isPrivate) || (try? store.vault.read(path)).map(NoteText.isPrivate) ?? false
    }

    /// The picked version against the one before it, frontmatter left out.
    private var diff: NoteVersions.Diff? {
        guard let items = history?.items, let index = items.firstIndex(where: { $0.id == picked }), let text = texts[items[index].id] else { return nil }
        let before = index + 1 < items.count ? texts[items[index + 1].id] : nil
        return NoteVersions.diff(before: before.map { String(NoteText.splitFrontmatter($0).1) },
                                 after: String(NoteText.splitFrontmatter(text).1))
    }

    // MARK: Right: every version by day

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Versions")
                .font(MacTokens.headline)
                .foregroundStyle(MacTokens.text)
                .padding(.horizontal, MacTokens.space5)
                .padding(.vertical, MacTokens.space3)
            SegmentedPicker(HistoryFilter.allCases, selected: $filter, fills: true) { $0.rawValue }
                .padding(.horizontal, MacTokens.space3)
                .padding(.bottom, MacTokens.space1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(days, id: \.label) { day in
                        Text(day.label)
                            .font(MacTokens.meta)
                            .foregroundStyle(MacTokens.textSecondary)
                            .padding(.horizontal, MacTokens.space3)
                            .padding(.top, MacTokens.space3)
                            .padding(.bottom, MacTokens.space1)
                        ForEach(day.items) { item in
                            HistoryRow(item: item, selected: item.id == picked) { picked = item.id }
                                .padding(.bottom, 2)
                        }
                    }
                    if history == nil {
                        Text("Loading versions…")
                            .font(MacTokens.row)
                            .foregroundStyle(MacTokens.textSecondary)
                            .padding(MacTokens.space3)
                    }
                    if history?.cloudFailed == true {
                        VStack(alignment: .leading, spacing: MacTokens.space3) {
                            Text(history?.kept.isEmpty == true ? "Kore Cloud didn’t answer." : "Kore Cloud didn’t answer. Only versions from the backup are here.")
                                .font(MacTokens.row)
                                .foregroundStyle(MacTokens.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            SettingsButton(title: "Try again", kind: .soft, working: retrying) { retry() }
                        }
                        .padding(.horizontal, MacTokens.space3)
                        .padding(.vertical, MacTokens.space4)
                    }
                }
                .padding(.horizontal, MacTokens.space2)
                .padding(.bottom, MacTokens.space3)
            }
            .scrollIndicators(.never)
            if history?.items.contains(where: { $0.isFromCloud }) == true {
                Text("Kore Cloud keeps versions for 12 months.")
                    .font(MacTokens.meta)
                    .foregroundStyle(MacTokens.textSecondary)
                    .padding(.horizontal, MacTokens.space5)
                    .padding(.top, MacTokens.space2)
                    .padding(.bottom, MacTokens.space3)
            }
        }
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceApp))
    }

    private var days: [(label: String, items: [HistoryItem])] {
        var out: [(label: String, items: [HistoryItem])] = []
        let filter = HistoryFilter(rawValue: filter) ?? .all
        for item in history?.items ?? [] where filter.keeps(item) {
            let label = NoteVersions.dayLabel(item.date)
            if out.last?.label == label { out[out.count - 1].items.append(item) } else { out.append((label, [item])) }
        }
        return out
    }

    // MARK: Work

    private func load() async {
        let found = await HistoryItem.load(path: path, store: store, cloud: session.cloud)
        guard !Task.isCancelled else { return }
        for item in found.items { if let text = item.text { texts[item.id] = text } }
        history = found
        let wanted = session.historyCommit.map { "git:" + $0 } ?? picked
        session.historyCommit = nil
        // The newest one kept: what it changed says more than the note itself.
        picked = found.items.first { $0.id == wanted }?.id ?? found.items.first { !$0.isNow }?.id ?? HistoryItem.nowID
    }

    /// Kore Cloud asked again; the picked version stays picked.
    private func retry() {
        retrying = true
        Task { await load(); retrying = false }
    }

    /// Reads the picked version's text and the one before it, for the diff.
    private func readPicked() async {
        guard let items = history?.items, let index = items.firstIndex(where: { $0.id == picked }) else { return }
        let root = store.vault.root, path = path
        for item in items[index...].prefix(2) where texts[item.id] == nil {
            guard let commit = item.commit else { continue }
            let text = await Task.detached(priority: .userInitiated) { NoteGit.text(of: path, at: commit, in: root) }.value
            guard !Task.isCancelled else { return }
            texts[item.id] = text ?? ""
        }
    }

    private func restorePicked() {
        guard let item = pickedItem, let text = texts[item.id] else { return }
        restoring = true
        Task {
            if let at = item.writtenAt { await session.cloud?.noteReason(path, why: "Restored the version of \(at)") }
            restore(text)
            restoring = false
            close()
        }
    }

    private func close() {
        withAnimation(MacTokens.smooth) { session.historyPath = nil }
    }
}

private struct HistoryRow: View {
    let item: HistoryItem
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                HistoryAvatar(who: item.who, agent: item.agent, icon: item.icon)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: MacTokens.space2) {
                        Text(item.title)
                            .font(MacTokens.font(MacTokens.textXs, .medium))
                            .foregroundStyle(MacTokens.text)
                        Spacer(minLength: 0)
                        if !item.isNow {
                            Text(NoteVersions.clock(item.date))
                                .font(MacTokens.meta)
                                .foregroundStyle(MacTokens.textSecondary)
                                .monospacedDigit()
                        }
                    }
                    Text(item.summary)
                        .font(MacTokens.meta)
                        .foregroundStyle(MacTokens.textSecondary)
                }
                .lineLimit(1)
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 52)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                .fill(selected ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
        }
        .buttonStyle(KorePress(scale: 0.99))
        .onPointer { hovering = $0 }
        .accessibilityLabel(item.isNow ? "Now, \(item.summary)" : "\(item.moment), \(item.title), \(item.summary)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Who wrote a version: an agent's real logo, the device it was written on,
/// or a person's initial.
struct HistoryAvatar: View {
    let who: String
    let agent: Bool
    var icon: String? = nil
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            if agent {
                Circle().fill(MacTokens.surfaceHover)
                if let mark = MemoryFormat.agentMark(who.lowercased()) {
                    Image(mark).resizable().scaledToFit().frame(width: size * 0.55, height: size * 0.55)
                } else {
                    KoreIcon(name: "Bot", size: 14).foregroundStyle(MacTokens.textSecondary)
                }
            } else if let icon {
                Circle().fill(MacTokens.surfaceHover)
                KoreIcon(name: icon, size: 14).foregroundStyle(MacTokens.textSecondary)
            } else {
                Circle().fill(MacTokens.accentSoft)
                Text(who.prefix(1).uppercased())
                    .font(MacTokens.font(MacTokens.text2xs, .semibold))
                    .foregroundStyle(MacTokens.accentSoftText)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
