import AppKit
import SwiftUI

/// Settings > Sync (Tauri's sync-overview-section.tsx, kore-cloud-section.tsx,
/// sync-section.tsx): the state at a glance and the way this vault syncs,
/// Kore Cloud with its devices and space, then backups.
struct SyncSettings: View {
    @Environment(MacSession.self) private var session

    var body: some View {
        SettingsSection("Status") {
            VStack(alignment: .leading, spacing: MacTokens.space5) {
                StatusHero(cloud: session.cloud)
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    Text("Sync with").font(MacTokens.font(13, .medium)).foregroundStyle(MacTokens.textMuted)
                    HStack(spacing: MacTokens.space2) {
                        MethodTile(name: "Kore Cloud", note: "Instant", icon: "Cloud", active: session.cloud?.connected == true)
                        MethodTile(name: "GitHub", note: GitBackup.shared.remote == nil ? "No repository" : "Backup",
                                   icon: "GithubMark", active: GitBackup.shared.state != .off, enabled: GitBackup.shared.remote != nil)
                        MethodTile(name: "iCloud Drive", note: "Off with Kore Cloud", icon: "ICloudMark", active: false, enabled: false)
                    }
                }
            }
            .padding(MacTokens.space4)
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

/// Git backup (Tauri's sync-section.tsx for a GitHub vault): the switch,
/// the remote, the state, and Back up now.
private struct GitBackupSection: View {
    @State private var backup = GitBackup.shared
    @State private var on = GitBackup.enabled
    @State private var connecting = false
    @State private var signedIn = GitHubAuth.saved != nil

    var body: some View {
        Group {
            if let remote = backup.remote {
                connected(remote)
            } else {
                SettingsSection("GitHub backup") {
                    LabeledRow("Back up to GitHub", "A private repository keeps every version of every note. Kore commits a minute after you stop typing and pushes.") {
                        SettingsButton(title: "Connect GitHub…", icon: "GithubMark", kind: .primary) { connecting = true }
                            .accessibilityIdentifier("settings.connectGitHub")
                    }
                    if signedIn { signOutRow }
                }
            }
        }
        .koreDialog(isPresented: $connecting) {
            ConnectGitHubSheet { connecting = false; on = true; signedIn = GitHubAuth.saved != nil }
        }
    }

    private var signOutRow: some View {
        LabeledRow("GitHub account", "Signed in to GitHub. Sign out to connect a different account.") {
            SettingsButton(title: "Sign out of GitHub…") {
                let alert = NSAlert()
                alert.messageText = "Sign out of GitHub?"
                alert.informativeText = "Removes the GitHub token from this machine. Backups stop until you connect again; the repository and its history stay."
                alert.addButton(withTitle: "Sign out")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                GitHubAuth.saved = nil
                signedIn = false
            }
        }
    }

    @ViewBuilder private func connected(_ remote: String) -> some View {
            SettingsSection("GitHub backup") {
                SettingsSwitch("Back up to GitHub", "Every change is committed a minute after you stop typing and pushed to \(Self.short(remote)). Kore Cloud stays the way your devices sync.", isOn: $on)
                    .onChange(of: on) {
                        GitBackup.enabled = on
                        if on { backup.soon(delay: 0) }
                    }
                if on {
                    LabeledRow("Last backup", detail) {
                        HStack(spacing: MacTokens.space2) {
                            if let url = Self.webURL(remote) {
                                SettingsButton(title: "Open GitHub repo", icon: "ExternalLink") { NSWorkspace.shared.open(url) }
                            }
                            SettingsButton(title: backup.state == .saving ? "Backing up…" : "Back up now", icon: "Refresh",
                                           disabled: backup.state == .saving) { Task { await backup.cycle() } }
                        }
                    }
                    if case .paused = backup.state {
                        LabeledRow("Deletions held back", "Back up anyway sends the deletions to GitHub. Its history still keeps every note.") {
                            SettingsButton(title: "Back up anyway", kind: .danger) { Task { await backup.cycle(allowDeletions: true) } }
                        }
                    }
                    if case .failed = backup.state {
                        LabeledRow("Connect again", "Sign in again or point the vault at another repository.") {
                            SettingsButton(title: "Connect GitHub…", icon: "GithubMark") { connecting = true }
                        }
                    }
                }
                if signedIn { signOutRow }
            }
    }

    private var detail: String {
        switch backup.state {
        case .off: "Off"
        case .saving: "Backing up now"
        case .offline(let why), .paused(let why), .failed(let why): why
        case .idle: backup.lastBackup.map { "Up to date, " + $0.formatted(.relative(presentation: .named)) } ?? "Up to date"
        }
    }

    /// The repository's page, for a GitHub remote.
    static func webURL(_ remote: String) -> URL? {
        let path = short(remote)
        return path.hasPrefix("github.com/") ? URL(string: "https://" + path) : nil
    }

    /// `github.com/owner/repo` from any remote spelling.
    static func short(_ remote: String) -> String {
        var text = remote.replacingOccurrences(of: "git@github.com:", with: "github.com/")
        for prefix in ["https://", "http://", "ssh://git@"] where text.hasPrefix(prefix) { text = String(text.dropFirst(prefix.count)) }
        if text.hasSuffix(".git") { text = String(text.dropLast(4)) }
        if let at = text.firstIndex(of: "@"), text[..<at].contains(":") || !text[..<at].contains("/") { text = String(text[text.index(after: at)...]) }
        return text
    }
}

/// Tauri's SyncStatusHero: a round tone badge, the headline and one line.
private struct StatusHero: View {
    let cloud: KoreCloudSync?
    @Environment(MacSession.self) private var session

    var body: some View {
        let (icon, tone, headline, detail) = state
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    Circle().fill(tone.opacity(0.12))
                    KoreIcon(name: icon, size: 20).foregroundStyle(tone)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline).font(MacTokens.font(15, .semibold)).foregroundStyle(MacTokens.text)
                    Text(detail).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
            }
            if let cloud, case .paused(let held) = cloud.status {
                VStack(alignment: .leading, spacing: 10) {
                    switch held {
                    case .incoming(_, _, let paths), .outgoing(_, _, let paths): PausedDeletionList(paths: paths)
                    }
                    SettingsButton(title: "Delete them anyway", kind: .danger) { cloud.confirmDeletions() }
                }
                .padding(.leading, 58)
            }
            if cloud?.status == .needsDeviceVault {
                SettingsButton(title: "Open a vault on this Mac…") { session.chooseVault() }
                    .padding(.leading, 58)
            }
        }
    }

    private var state: (String, Color, String, String) {
        guard let cloud, cloud.connected else {
            return ("CloudOff", MacTokens.textMuted, "Sync is off", "Your notes stay on this device. Pick a way to sync below.")
        }
        if session.koreAppRunning {
            return ("Cloud", MacTokens.textMuted, "Sync is on", "Kore T, the older app, is open and syncing this Mac, so Kore waits for it to quit.")
        }
        switch cloud.status {
        case .off: return ("CloudOff", MacTokens.textMuted, "Sync is off", "Your notes stay on this device. Pick a way to sync below.")
        case .syncing: return ("Refresh", MacTokens.accent, "Syncing…", "\(cloud.notesInSync) notes in sync so far.")
        case .synced(let at):
            // In sync, but with notes still to look at (Needs review, Not uploaded below): not all is well yet.
            let review = (session.store.map { !$0.conflicts.isEmpty || !$0.duplicateIDs.isEmpty } ?? false) || !cloud.notUploaded.isEmpty
            return (review ? "AlertTriangle" : "CheckCircle", review ? MacTokens.warning : MacTokens.success, review ? "Needs review" : "Everything is in sync",
                    "\(cloud.notesInSync) notes, last synced \(RelativeDay.recency(at).lowercased()).")
        case .needsDeviceVault: return ("AlertTriangle", MacTokens.warning, "Sync needs a look", "This vault is in iCloud Drive, and Kore Cloud never syncs an iCloud folder. Open a folder on this Mac to sync it.")
        case .offline: return ("CloudOff", MacTokens.textMuted, "Offline for now", "Your changes wait on this Mac and sync once it is back online.")
        case .failed(let why): return ("AlertTriangle", MacTokens.warning, "Sync needs a look", "Kore Cloud answered with an error: \(why)")
        case .paused(let held):
            switch held {
            case .incoming(let deleted, let tracked, _): return ("AlertTriangle", MacTokens.warning, "Sync is paused", "Kore Cloud would delete \(deleted) of \(tracked) notes here. Nothing is deleted until you say so.")
            case .outgoing(let deleted, let tracked, _): return ("AlertTriangle", MacTokens.warning, "Sync is paused", "This Mac would delete \(deleted) of \(tracked) notes in Kore Cloud. Nothing is deleted until you say so.")
            }
        }
    }
}

