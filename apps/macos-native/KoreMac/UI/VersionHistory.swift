import AppKit
import SwiftUI

// ••• > Version history (⌥⌘H), Notion style, over the note in its own pane
// (Mario 2026-12-18, spec native-mac/sidebar-destra-2026-12-18): the picked
// version on the left with what it changed (inserted text on a success wash,
// removed text struck), "Back to current" and "Restore this version" above
// it; on the right one list of Kore Cloud's versions and the vault's Git
// history, by day, each with who wrote it and where. Esc goes back.

/// One version in the list, from Kore Cloud or from Git.
struct HistoryItem: Identifiable, Sendable {
    enum Origin: Sendable { case cloud, git }

    let id: String
    let date: Date
    /// "Claude", "Mario".
    let who: String
    let agent: Bool
    let summary: String
    /// Where it was written: "Mac", "iPhone", "Cloud", "Git".
    let place: String
    let origin: Origin
    /// Its text when known up front (Kore Cloud); Git's is read on demand.
    let text: String?
    /// Git's commit, read on demand.
    let commit: String?
    /// Kore Cloud's ISO time, for the reason a restore gives.
    let writtenAt: String?
}

enum HistoryFilter: String, CaseIterable {
    case all = "All", mine = "Mine", agents = "Agents"

    func keeps(_ item: HistoryItem) -> Bool {
        switch self {
        case .all: true
        case .mine: !item.agent
        case .agents: item.agent
        }
    }
}

extension HistoryItem {
    /// The person's own name for their own edits: the Mac account's first name.
    static let owner: String = NSFullUserName().split(separator: " ").first.map(String.init) ?? "You"

    /// Kore Cloud's kept versions (not the current text, which the page shows)
    /// and the vault's Git history, newest first.
    @MainActor
    static func load(path: String, store: VaultStore, cloud: KoreCloudSync?) async -> [HistoryItem] {
        let root = store.vault.root
        async let git = Task.detached(priority: .userInitiated) { NoteGit.history(of: path, in: root, limit: 50) }.value
        let fromCloud = await cloudTimeline(path: path, store: store, cloud: cloud).filter { !$0.isCurrent }.map(Self.init(cloud:))
        let fromGit = (await git).map(Self.init(git:))
        return (fromCloud + fromGit).sorted { $0.date > $1.date }
    }

    /// Who wrote the note's current text, and when: Kore Cloud's live
    /// version, else the newest commit; nil with neither.
    @MainActor
    static func lastEdit(path: String, store: VaultStore, cloud: KoreCloudSync?) async -> HistoryItem? {
        if let current = await cloudTimeline(path: path, store: store, cloud: cloud).first { return HistoryItem(cloud: current) }
        let root = store.vault.root
        return await Task.detached(priority: .utility) { NoteGit.history(of: path, in: root, limit: 1) }.value.first.map(Self.init(git:))
    }

    /// Kore Cloud's timeline of the note, its current text first; empty with Kore Cloud off.
    @MainActor
    private static func cloudTimeline(path: String, store: VaultStore, cloud: KoreCloudSync?) async -> [NoteVersionEntry] {
        let current = (try? store.vault.read(path)) ?? ""
        if VersionsDemo.on {
            return NoteVersions.timeline(history: VersionsDemo.history(path: path, current: current), current: current,
                                         devices: VersionsDemo.devices, me: VersionsDemo.me)
        }
        guard let cloud, let client = cloud.client else { return [] }
        async let history = client.history(path: path)
        async let devices = client.devices()
        guard let found = try? await history else { return [] }
        let known = (try? await devices)?.devices ?? []
        let me = VersionsSelf(cloud.access)
        return await Task.detached(priority: .userInitiated) {
            NoteVersions.timeline(history: found, current: current, devices: known, me: me)
        }.value
    }

    init(cloud entry: NoteVersionEntry) {
        let (who, agent, place): (String, Bool, String) = switch entry.writer {
        case .agent(let name): (name, true, "Cloud")
        case .device(let name, _, _): (Self.owner, false, name)
        case .unknown: (Self.owner, false, "Cloud")
        }
        self.init(id: "cloud:" + entry.id, date: entry.date, who: who, agent: agent, summary: entry.summary,
                  place: place, origin: .cloud, text: entry.source, commit: nil, writtenAt: entry.writtenAt)
    }

    init(git version: NoteVersion) {
        self.init(id: "git:" + version.commit, date: version.date, who: version.agent ?? (version.author.isEmpty ? Self.owner : version.author),
                  agent: version.agent != nil, summary: version.summary, place: "Git", origin: .git,
                  text: nil, commit: version.commit, writtenAt: nil)
    }

    /// "Today, 11:02am", "Yesterday, 6:47pm", "Dec 9, 10:05am".
    var moment: String { "\(NoteVersions.dayLabel(date)), \(NoteVersions.clock(date))" }
}

/// The history over the note's page; the editor stays mounted under it, so
/// nothing typed is lost.
struct VersionHistoryView: View {
    let path: String
    /// Writes a version as the note's text, as a typed edit.
    let restore: (String) -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var items: [HistoryItem]?
    @State private var picked: HistoryItem.ID?
    @State private var filter = HistoryFilter.all
    /// Texts read so far (Git's are read when picked).
    @State private var texts: [HistoryItem.ID: String] = [:]
    @State private var restoring = false

