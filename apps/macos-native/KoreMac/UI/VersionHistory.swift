import AppKit
import SwiftUI

// ••• > Version history (⌥⌘H), Notion style, over the note in its own pane
// (Mario 2026-12-18, spec native-mac/sidebar-destra-2026-12-18): the picked
// version on the left with what it changed (inserted text on a success wash,
// removed text struck), "Close" and "Restore this version" above it; on the
// right one list of the note as it is now, Kore Cloud's versions and the
// vault's Git history, by day, each with who wrote it. Esc goes back.

/// One version in the list: the note as it is now, or one kept by Kore Cloud or by Git.
struct HistoryItem: Identifiable, Sendable {
    let id: String
    let date: Date
    /// "Claude", "Mario".
    let who: String
    let agent: Bool
    let summary: String
    /// The app or agent that wrote it, as Kore Cloud knows it; Git only has a name.
    var writer: VersionWriter? = nil
    /// Its text when known up front; Git's is read on demand.
    var text: String? = nil
    /// Git's commit, read on demand.
    var commit: String? = nil
    /// Kore Cloud's ISO time, for the reason a restore gives.
    var writtenAt: String? = nil

    static let nowID = "now"
    var isNow: Bool { id == Self.nowID }
}

enum HistoryFilter: String, CaseIterable, Identifiable {
    case all = "All", mine = "Yours", agents = "Agents"
    var id: String { rawValue }

    /// The note as it is now stays: the others are read against it.
    func keeps(_ item: HistoryItem) -> Bool {
        switch self {
        case .all: true
        case .mine: item.isNow || !item.agent
        case .agents: item.isNow || item.agent
        }
    }
}

/// A note's versions, newest first, and whether Kore Cloud left some out by
/// not answering.
struct NoteHistory: Sendable {
    let items: [HistoryItem]
    let cloudFailed: Bool

    /// The note as it is now, over what is kept.
    init(now: String, kept: [HistoryItem], cloudFailed: Bool, at date: Date = Date()) {
        items = [HistoryItem(id: HistoryItem.nowID, date: date, who: HistoryItem.owner, agent: false, summary: "The note as it is now", text: now)]
            + kept.sorted { $0.date > $1.date }
        self.cloudFailed = cloudFailed
    }

    /// Nothing is kept yet, for all anyone knows.
    var isEmpty: Bool { items.count == 1 && !cloudFailed }
}

extension HistoryItem {
    /// The person's own name for their own edits: the Mac account's first name.
    static let owner: String = NSFullUserName().split(separator: " ").first.map(String.init) ?? "You"

    /// The note as it is now, Kore Cloud's kept versions and the vault's Git
    /// history. Without an answer from Kore Cloud the others still show.
    @MainActor
    static func load(path: String, store: VaultStore, cloud: KoreCloudSync?) async -> NoteHistory {
        let root = store.vault.root
        let now = (try? store.vault.read(path)) ?? ""
        async let git = Task.detached(priority: .userInitiated) { NoteGit.history(of: path, in: root, limit: 50) }.value
        var kept: [HistoryItem] = [], failed = false
        do {
            kept = try await cloudTimeline(path: path, current: now, cloud: cloud).filter { !$0.isCurrent }.map(Self.init(cloud:))
        } catch { failed = true }
        return NoteHistory(now: now, kept: kept + (await git).map(Self.init(git:)), cloudFailed: failed)
    }

    /// Who wrote the note's current text, and when: Kore Cloud's live
    /// version, else the newest commit; nil with neither.
    @MainActor
    static func lastEdit(path: String, store: VaultStore, cloud: KoreCloudSync?) async -> HistoryItem? {
        let now = (try? store.vault.read(path)) ?? ""
        if let current = try? await cloudTimeline(path: path, current: now, cloud: cloud).first { return HistoryItem(cloud: current) }
        let root = store.vault.root
        return await Task.detached(priority: .utility) { NoteGit.history(of: path, in: root, limit: 1) }.value.first.map(Self.init(git:))
    }

    /// Kore Cloud's timeline of the note, its current text first; empty with Kore Cloud off.
    @MainActor
    private static func cloudTimeline(path: String, current: String, cloud: KoreCloudSync?) async throws -> [NoteVersionEntry] {
        if VersionsDemo.on {
            return NoteVersions.timeline(history: VersionsDemo.history(path: path, current: current), current: current,
                                         devices: VersionsDemo.devices, me: VersionsDemo.me)
        }
        guard let cloud, let client = cloud.client else { return [] }
        async let history = client.history(path: path)
        async let devices = client.devices()
        let found = try await history
        let known = (try? await devices)?.devices ?? []
        let me = VersionsSelf(cloud.access)
        return await Task.detached(priority: .userInitiated) {
            NoteVersions.timeline(history: found, current: current, devices: known, me: me)
        }.value
    }

    init(cloud entry: NoteVersionEntry) {
        var agent: String?
        if case .agent(let name) = entry.writer { agent = name }
        self.init(id: "cloud:" + entry.id, date: entry.date, who: agent ?? Self.owner, agent: agent != nil, summary: entry.summary,
                  writer: entry.writer, text: entry.source, writtenAt: entry.writtenAt)
    }

    init(git version: NoteVersion) {
        self.init(id: "git:" + version.commit, date: version.date, who: version.agent ?? (version.author.isEmpty ? Self.owner : version.author),
                  agent: version.agent != nil, summary: version.summary + ", from the backup", commit: version.commit)
    }

    /// Its row's name: "Now", "This Mac", "iPhone", "Claude".
    var title: String { isNow ? "Now" : writer?.label ?? who }

    /// Who and where in the bar: "on your iPhone", "by Claude"; nil when Kore Cloud never knew.
    var phrase: String? { isNow ? summary : writer.map(\.phrase) ?? "by \(who)" }

    /// The device it was written on; a clock when only its time is known.
    var icon: String {
        if isNow { return "Sym-laptop" }
        guard case .device(_, let kind, _) = writer else { return "History" }
        return kind == "iphone" ? "Sym-smartphone" : kind == "ipad" ? "Sym-tablet" : "Sym-laptop"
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
        store.note(at: path)?.displayTitle ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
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
                            Text("Kore Cloud didn’t answer. Only versions from the backup are here.")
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
            if history?.items.contains(where: { $0.writer != nil }) == true {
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