/// What sync left for the person (Tauri's backup-section.tsx): notes with
/// both versions marked, notes renamed differently on two devices, and
/// what Kore Cloud refused, each opening its note.
private struct ReviewSections: View {
    let store: VaultStore
    let cloud: KoreCloudSync?
    @Environment(MacSession.self) private var session

    var body: some View {
        let review = store.conflicts.map { ReviewRow(path: $0.path, glyph: "AlertTriangle", detail: "Edited on two devices at once. Open it to choose what to keep.") }
            + store.duplicateIDs.flatMap { fork in
                fork.paths.map { ReviewRow(path: $0, glyph: "Copy", detail: "One of \(fork.paths.count) copies renamed on two devices") }
            }
        if !review.isEmpty {
            SettingsSection("Needs review") { ReviewList(rows: review, open: open).padding(MacTokens.space3) }
        }
        let waiting = (cloud?.notUploaded ?? [:]).map { ReviewRow(path: $0.key, glyph: "CloudOff", detail: CloudRefusal.words($0.value)) }
        if !waiting.isEmpty {
            SettingsSection("Not uploaded") {
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    ReviewList(rows: waiting, open: open)
                    Text("Kore Cloud didn’t take these. They stay on this Mac, and each sync sends them again.")
                        .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                }
                .padding(MacTokens.space3)
            }
        }
    }

    private func open(_ path: String) {
        guard path.hasSuffix(".md") else { return }
        session.showsSettings = false
        session.go(.note(path))
    }
}

