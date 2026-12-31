import Foundation

/// One version in the list: the note as it is now, or one kept by Kore Cloud or by Git.
struct HistoryItem: Identifiable, Sendable {
    let id: String
    let date: Date
    let source: Source
    let summary: String
    var text = ""
    /// The backup's commit with this text.
    var commit: String? = nil
    /// Kore Cloud's ISO time, for the reason a restore gives.
    var writtenAt: String? = nil

    /// Where it is kept, with who wrote it as far as that place knows.
    enum Source: Sendable {
        /// The note as it is now.
        case now
        case cloud(VersionWriter)
        case git(author: String, agent: String?)
    }

    static let nowID = "now"
    var isNow: Bool { if case .now = source { true } else { false } }
    var isFromCloud: Bool { if case .cloud = source { true } else { false } }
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

/// A note's versions, newest first, and whether some are left out: Kore Cloud
/// didn't answer, or the backup couldn't be read.
struct NoteHistory: Sendable {
    /// The note as it is now, over what is kept.
    let items: [HistoryItem]
    let cloudFailed: Bool
    let backupFailed: Bool
    var kept: ArraySlice<HistoryItem> { items.dropFirst() }

    init(now: String, kept: [HistoryItem], cloudFailed: Bool, backupFailed: Bool = false, at date: Date = Date()) {
        items = [HistoryItem(id: HistoryItem.nowID, date: date, source: .now, summary: "The note as it is now", text: now)]
            + Self.told(kept.sorted { $0.date > $1.date })
        self.cloudFailed = cloudFailed
        self.backupFailed = backupFailed
    }

    /// Kore Cloud and the backup keep the same text minutes apart: it is one
    /// version, and Kore Cloud's, which knows the device it came from.
    private static func told(_ kept: [HistoryItem]) -> [HistoryItem] {
        kept.reduce(into: []) { told, item in
            guard var last = told.last, last.text == item.text, last.isFromCloud != item.isFromCloud else { return told.append(item) }
            if last.isFromCloud { last.commit = item.commit } else { last = item; last.commit = told.last?.commit }
            told[told.count - 1] = last
        }
    }

    /// Nothing is kept yet, for all anyone knows.
    var isEmpty: Bool { kept.isEmpty && failure == nil }

    /// What to say when some are left out.
    var failure: String? {
        let backup = "Some versions in the backup couldn’t be read."
        guard cloudFailed else { return backupFailed ? backup : nil }
        guard !backupFailed else { return "Kore Cloud didn’t answer. " + backup }
        return kept.isEmpty ? "Kore Cloud didn’t answer." : "Kore Cloud didn’t answer. Only versions from the backup are here."
    }

    /// The versions `filter` keeps, by day.
    func days(_ filter: HistoryFilter) -> [(label: String, items: [HistoryItem])] {
        var out: [(label: String, items: [HistoryItem])] = []
        for item in items where filter.keeps(item) {
            let label = NoteVersions.dayLabel(item.date)
            if out.last?.label == label { out[out.count - 1].items.append(item) } else { out.append((label, [item])) }
        }
        return out
    }

    /// The version `by` rows under `id` among those `filter` keeps, the first
    /// or the last past an end. One the filter leaves out steps to the first.
    func next(to id: HistoryItem.ID?, by: Int, in filter: HistoryFilter) -> HistoryItem.ID? {
        let shown = items.filter(filter.keeps)
        guard let at = shown.firstIndex(where: { $0.id == id }) else { return shown.first?.id }
        return shown[max(0, min(shown.count - 1, at + by))].id
    }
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
        async let git = Task.detached(priority: .userInitiated) {
            let versions = NoteGit.history(of: path, in: root, limit: 50), texts = GitBackup.texts(Set(versions.compactMap(\.blob)), in: root) ?? [:]
            // One that deletes the note has no text to miss.
            let read = versions.filter { $0.blob != nil }.map { version in version.blob.flatMap { texts[$0] }.map { HistoryItem(git: version, text: $0) } }
            return (items: read.compactMap { $0 }, failed: read.contains { $0 == nil })
        }.value
        var kept: [HistoryItem] = [], failed = false
        do {
            kept = try await cloudTimeline(path: path, current: now, cloud: cloud).filter { !$0.isCurrent }.map(Self.init(cloud:))
        } catch { failed = true }
        let backup = await git
        return NoteHistory(now: now, kept: kept + backup.items, cloudFailed: failed, backupFailed: backup.failed)
    }

    /// Who wrote the note's current text, and when: Kore Cloud's live
    /// version, else the newest commit; nil with neither.
    @MainActor
    static func lastEdit(path: String, store: VaultStore, cloud: KoreCloudSync?) async -> HistoryItem? {
        let now = (try? store.vault.read(path)) ?? ""
        if let current = try? await cloudTimeline(path: path, current: now, cloud: cloud).first { return HistoryItem(cloud: current) }
        let root = store.vault.root
        return await Task.detached(priority: .utility) { NoteGit.history(of: path, in: root, limit: 1) }.value.first.map { HistoryItem(git: $0, text: now) }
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
        self.init(id: "cloud:" + entry.id, date: entry.date, source: .cloud(entry.writer), summary: entry.summary,
                  text: entry.source, writtenAt: entry.writtenAt)
    }

    init(git version: NoteVersion, text: String) {
        self.init(id: "git:" + version.commit, date: version.date, source: .git(author: version.author, agent: version.agent),
                  summary: version.summary + ", from the backup", text: text, commit: version.commit)
    }

    private var agentName: String? {
        switch source {
        case .cloud(.agent(let name)): name
        case .git(_, let agent): agent
        case .now, .cloud: nil
        }
    }

    var agent: Bool { agentName != nil }

    /// The same for all one writer wrote in one place: an agent, a device, a name in the backup.
    var writerKey: String {
        if let agentName { return ActivityAuthor.agent(agentName).key }
        return switch source {
        case .now: "now"
        case .cloud(let writer): writer.label
        case .git(let author, _): "git:" + author
        }
    }

    /// "Claude", "Ada".
    var who: String {
        if case .git(let author, nil) = source, !author.isEmpty { return author }
        return agentName ?? Self.owner
    }

    /// Its row's name: "Now", "This Mac", "iPhone", "Claude".
    var title: String {
        switch source {
        case .now: "Now"
        case .cloud(let writer): writer.label
        case .git: who
        }
    }

    /// Who and where in the bar: "on your iPhone", "by Claude"; nil when Kore Cloud never knew.
    var phrase: String? {
        switch source {
        case .now: summary
        case .cloud(let writer): writer.phrase
        case .git: "by \(who)"
        }
    }

    /// The device it was written on; a clock when only its time is known.
    var icon: String {
        switch source {
        case .now: "Sym-laptop"
        case .cloud(.device(_, "iphone", _)): "Sym-smartphone"
        case .cloud(.device(_, "ipad", _)): "Sym-tablet"
        case .cloud(.device): "Sym-laptop"
        case .cloud, .git: "History"
        }
    }

    /// "Today, 11:02am", "Yesterday, 6:47pm", "Dec 9, 10:05am".
    var moment: String { "\(NoteVersions.dayLabel(date)), \(NoteVersions.clock(date))" }
}
