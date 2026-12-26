import SwiftUI

/// Settings > Sync: how this vault stands, what needs the person, the
/// devices and Kore Cloud (SyncCloudSection.swift), then the backups
/// (SettingsBackup.swift).
struct SyncSettings: View {
    @Environment(MacSession.self) private var session

    var body: some View {
        SyncStatusRow(cloud: session.cloud)
        if let cloud = session.cloud, case .paused(let held) = cloud.status {
            HeldDeletions(held: held) { cloud.confirmDeletions() }
        }
        if let store = session.store { ReviewSections(store: store, cloud: session.cloud) }
        if let cloud = session.cloud {
            KoreCloudSection(cloud: cloud)
        } else {
            SettingsSection("Kore Cloud") { SettingsNote("Open a vault to sync it.") }
        }
        GitBackupSection()
        BackupSection()
    }
}

/// How sync stands, in a few words, and the button that runs it now.
private struct SyncStatusRow: View {
    let cloud: KoreCloudSync?
    @Environment(MacSession.self) private var session

    private struct Standing {
        let icon: String
        var tone = MacTokens.textSecondary
        let headline: String
        let detail: String
    }

    var body: some View {
        let standing = standing
        HStack(spacing: 14) {
            KoreIcon(name: standing.icon, size: 20).foregroundStyle(standing.tone)
                .frame(width: 44, height: 44)
                .background(Circle().fill(MacTokens.surfaceHover))
            VStack(alignment: .leading, spacing: 1) {
                Text(standing.headline).font(MacTokens.font(MacTokens.textBase, .medium)).foregroundStyle(MacTokens.text)
                Text(standing.detail).font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let cloud, cloud.connected {
                if cloud.status == .needsDeviceVault {
                    SettingsButton(title: "Open a vault on this Mac…", kind: .soft) { session.chooseVault() }
                } else {
                    SettingsButton(title: "Sync now", kind: .soft, disabled: session.koreAppRunning || cloud.status == .syncing) { cloud.syncSoon(force: true) }
                }
            }
        }
        .padding(.bottom, SettingsMetrics.sectionGap)
    }

    private var standing: Standing {
        let off = Standing(icon: "CloudOff", headline: "Sync is off", detail: "Your notes are only on this Mac.")
        guard let cloud, cloud.connected else { return off }
        if session.koreAppRunning {
            return Standing(icon: "Cloud", headline: "Sync is on", detail: "Kore T, the older app, is open and syncing this Mac, so Kore waits for it to quit.")
        }
        switch cloud.status {
        case .off: return off
        case .syncing: return Standing(icon: "Refresh", tone: MacTokens.accent, headline: "Syncing…", detail: "\(Self.notes(cloud.notesInSync)) in sync so far.")
        case .synced(let at):
            let done = "\(Self.notes(cloud.notesInSync)), synced \(RelativeDay.recency(at).lowercased())"
            // In sync, but with notes still to look at (Needs review, Not uploaded below): not all is well yet.
            let waiting = (session.store.map { $0.conflicts.count + $0.duplicateIDs.count } ?? 0) + cloud.notUploaded.count
            return waiting == 0 ? Standing(icon: "CheckCircle", tone: MacTokens.success, headline: "Everything is in sync", detail: done)
                : needsYou("Needs review", "\(done). \(waiting == 1 ? "One needs" : "\(waiting) need") you.")
        case .needsDeviceVault: return needsYou("Sync needs a look", "This vault is in iCloud Drive, and Kore Cloud never syncs an iCloud folder. Open a folder on this Mac to sync it.")
        case .offline: return Standing(icon: "CloudOff", headline: "Offline for now", detail: "Your changes wait on this Mac and sync once it is back online.")
        case .failed(let why): return needsYou("Sync needs a look", "Kore Cloud answered with an error: \(why)")
        case .paused(.incoming(let deleted, let tracked, _)):
            return needsYou("Sync is paused", "Kore Cloud would delete \(deleted) of \(tracked) notes here. Nothing is deleted until you say so.")
        case .paused(.outgoing(let deleted, let tracked, _)):
            return needsYou("Sync is paused", "This Mac would delete \(deleted) of \(tracked) notes in Kore Cloud. Nothing is deleted until you say so.")
        }
    }

    private func needsYou(_ headline: String, _ detail: String) -> Standing {
        Standing(icon: "AlertTriangle", tone: MacTokens.warning, headline: headline, detail: detail)
    }

    private static func notes(_ count: Int) -> String { count == 1 ? "1 note" : "\(count) notes" }
}

/// The notes a paused mass deletion is about, so what would go is seen
/// before Delete them anyway: five at first.
private struct HeldDeletions: View {
    let title: String
    let paths: [String]
    let confirm: () -> Void
    @State private var expanded = false