private struct ReviewRow: Identifiable {
    let path: String
    let glyph: String
    let detail: String
    var id: String { path + detail }
}

/// Rows of notes to look at: name, folder and why, a click opens the note.
private struct ReviewList: View {
    let rows: [ReviewRow]
    let open: (String) -> Void
    @State private var hovered: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }) { row in
                let folder = (row.path as NSString).deletingLastPathComponent
                Button { open(row.path) } label: {
                    HStack(alignment: .top, spacing: MacTokens.space2) {
                        KoreIcon(name: row.glyph, size: 14).foregroundStyle(MacTokens.warning).padding(.top, MacTokens.space1 / 2)
                        VStack(alignment: .leading, spacing: MacTokens.space1 / 2) {
                            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                                Text(((row.path as NSString).lastPathComponent as NSString).deletingPathExtension)
                                    .font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text).lineLimit(1)
                                if !folder.isEmpty {
                                    Text(folder).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).lineLimit(1).truncationMode(.middle)
                                }
                            }
                            Text(row.detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, MacTokens.space3).padding(.vertical, MacTokens.space2)
                    .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(hovered == row.id ? MacTokens.surfaceActive : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? row.id : (hovered == row.id ? nil : hovered) }
                .help(row.path)
            }
        }
        .padding(MacTokens.space1)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
    }
}

/// The notes a paused mass deletion is about (Tauri's PausedDeletionList),
/// so what would go is seen before Delete them anyway: name, then folder,
/// five at first.
private struct PausedDeletionList: View {
    let paths: [String]
    @State private var expanded = false

    var body: some View {
        let sorted = paths.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let shown = expanded ? sorted : Array(sorted.prefix(5))
        if !sorted.isEmpty {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                PageScroll {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(shown, id: \.self) { path in
                            let folder = (path as NSString).deletingLastPathComponent
                            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                                Text(((path as NSString).lastPathComponent as NSString).deletingPathExtension)
                                    .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text).lineLimit(1)
                                    .layoutPriority(1)
                                if !folder.isEmpty {
                                    Text(folder).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                                        .lineLimit(1).truncationMode(.middle)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .help(path)
                        }
                    }
                    .padding(MacTokens.space1)
                }
                .frame(maxHeight: 288)
                .fixedSize(horizontal: false, vertical: !expanded)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MacTokens.surfaceHover))
                .accessibilityLabel("Notes that would be deleted")
                if sorted.count > shown.count {
                    SettingsButton(title: "Show all \(sorted.count)", icon: "ChevronDown", kind: .link) { expanded = true }
                }
            }
        }
    }
}

