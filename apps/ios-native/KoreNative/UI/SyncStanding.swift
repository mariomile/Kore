import SwiftUI

/// The top of the Sync page: whether everything is in sync, Sync now, and
/// under it what waits for the person, the notes a paused deletion would take.
struct SyncStanding: View {
    /// What carries the vault, if anything does.
    let method: SyncMethod?

    @Environment(KoreCloudSync.self) private var cloud
    @Environment(GitHubSync.self) private var github
    @Environment(VaultSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var moveFailure: String?

    var body: some View {
        let state = overview
        VStack(alignment: .leading, spacing: Tokens.space6) {
            headline(state)
            if cloud.status == .needsDeviceVault {
                KoreFootedSection {
                    KoreButtonRow(row: KoreRow(title: "Move notes to this iPhone", tint: Tokens.accent)) {
                        do { try session.moveCloudToDevice() } catch { moveFailure = error.localizedDescription }
                    }
                    .accessibilityIdentifier("sync-move-to-device")
                } footer: {
                    if let moveFailure { Text(moveFailure).foregroundStyle(Color(token: Tokens.destructive)) }
                }
            }
            if let held = state.held { HeldDeletionSection(held: held, confirm: confirmDeletions) }
        }
    }

    /// The state in a line, its words fresh every half minute.
    private func headline(_ state: SyncOverview) -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            HStack(spacing: Tokens.space3) {
                ZStack {
                    Circle().fill(state.tone.wash)
                    SpinningIcon(name: state.tone.icon, size: 22, spins: state.tone == .syncing).foregroundStyle(state.tone.ink)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.headline).font(.kore(.headline)).foregroundStyle(Color(token: Tokens.text))
                        .accessibilityIdentifier("sync-headline")
                    Text(detail(state))
                        .font(.kore(.control))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .accessibilityIdentifier("sync-detail")
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if method != nil, cloud.status != .needsDeviceVault { syncNow(busy: state.tone == .syncing) }
            }
            .accessibilityElement(children: .contain)
        }
        .padding(.horizontal, KoreLayout.cardContent)
    }

    private func syncNow(busy: Bool) -> some View {
        Button {
            switch method {
            case .koreCloud: cloud.syncSoon(force: true)
            case .github: github.syncSoon()
            case nil: break
            }
        } label: {
            Text("Sync now")
                .font(.kore(.control, .medium))
                .foregroundStyle(Color(token: Tokens.text))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Tokens.space4)
                .frame(minHeight: 36)
                .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                .frame(minHeight: KoreLayout.target)
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(busy)
        .opacity(busy ? 0.5 : 1)
    }

    private func confirmDeletions() {
        switch method {
        case .koreCloud: cloud.confirmDeletions()
        case .github: github.confirmDeletions()
        case nil: break
        }
    }

    private var overview: SyncOverview {
        switch method {
        case .koreCloud: SyncOverview(cloud.status).reviewing(!store.conflicts.isEmpty || !cloud.notUploaded.isEmpty)
        case .github: SyncOverview(github.status, lastSyncedAt: github.lastSyncedAt).reviewing(!store.conflicts.isEmpty)
        // iCloud Drive carries the vault by itself: nothing to connect, nothing off.
        case nil: SyncOverview(tone: session.icloud == nil ? .off : .on)
        }
    }

    /// The words under the headline: the state's own, or how many notes are in sync and since when.
    private func detail(_ overview: SyncOverview) -> String {
        if let message = overview.message { return message }
        guard let method else {
            if session.icloud != nil { return "With iCloud Drive, on your Apple devices." }
            return session.entry?.storage == .picked ? "Your notes are in a folder you chose in Files." : "Your notes are only on this iPhone."
        }
        let step = method == .koreCloud ? cloud.step : github.step
        if overview.tone == .syncing, let step { return step.detail }
        guard let last = overview.lastChangeAt else { return "With \(method.name)" }
        let count = method == .koreCloud ? cloud.notesInSync : store.notes.count
        return "\(noteCountLabel(count)), \(last.formatted(.relative(presentation: .named)))"
    }
}

/// The notes a paused mass deletion is about, so what would go is seen before
/// Delete them anyway: eight at first.
private struct HeldDeletionSection: View {
    let held: HeldDeletion
    let confirm: () -> Void
    @State private var asking = false
    @State private var expanded = false

    private static let first = 8

    var body: some View {
        KoreSection(label: held.title, footer: held.promise) {
            if !held.paths.isEmpty {
                let shown = expanded ? held.paths : Array(held.paths.prefix(Self.first))
                LazyVStack(spacing: 0) {
                    ForEach(shown, id: \.self) { path in
                        let file = path as NSString
                        HStack(spacing: Tokens.space2) {
                            Text(HeldDeletion.isNote(path) ? (file.lastPathComponent as NSString).deletingPathExtension : file.lastPathComponent)
                                .font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).layoutPriority(1)
                            Text(file.deletingLastPathComponent)
                                .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary)).truncationMode(.middle)
                            Spacer(minLength: 0)
                        }
                        .lineLimit(1)
                        .frame(minHeight: KoreLayout.rowSingle)
                        .padding(.horizontal, Tokens.rowPadding)
                        .accessibilityElement(children: .combine)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("sync-held-paths")
                if shown.count < held.paths.count {
                    KoreButtonRow(row: KoreRow(title: "Show all \(held.paths.count.formatted())", tint: Tokens.accent)) { expanded = true }
                }
            }
            KoreButtonRow(row: KoreRow(title: "Delete them anyway", tint: Tokens.destructive), role: .destructive) { asking = true }
                .confirmationDialog("Delete these \(held.things)?", isPresented: $asking, titleVisibility: .visible) {
                    Button("Delete", role: .destructive, action: confirm)
                } message: { Text(held.promise) }
        }
    }
}