    init(held: CloudSyncEngine.Paused, confirm: @escaping () -> Void) {
        switch held {
        case .incoming(_, _, let paths):
            title = "Would be deleted here"
            self.paths = paths
        case .outgoing(_, _, let paths):
            title = "Would be deleted in Kore Cloud"
            self.paths = paths
        }
        self.confirm = confirm
    }

    var body: some View {
        let sorted = paths.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let shown = expanded ? sorted : Array(sorted.prefix(5))
        SettingsSection(title) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(shown, id: \.self) { path in
                    let place = ListedNote(path)
                    HStack(spacing: MacTokens.space3) {
                        Text(place.name).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1).layoutPriority(1)
                        Spacer(minLength: 0)
                        Text(place.folder).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .padding(.horizontal, SettingsMetrics.inset)
                    .frame(height: MacTokens.rowSingle)
                    .help(path)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Notes that would be deleted")
            if sorted.count > shown.count {
                SettingsForm { SettingsButton(title: "Show all \(sorted.count)", kind: .link) { expanded = true } }
            }
            LabeledRow("Did you delete them yourself?") {
                SettingsButton(title: "Delete them anyway", kind: .removal, action: confirm)
            }
        }
    }
}

/// A note as a list names it: its name, and its folder ("" at the vault's root).
private struct ListedNote {
    let name: String
    let folder: String

    init(_ path: String) {
        let path = path as NSString
        name = (path.lastPathComponent as NSString).deletingPathExtension
        folder = path.deletingLastPathComponent
    }
}

/// What sync left for the person: notes with both versions marked, notes
/// renamed differently on two devices, and what Kore Cloud refused, each
/// opening its note.
private struct ReviewSections: View {
    let store: VaultStore
    let cloud: KoreCloudSync?
    @Environment(MacSession.self) private var session

    private struct Row: Identifiable {
        let path: String
        let detail: String
        var id: String { path + detail }
    }

    var body: some View {
        let review = store.conflicts.map { Row(path: $0.path, detail: "Edited on two devices at once. Open it to choose what to keep.") }
            + store.duplicateIDs.flatMap { fork in
                fork.paths.map { Row(path: $0, detail: "One of \(fork.paths.count) copies renamed on two devices.") }
            }
        if !review.isEmpty { section("Needs review", review) }
        let waiting = (cloud?.notUploaded ?? [:]).map { Row(path: $0.key, detail: CloudRefusal.words($0.value)) }
        if !waiting.isEmpty {
            section("Not uploaded", waiting, footer: "Kore Cloud didn’t take these. They stay on this Mac, and each sync sends them again.")
        }
    }

    private func section(_ title: String, _ rows: [Row], footer: String? = nil) -> some View {
        SettingsSection(title, footer: footer) {
            ForEach(rows.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }) { row in
                if row.path.hasSuffix(".md") {
                    SettingsLinkRow(ListedNote(row.path).name, row.detail, action: { open(row.path) }) { KoreIcon(name: "Note", size: 16).foregroundStyle(MacTokens.textSecondary) }
                        .help(row.path)
                } else {
                    LabeledRow((row.path as NSString).lastPathComponent, row.detail, tile: { KoreIcon(name: "Paperclip", size: 16).foregroundStyle(MacTokens.textSecondary) }) { EmptyView() }
                        .help(row.path)
                }
            }
        }
    }

    private func open(_ path: String) {
        session.showsSettings = false
        session.go(.note(path))
    }
}