/// Tauri's SyncMethodTiles tile: logo, name, a short note; the active one lit.
private struct MethodTile: View {
    let name: String
    let note: String
    let icon: String
    let active: Bool
    var enabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                Circle().fill(active ? MacTokens.accentFill : MacTokens.surfaceActive)
                KoreIcon(name: icon, size: 18).foregroundStyle(active ? MacTokens.textOnAccent : MacTokens.text)
            }
            .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(MacTokens.font(MacTokens.textSm, .semibold))
                Text(active ? "On" : note).font(MacTokens.font(MacTokens.text2xs))
                    .foregroundStyle(active ? MacTokens.accentSoftText.opacity(0.8) : MacTokens.textMuted)
            }
        }
        .foregroundStyle(active ? MacTokens.accentSoftText : MacTokens.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(MacTokens.space3)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(active ? MacTokens.accentSoft : MacTokens.surface))
        .overlay(alignment: .topTrailing) {
            if active { KoreIcon(name: "Check", size: 16).foregroundStyle(MacTokens.accent).padding(MacTokens.space3) }
        }
        .opacity(enabled || active ? 1 : 0.6)
    }
}

/// Kore Cloud: set it up, join Kore's or pair with a link; then the devices
/// that sync, the space used, and the Kore Cloud this Mac set up.
private struct KoreCloudSection: View {
    let cloud: KoreCloudSync
    @Environment(MacSession.self) private var session
    @State private var link = ""
    @State private var joining = false
    @State private var problem: String?
    @State private var devices: CloudDevices?
    /// Kore (Tauri) keeps a Kore Cloud on this Mac (attributes only: no prompt).
    @State private var koreHasCloud = KoreAppCloud.available
    /// The Kore Cloud this Mac set up for this vault (owner entry), once connected.
    @State private var owner: KoreAppCloud.Owner?
    @State private var adding = false