    private var pickedItem: HistoryItem? { items?.first { $0.id == picked } }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                bar
                preview
            }
            .frame(maxWidth: .infinity)
            list
                .frame(width: 300)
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
        .frame(height: 56)
    }

    private func barRow(short: Bool) -> some View {
        HStack(spacing: MacTokens.space2) {
            if let item = pickedItem {
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.moment).font(MacTokens.font(MacTokens.textSm, .semibold)).foregroundStyle(MacTokens.text)
                    Text("\(item.who) · \(item.origin == .cloud ? "from Kore Cloud" : "from Git")")
                        .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                }
                .lineLimit(1)
                .fixedSize()
            }
            Spacer(minLength: MacTokens.space2)
            BarButton(title: short ? "Back" : "Back to current", primary: false) { close() }
                .keyboardShortcut(.cancelAction)
            BarButton(title: restoring ? "Restoring…" : short ? "Restore" : "Restore this version", primary: true) { restorePicked() }
                .disabled(restoring || picked.flatMap { texts[$0] } == nil)
        }
    }

    @ViewBuilder private var preview: some View {
        if let items, items.isEmpty {
            EmptyState(icon: "History", title: "No versions yet",
                       detail: "Versions show up here once Kore Cloud or the vault’s backup keeps your edits.")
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

    /// Private now, or in a version read here.
    private var isPrivate: Bool {
        texts.values.contains(where: NoteText.isPrivate) || (try? store.vault.read(path)).map(NoteText.isPrivate) ?? false
    }

    /// The picked version against the one before it, frontmatter left out.
    private var diff: NoteVersions.Diff? {
        guard let items, let index = items.firstIndex(where: { $0.id == picked }), let text = texts[items[index].id] else { return nil }
        let before = index + 1 < items.count ? texts[items[index + 1].id] : nil
        return NoteVersions.diff(before: before.map { String(NoteText.splitFrontmatter($0).1) },
                                 after: String(NoteText.splitFrontmatter(text).1))
    }

    // MARK: Right: every version by day

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                ForEach(HistoryFilter.allCases, id: \.self) { option in
                    FilterChip(label: option.rawValue, on: filter == option) { filter = option }
                }
                Spacer(minLength: 0)
            }
            .padding(MacTokens.space2)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(days, id: \.label) { day in
                        Text(day.label)
                            .font(MacTokens.font(MacTokens.textXs))
                            .foregroundStyle(MacTokens.textMuted)
                            .padding(.horizontal, MacTokens.space3)
                            .padding(.top, MacTokens.space3)
                            .padding(.bottom, MacTokens.space1)
                        ForEach(day.items) { item in
                            HistoryRow(item: item, selected: item.id == picked) { picked = item.id }
                        }
                    }
                    if items == nil {
                        Text("Loading versions…")
                            .font(MacTokens.font(MacTokens.textXs))
                            .foregroundStyle(MacTokens.textMuted)
                            .padding(MacTokens.space3)
                    }
                }
                .padding(.horizontal, MacTokens.space1)
                .padding(.bottom, MacTokens.space3)
            }
            .scrollIndicators(.never)
        }
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceApp))
    }

    private var days: [(label: String, items: [HistoryItem])] {
        var out: [(label: String, items: [HistoryItem])] = []
        for item in (items ?? []) where filter.keeps(item) {
            let label = NoteVersions.dayLabel(item.date)
            if out.last?.label == label { out[out.count - 1].items.append(item) } else { out.append((label, [item])) }
        }
        return out
    }

    // MARK: Work

    private func load() async {
        let found = await HistoryItem.load(path: path, store: store, cloud: session.cloud)
        guard !Task.isCancelled else { return }
        for item in found { if let text = item.text { texts[item.id] = text } }
        items = found
        let wanted = session.historyCommit.map { "git:" + $0 }
        session.historyCommit = nil
        picked = found.first { $0.id == wanted }?.id ?? found.first?.id
    }

    /// Reads the picked version's text and the one before it, for the diff.
    private func readPicked() async {
        guard let items, let index = items.firstIndex(where: { $0.id == picked }) else { return }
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

/// The bar's two capsules: Back to current on the surface ramp, Restore in the accent.
private struct BarButton: View {
    let title: String
    let primary: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(MacTokens.font(MacTokens.textSm, .medium))
                .foregroundStyle(primary ? MacTokens.textOnAccent : MacTokens.text)
                .padding(.horizontal, 14).frame(height: 32)
                .background(Capsule().fill(primary ? MacTokens.accentFill : MacTokens.surfaceHover))
                .opacity(enabled ? 1 : 0.5)
                .fixedSize()
        }
        .buttonStyle(KorePress())
    }
}

private struct FilterChip: View {
    let label: String
    let on: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(MacTokens.font(MacTokens.textSm, on ? .medium : .regular))
                .foregroundStyle(on || hovering ? MacTokens.text : MacTokens.textSecondary)
                .padding(.horizontal, MacTokens.space3)
                .frame(height: 30)
                .background(Capsule().fill(on ? MacTokens.surface : hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
                .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct HistoryRow: View {
    let item: HistoryItem
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: MacTokens.space3) {
                HistoryAvatar(who: item.who, agent: item.agent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(NoteVersions.clock(item.date)) · \(item.who)")
                        .font(MacTokens.font(MacTokens.textSm, .medium))
                        .foregroundStyle(MacTokens.text)
                        .monospacedDigit()
                    Text(item.summary)
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: MacTokens.space2)
                Text(item.place)
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textMuted)
            }
            .padding(.horizontal, MacTokens.space3)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                .fill(selected ? MacTokens.surface : hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
        }
        .buttonStyle(KorePress(scale: 0.99))
        .onPointer { hovering = $0 }
        .accessibilityLabel("\(item.moment), \(item.who), \(item.summary), \(item.place)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Who wrote a version: an agent's real logo, a person's initial.
struct HistoryAvatar: View {
    let who: String
    let agent: Bool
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