/// A deletion sync stopped before: how many, of how many, and which ones.
private struct HeldDeletion {
    let deleted: Int
    let tracked: Int
    /// Every note it would take, to check before saying yes; GitHub counts files and names none.
    var paths: [String] = []
    /// Where they would go from: nil for this iPhone.
    var away: String?
    var things = "notes"
    let promise: String

    static func isNote(_ path: String) -> Bool { (path as NSString).pathExtension.lowercased() == "md" }

    init(_ held: CloudSyncEngine.Paused) {
        switch held {
        case .incoming(let deleted, let tracked, let paths):
            (self.deleted, self.tracked, self.paths) = (deleted, tracked, paths)
            promise = "They go to the vault’s trash, where you can still get them back."
        case .outgoing(let deleted, let tracked, let paths):
            (self.deleted, self.tracked, self.paths) = (deleted, tracked, paths)
            away = "in Kore Cloud and on your other devices"
            promise = "Kore Cloud keeps deleted notes for 12 months, in Recently deleted."
        }
        if !paths.allSatisfy(Self.isNote) { things = "files" }
    }

    init(_ held: GitHubSyncEngine.Paused) {
        things = "files"
        switch held {
        case .incoming(let deleted, let tracked):
            (self.deleted, self.tracked) = (deleted, tracked)
            promise = "They go to the vault’s trash, where you can still get them back."
        case .outgoing(let deleted, let tracked):
            (self.deleted, self.tracked) = (deleted, tracked)
            away = "on GitHub"
            promise = "GitHub keeps deleted files in the repository’s history."
        }
    }

    var title: String {
        ["\(deleted.formatted()) of \(tracked.formatted()) \(things) would be deleted", away].compactMap { $0 }.joined(separator: " ")
    }
}

/// One line of state, the same whatever carries the vault (`SyncOverviewStatus`).
private struct SyncOverview {
    enum Tone {
        case inSync, review, syncing, offline, paused, error, on, off

        var icon: String {
            switch self {
            case .inSync: "CheckCircle"
            case .syncing: "Refresh"
            case .offline: "CloudOff"
            case .review, .paused, .error: "AlertTriangle"
            case .on: "Cloud"
            case .off: "CloudOff"
            }
        }

        var ink: Color {
            switch self {
            case .inSync: Color(token: Tokens.success)
            case .syncing: Color(token: Tokens.accent)
            case .review, .paused: Color(token: Tokens.warning)
            case .error: Color(token: Tokens.destructive)
            case .offline, .on, .off: Color(token: Tokens.textSecondary)
            }
        }

        var wash: Color {
            switch self {
            case .inSync: Color(token: Tokens.success).opacity(0.14)
            case .syncing: Color(token: Tokens.accentSoft)
            case .review, .paused: Color(token: Tokens.warning).opacity(0.14)
            case .error: Color(token: Tokens.destructive).opacity(0.14)
            case .offline, .on, .off: Color(token: Tokens.surfaceActive)
            }
        }
    }

    let tone: Tone
    var lastChangeAt: Date?
    var message: String?
    var held: HeldDeletion?

    var headline: String {
        switch tone {
        case .inSync: "Everything is in sync"
        case .review: "Needs review"
        case .syncing: "Syncing…"
        case .offline: "Offline for now"
        case .paused: "Sync is paused"
        case .error: "Sync needs a look"
        case .on: "Sync is on"
        case .off: "Sync is off"
        }
    }

    init(tone: Tone, lastChangeAt: Date? = nil, message: String? = nil, held: HeldDeletion? = nil) {
        self.tone = tone
        self.lastChangeAt = lastChangeAt
        self.message = message
        self.held = held
    }

    /// Kore Cloud's state. Just on before its first cycle: nothing more is claimed.
    init(_ status: KoreCloudSync.Status) {
        switch status {
        case .off: self.init(tone: .on)
        case .syncing: self.init(tone: .syncing)
        case .synced(let date): self.init(tone: .inSync, lastChangeAt: date)
        case .offline(let message): self.init(tone: .offline, message: message)
        case .failed(let message): self.init(tone: .error, message: message)
        case .needsDeviceVault:
            self.init(tone: .paused, message: "This vault is in iCloud Drive, which Kore Cloud doesn’t sync: iOS can take notes off this iPhone at any time. Move your notes to this iPhone and Kore Cloud fills them in. The iCloud folder stays as it is.")
        case .paused(let held): self.init(tone: .paused, message: Self.nothingDeleted, held: HeldDeletion(held))
        }
    }

    /// GitHub's state.
    init(_ status: GitHubSync.Status, lastSyncedAt: Date?) {
        switch status {
        case .idle: self.init(tone: lastSyncedAt == nil ? .on : .inSync, lastChangeAt: lastSyncedAt)
        case .syncing: self.init(tone: .syncing)
        case .offline(let message): self.init(tone: .offline, message: message)
        case .failed(_, let message): self.init(tone: .error, message: message)
        case .paused(let held): self.init(tone: .paused, message: Self.nothingDeleted, held: HeldDeletion(held))
        }
    }

    private static let nothingDeleted = "Nothing has been deleted."

    /// In sync, but with notes that still wait for the person: not all is well yet.
    func reviewing(_ needed: Bool) -> SyncOverview {
        needed && tone == .inSync ? SyncOverview(tone: .review, lastChangeAt: lastChangeAt) : self
    }
}

/// A Kore icon that turns while something is moving, and holds still when
/// the person asked for less motion.
private struct SpinningIcon: View {
    let name: String
    let size: CGFloat
    let spins: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || !spins)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
            KoreIcon(name: name, size: size)
                .rotationEffect(.degrees(spins && !reduceMotion ? turn * 360 : 0))
        }
    }
}