    var body: some View {
        SettingsSection("Kore Cloud") {
            if cloud.connected {
                SettingsField("Devices", "Every device that syncs this vault through your Kore Cloud.") {
                    VStack(alignment: .leading, spacing: 0) {
                        if let devices {
                            ForEach(devices.devices) { device in
                                let mine = device.id == cloud.access?.deviceId
                                // The Mac that set Kore Cloud up holds the owner key: it alone adds and removes devices.
                                DeviceRow(device: device, mine: mine, onRemove: owner == nil || mine ? nil : { remove(device) })
                            }
                        } else {
                            Text("Loading…").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).frame(height: 44)
                        }
                        if owner != nil { AddDeviceRow { adding = true } }
                    }
                }
                if let storage = devices?.storage { SpaceMeter(storage: storage, files: devices?.files) }
                LabeledRow("Kore Cloud", cloud.access.map { "Connected to \($0.host)" }) {
                    HStack(spacing: MacTokens.space2) {
                        SettingsButton(title: "Sync now", icon: "Refresh", disabled: session.koreAppRunning) { cloud.syncSoon(force: true) }
                        SettingsButton(title: "Disconnect", kind: .danger) { cloud.disconnect() }
                    }
                }
                if let owner {
                    SettingsField("Your Kore Cloud", "Set up from this Mac in your own Cloudflare account. Agents reach your notes at this address even when this Mac is off.") {
                        KoreCloudOwnerRows(cloud: cloud, owner: owner) { self.owner = nil; koreHasCloud = false }
                    }
                }
            } else {
                if !koreHasCloud {
                    SettingsField("Set up Kore Cloud", "Keep “\(session.store?.vault.root.lastPathComponent ?? "this vault")” reachable by Claude, ChatGPT and other agents even when this Mac is off. It runs free in your own Cloudflare account, and Kore runs nothing. Notes sync both ways within seconds, and private notes never leave this Mac.") {
                        KoreCloudSetupField(cloud: cloud, onDone: { koreHasCloud = KoreAppCloud.available })
                    }
                }
                if koreHasCloud {
                    // Kore T set Kore Cloud up on this Mac: join it in one click.
                    SettingsField("Connect this Mac", "Joins the Kore Cloud that Kore T, the older app, set up on this Mac, as a device of its own. macOS asks once whether Kore may read Kore T’s key. Notes sync within seconds of every change, and private notes never leave this Mac.") {
                        SettingsButton(title: joining ? "Connecting…" : "Connect to Kore Cloud", icon: "Cloud", kind: .primary, disabled: joining) { joinKore() }
                    }
                }
                SettingsField("Or use a pairing link",
                              "Already have a Kore Cloud? From any Kore: Settings, Sync, Add iPhone, Copy link.") {
                    HStack(spacing: MacTokens.space2) {
                        SettingsTextField(placeholder: "kore://pair?…", text: $link, mono: true, width: 320)
                        SettingsButton(title: joining && !link.isEmpty ? "Connecting…" : "Connect", disabled: joining || link.isEmpty) { join() }
                    }
                }
            }
            if let problem {
                Text(problem).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, MacTokens.space4).padding(.bottom, MacTokens.space3)
            }
        }
        .koreDialog(isPresented: $adding) {
            if let owner {
                AddDeviceDialog(owner: owner, cloud: cloud, known: Set(devices?.devices.map(\.id) ?? [])) {
                    Task { devices = try? await cloud.devices() }
                }
            }
        }
        .task(id: cloud.connected) {
            guard cloud.connected else { devices = nil; owner = nil; return }
            if KoreAppCloud.available, let root = session.store?.vault.root {
                owner = KoreAppCloud.owner().flatMap { KoreAppCloud.sameRoot($0.vaultRoot, root) ? $0 : nil }
            }
            devices = try? await cloud.devices()
        }
    }

    private func remove(_ device: CloudDevice) {
        guard let owner else { return }
        Task {
            do {
                try await KoreAppCloud.removeDevice(device.id, owner)
                devices = try? await cloud.devices()
            } catch {
                problem = "Kore Cloud did not remove \(device.name). Try again in a moment."
            }
        }
    }

    private func join() {
        guard allowed() else { return }
        joining = true
        problem = nil
        Task {
            do {
                try await cloud.connect(link: link)
                link = ""
                session.resumeCloud()
            } catch {
                problem = "That link did not work. Make a new one in Kore and paste it here."
            }
            joining = false
        }
    }

    /// Kore's own Kore Cloud: a pairing code from its Worker, claimed here.
    private func joinKore() {
        guard allowed(), let root = session.store?.vault.root else { return }
        joining = true
        problem = nil
        Task {
            do {
                let made = try await KoreAppCloud.pairingLink(for: root)
                try await cloud.connect(link: made)
                session.resumeCloud()
            } catch let failure as KoreAppCloud.Problem {
                problem = failure.errorDescription
            } catch {
                problem = "Kore Cloud did not answer. Check the connection and try again."
            }
            joining = false
        }
    }

    /// Kore Cloud and iCloud Drive never carry the same vault (Mario, 2026-12-13).
    private func allowed() -> Bool {
        if let id = session.store?.vaultID, KoreCloudSync.isICloud(id) {
            problem = "This vault is in iCloud Drive. Kore Cloud syncs a folder on this Mac only: open one first."
            return false
        }
        return true
    }
}

private struct DeviceRow: View {
    let device: CloudDevice
    let mine: Bool
    /// Disconnects it, on the Mac with the owner key (Tauri's DeviceMenu).
    var onRemove: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            ZStack {
                Circle().fill(MacTokens.surfaceActive)
                KoreIcon(name: device.kind == "mac" ? "Monitor" : "Phone", size: 16).foregroundStyle(MacTokens.textSecondary)
            }
            .frame(width: 32, height: 32)
            Text(device.name).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text).lineLimit(1)
            Spacer()
            Text(mine ? "This device" : device.lastSeen.map { "Seen \(RelativeDay.recency($0).lowercased())" } ?? "")
                .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            if let onRemove {
                Menu {
                    Button("Disconnect", role: .destructive, action: onRemove)
                } label: {
                    KoreIcon(name: "MoreHorizontal", size: 16, spoken: "\(device.name) options").foregroundStyle(MacTokens.textSecondary).frame(width: 24, height: 24)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("\(device.name) options")
            }
        }
        .frame(minHeight: 44)
    }
}

/// Tauri's Add iPhone row under the devices: the accent, a round plus.
private struct AddDeviceRow: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space3) {
                ZStack {
                    Circle().fill(MacTokens.accentSoft)
                    KoreIcon(name: "Plus", size: 16)
                }
                .frame(width: 32, height: 32)
                Text("Add iPhone").font(MacTokens.font(MacTokens.textSm, .medium))
                Spacer()
            }
            .foregroundStyle(hovering ? MacTokens.accent.opacity(0.85) : MacTokens.accent)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
    }
}

/// Tauri's sync-storage-meter.tsx: how much of the free database is used.
private struct SpaceMeter: View {
    let storage: CloudDevices.Storage
    let files: CloudDevices.Files?

    /// From here the meter turns amber (Tauri's NEAR_FULL).
    private static let nearFull = 0.8

    /// The parts, darkest first: one accent in three tones.
    private static let parts: [(label: String, tone: Double, bytes: (CloudDevices.Storage.Parts) -> Int)] = [
        ("Notes", 1, \.notes), ("History", 0.55, \.history), ("Trash", 0.25, \.trash),
    ]

    var body: some View {
        let share = storage.limitBytes > 0 ? min(1, Double(storage.usedBytes) / Double(storage.limitBytes)) : 0
        let full = share >= Self.nearFull
        let ink = full ? MacTokens.warning : MacTokens.accentFill
        VStack(alignment: .leading, spacing: 10) {
            Meter(title: "Space used", used: storage.usedBytes, limit: storage.limitBytes, full: full,
                  segments: storage.parts.map { parts in Self.parts.map { (ink.opacity($0.tone), $0.bytes(parts)) }.filter { $0.1 > 0 } }
                      ?? [(ink, storage.usedBytes)])
            if let parts = storage.parts {
                HStack(spacing: MacTokens.space4) {
                    ForEach(Self.parts, id: \.label) { part in
                        HStack(spacing: 6) {
                            Circle().fill(ink.opacity(part.tone)).frame(width: 8, height: 8)
                            Text(part.label).foregroundStyle(MacTokens.textMuted)
                            Text(part.bytes(parts) > 0 ? Self.size(part.bytes(parts)) : "empty").monospacedDigit().foregroundStyle(MacTokens.text)
                        }
                    }
                }
                .font(MacTokens.font(MacTokens.textXs))
            }
            if let files {
                let fileShare = files.limitBytes > 0 ? min(1, Double(files.usedBytes) / Double(files.limitBytes)) : 0
                let filesFull = fileShare >= Self.nearFull
                Meter(title: "PDFs and images", used: files.usedBytes, limit: files.limitBytes, full: filesFull,
                      segments: files.usedBytes > 0 ? [(filesFull ? MacTokens.warning : MacTokens.accentFill, files.usedBytes)] : [])
                    .padding(.top, MacTokens.space1)
            }
            Text(note(full: full))
                .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, 14)
    }

    private func note(full: Bool) -> String {
        let plan = storage.plan == "paid" ? "Workers Paid on your Cloudflare."
            : "\(full ? "Almost full." : "Free on your Cloudflare.") Upgrade to Workers Paid and the limit grows to 10 GB by itself."
        let r2 = files == nil ? " PDFs and images sync once R2 file storage is on in your Cloudflare." : ""
        // Cloudflare's daily limits reset at midnight UTC.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let midnight = utc.nextDate(after: Date(), matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) ?? Date()
        return "\(plan)\(r2) A busy day can pause sync until \(midnight.formatted(date: .omitted, time: .shortened)), nothing is lost or charged."
    }

    /// One bar: its title and "used of limit" over the parts, side by side.
    private struct Meter: View {
        let title: String
        let used: Int
        let limit: Int
        let full: Bool
        let segments: [(Color, Int)]

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text)
                    Spacer()
                    Text("\(used > 0 ? SpaceMeter.size(used) : "0 MB") of \(SpaceMeter.size(limit))")
                        .font(MacTokens.font(MacTokens.textXs)).monospacedDigit()
                        .foregroundStyle(full ? MacTokens.warning : MacTokens.textMuted)
                }
                GeometryReader { proxy in
                    HStack(spacing: 2) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                            Capsule().fill(segment.0)
                                .frame(width: proxy.size.width * max(Double(segment.1) / Double(max(limit, 1)), 0.015))
                        }
                    }
                }
                .frame(height: 6)
                .background(Capsule().fill(MacTokens.surfaceActive))
                .clipShape(Capsule())
                .accessibilityElement()
                .accessibilityLabel(title)
                .accessibilityValue("\(SpaceMeter.size(used)) of \(SpaceMeter.size(limit))")
            }
        }
    }

    /// Cloudflare counts in binary units (its 500 MB is 500 × 1024²): "42 MB"
    /// below a gigabyte, "1.2 GB" from there, never "0 MB" for a used part.
    static func size(_ bytes: Int) -> String {
        let mb = 1024.0 * 1024, gb = mb * 1024
        if Double(bytes) >= gb { return "\((Double(bytes) / gb).formatted(.number.precision(.fractionLength(0...1)))) GB" }
        return "\(max(1, Int((Double(bytes) / mb).rounded()))) MB"
    }
}

/// Backup (Tauri's graph-backup-section.tsx): the whole vault, its saved
/// chats and its automations in a zip, and a zip opened back as a new vault
/// so nothing that exists is touched. Restore reads the Kore app's backups
/// too (`VaultBackup`).
private struct BackupSection: View {
    @Environment(MacSession.self) private var session
    @State private var working: String?
    @State private var message: String?

    var body: some View {
        SettingsSection("Backup") {
            SettingsField("Backup", "Export notes, saved chats, attachments and this vault’s automations to a zip file. Restore creates a new vault from a backup made here or in Kore T, the older app; existing files stay untouched.") {
                HStack(spacing: MacTokens.space2) {
                    SettingsButton(title: working == "export" ? "Exporting…" : "Export backup…", disabled: working != nil || session.store == nil) { export() }
                    SettingsButton(title: working == "restore" ? "Restoring…" : "Restore backup…", disabled: working != nil) { restore() }
                }
                Text(message ?? "Includes private notes. Keep the backup somewhere safe. Provider keys, device settings and Git history are excluded.")
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            }
        }
    }

    private func export() {
        guard let store = session.store else { return }
        // The open note's last keystrokes reach disk while the panel is up.
        session.liveHandle?.flush()
        let root = store.vault.root
        let panel = NSSavePanel()
        let day = MacSession.dayFormatter.string(from: .now)
        panel.nameFieldStringValue = "\(root.lastPathComponent) backup \(day).zip"
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        working = "export"
        message = nil
        let conversations = session.chat.history.conversations
        let routines = Routines.shared.mine(root.path)
        Task {
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do { try VaultBackup.export(root, to: url, conversations: conversations, routines: routines); return nil } catch { return error.localizedDescription }
            }.value
            working = nil
            message = failure ?? "Saved \(url.lastPathComponent)."
        }
    }

    private func restore() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.zip]
        open.message = "Choose a Kore backup"
        guard open.runModal() == .OK, let zip = open.url else { return }
        let place = NSOpenPanel()
        place.canChooseDirectories = true
        place.canChooseFiles = false
        place.canCreateDirectories = true
        place.prompt = "Restore Here"
        place.message = "Choose where the restored vault goes"
        guard place.runModal() == .OK, let parent = place.url else { return }
        working = "restore"
        message = nil
        let known = Set(session.chat.history.conversations.map(\.id))
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<VaultBackup.Restored, Error> in
                Result { try VaultBackup.restore(zip, into: parent, known: known) }
            }.value
            working = nil
            switch result {
            case .failure(let error):
                message = error.localizedDescription
            case .success(let restored):
                session.chat.history.adopt(restored.conversations)
                TauriChats.markImported(restored.root)
                Routines.shared.adopt(restored.routines)
                session.open(restored.root)
                let paused = restored.routines.isEmpty ? "" : " Its automations are paused: review them in Settings."
                // The page behind Settings is the restored vault now: said over
                // it, as the switch draws Settings anew and drops its message.
                session.showsSettings = false
                session.notify("Restored to \(restored.root.lastPathComponent).\(paused)", seconds: 10)
            }
        }
    }
}
