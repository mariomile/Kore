import SwiftUI
import VisionKit

/// Settings, Sync (mobile/settings-sync-overview.tsx and
/// settings-github-sync-group.tsx): the state of sync in a line, the "Sync
/// with" choice, the devices and the space in Kore Cloud, then the two ways to
/// carry the vault, each with its own controls: Kore Cloud (pair, sync now,
/// disconnect) and GitHub (connect, status, delete files anyway, disconnect).
struct SyncPage: View {
    /// A pairing link that opened the app (`korenative://pair?…`): joins at once.
    var link: String? = nil

    var body: some View {
        KorePage(intro: SettingsPage.sync.summary) {
            SyncControls(link: link)
        }
        .koreCollectionTitle("Sync")
    }
}

/// Everything on the Sync page under its intro, so Settings search can show it
/// in place (the `status` and `backup` search sections).
struct SyncControls: View {
    /// A pairing link that opened the app (`korenative://pair?…`): joins at once.
    var link: String? = nil

    @Environment(KoreCloudSync.self) private var cloud
    @Environment(GitHubSync.self) private var github
    @Environment(VaultSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.closeSettings) private var closeSettings
    @State private var moving = false
    /// The link opens its sheet once, not each time the cards scroll back in.
    @State private var linkTaken = false

    @State private var fleet: CloudDevices?
    @State private var error: String?
    @State private var connectingGitHub = false
    @State private var confirmCloudDisconnect = false
    @State private var confirmCloudDeletions = false
    @State private var confirmGitHubDeletions = false
    @State private var confirmGitHubDisconnect = false
    @State private var joining: JoinStart?
    @State private var switching: Method?
    /// The method a new one takes over from once it connects.
    @State private var replacing: Method?

    var body: some View {
        Group {
            hero
                .padding(.horizontal, KoreLayout.cardContent)
                // The devices and the space: again after each sync (it moves them) and
                // every thirty seconds while the page is open.
                .task(id: cloud.status) {
                    guard cloud.connected else { fleet = nil; return }
                    while !Task.isCancelled {
                        fleet = try? await cloud.devices()
                        try? await Task.sleep(for: .seconds(30))
                    }
                }
            if primary != nil, !store.conflicts.isEmpty || !store.duplicateIDs.isEmpty {
                KoreSection(label: "Needs review", footer: store.duplicateIDs.isEmpty
                            ? "Edited on two devices at once. Open a note to choose what to keep."
                            : "Edited on two devices at once, or renamed differently on two devices and now two files. Open a note to choose what to keep.") {
                    ForEach(store.conflicts) { note in
                        KoreButtonRow(row: KoreRow(glyph: "AlertTriangle", title: note.title, subtitle: note.path, accessory: .chevron, glyphTint: Tokens.warning)) {
                            IntentInbox.shared.openPath = note.path
                            closeSettings()
                        }
                        .accessibilityIdentifier("conflict-\(note.path)")
                    }
                    ForEach(store.duplicateIDs.flatMap { fork in fork.paths.map { (fork.paths.count, $0) } }, id: \.1) { item in
                        let (copies, path) = item
                        KoreButtonRow(row: KoreRow(glyph: "Copy", title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension,
                                                   subtitle: "One of \(copies) copies renamed on two devices · \(path)", accessory: .chevron, glyphTint: Tokens.warning)) {
                            IntentInbox.shared.openPath = path
                            closeSettings()
                        }
                        .accessibilityIdentifier("fork-\(path)")
                    }
                }
            }
            if primary == .koreCloud, !cloud.notUploaded.isEmpty {
                KoreSection(label: "Not uploaded", footer: "Kore Cloud didn’t take these. They stay on this iPhone, and each sync sends them again.") {
                    ForEach(cloud.notUploaded.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }, id: \.key) { entry in
                        let path = entry.key
                        KoreButtonRow(row: KoreRow(glyph: "CloudOff", title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension,
                                                   subtitle: CloudRefusal.words(entry.value), accessory: path.hasSuffix(".md") ? .chevron : .none, glyphTint: Tokens.warning)) {
                            guard path.hasSuffix(".md") else { return }
                            IntentInbox.shared.openPath = path
                            closeSettings()
                        }
                        .accessibilityIdentifier("not-uploaded-\(path)")
                    }
                }
            }
            // The cards are the way in: tap one and its own steps open.
            KoreFootedSection(label: "Sync with", card: false) {
                tiles(pick: pick)
                    // On the tiles that open them: a Group or a Section hands its
                    // modifiers to every row inside (the copies fought).
                    .sheet(item: $joining) { start in
                        KoreCloudJoinSheet(start: start) { joining = nil }
                    }
                    .sheet(isPresented: $connectingGitHub) {
                        ConnectGitHubSheet(github: github, resume: github.linkedRepo) { connectingGitHub = false }
                    }
                    .confirmationDialog(switchTitle, isPresented: Binding(get: { switching != nil }, set: { if !$0 { switching = nil } }), titleVisibility: .visible) {
                        Button("Switch") { if let to = switching { open(to, replacing: primary) } }
                    } message: { Text(switchMessage) }
                    .task {
                        guard let link, !linkTaken else { return }
                        linkTaken = true
                        joining = JoinStart(link: link)
                    }
                    // The method that just connected takes over from the one it replaces.
                    .onChange(of: cloud.connected) { _, on in
                        if on, replacing == .github { github.disconnect(); replacing = nil }
                    }
                    .onChange(of: github.connected) { _, on in
                        if on, replacing == .koreCloud { cloud.disconnect(); replacing = nil }
                    }
            } footer: {
                if cloud.connected { Text("iCloud Drive is off while Kore Cloud is on: Kore Cloud keeps your notes on this iPhone.") }
            }
            switch primary {
            case .koreCloud:
                if let fleet {
                    KoreSection(label: "Devices", footer: "Add an iPhone from Kore on your Mac.") {
                        ForEach(fleet.devices) { device in deviceRow(device) }
                        if let storage = fleet.storage { SpaceMeter(storage: storage, files: fleet.files) }
                    }
                }
                KoreFootedSection(label: "Kore Cloud") { cloudConnected } footer: { cloudFooter }
            case .github:
                KoreFootedSection(label: "GitHub") { githubRows } footer: { githubFooter }
            default:
                EmptyView()
            }
        }
    }

    /// A tap on a card: the one already on does nothing, another asks first.
    private func pick(_ method: Method) {
        guard method != primary, method != .icloud else { return }
        if primary == nil { open(method, replacing: nil) } else { switching = method }
    }

    private func open(_ method: Method, replacing: Method?) {
        self.replacing = replacing
        switch method {
        case .koreCloud: joining = JoinStart(link: nil)
        case .github: connectingGitHub = true
        case .icloud: break
        }
    }

    private var switchTitle: String { switching.map { "Sync with \(name($0)) instead?" } ?? "" }
    private var switchMessage: String {
        guard let primary else { return "" }
        return "\(name(primary)) stops syncing this vault once \(switching.map(name) ?? "") is connected. Your notes stay on this iPhone."
    }

    // MARK: Which way carries the vault

    fileprivate enum Method { case koreCloud, github, icloud }

    /// Kore Cloud when this vault has it, else GitHub, else nothing (`choosePrimary`;
    /// an iCloud Drive vault is not something this app opens).
    private var primary: Method? {
        if cloud.connected { return .koreCloud }
        return github.connected ? .github : nil
    }

    private func name(_ method: Method) -> String {
        switch method {
        case .koreCloud: "Kore Cloud"
        case .github: "GitHub"
        case .icloud: "iCloud Drive"
        }
    }

    private var overview: SyncOverview? {
        let state = switch primary {
        case .koreCloud: SyncOverview(cloud.status)
        case .github: SyncOverview(github.status, lastSyncedAt: github.lastSyncedAt)
        default: SyncOverview?.none
        }
        return state?.reviewing(!store.conflicts.isEmpty || (primary == .koreCloud && !cloud.notUploaded.isEmpty))
    }

    // MARK: Hero

    private var hero: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let state = primary == nil ? SyncOverview.Tone.off : (overview?.tone ?? .on)
            HStack(alignment: .top, spacing: Tokens.space3 + 2) {
                ZStack {
                    Circle().fill(state.wash)
                    SpinningIcon(name: state.icon, size: 22, spins: state == .syncing).foregroundStyle(state.ink)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline).font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.text))
                        .accessibilityIdentifier("sync-headline")
                    Text(detail)
                        .font(.kore(.control))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("sync-detail")
                    if let paths = overview?.pausedDeletion?.paths, !paths.isEmpty {
                        // What would go, so a yes is never blind.
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(paths.prefix(8), id: \.self) { path in
                                Text(path).font(Font(Tokens.mono(12))).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1).truncationMode(.middle)
                            }
                            if paths.count > 8 {
                                Text("and \((paths.count - 8).formatted()) more").font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
                            }
                        }
                        .padding(.top, Tokens.space1)
                        .accessibilityIdentifier("sync-held-paths")
                    }
                    if cloud.status == .needsDeviceVault {
                        Button {
                            moving = true
                            do { try session.moveCloudToDevice() } catch { self.error = error.localizedDescription }
                            moving = false
                        } label: {
                            Text("Move notes to this iPhone").font(.kore(.control, .medium)).frame(minHeight: KoreLayout.rowSingle).padding(.horizontal, Tokens.space2)
                        }
                        .buttonStyle(.glass)
                        .tint(Color(token: Tokens.accent))
                        .disabled(moving)
                        .padding(.top, Tokens.space2)
                        .accessibilityIdentifier("sync-move-to-device")
                    }
                    if overview?.pausedDeletion != nil {
                        Button(role: .destructive) { confirmCloudDeletions = true } label: {
                            Text("Delete them anyway").font(.kore(.control, .medium)).frame(minHeight: KoreLayout.rowSingle).padding(.horizontal, Tokens.space2)
                        }
                        .buttonStyle(.glass)
                        .tint(Color(token: Tokens.destructive))
                        .padding(.top, Tokens.space2)
                        .confirmationDialog("Delete these notes?", isPresented: $confirmCloudDeletions, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) { cloud.confirmDeletions() }
                        } message: {
                            Text("Deleted notes go to the vault's trash, where you can still get them back.")
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .contain)
        }
    }

    private var headline: String {
        guard primary != nil else { return "Sync is off" }
        return overview?.headline ?? "Sync is on"
    }

    /// The words under the headline: what carries the vault, and the state's detail.
    private var detail: String {
        guard let primary else { return "Your notes stay on this device. Pick a way to sync below." }
        let method = name(primary)
        guard let overview else { return "With \(method)" }
        if let held = overview.pausedDeletion {
            return "Kore stopped before deleting \(held.deleted.formatted()) of \(held.tracked.formatted()) notes. Nothing has been deleted."
        }
        if let message = overview.message { return message }
        guard let last = overview.lastChangeAt else { return "With \(method)" }
        return "With \(method) · last change \(last.formatted(.relative(presentation: .named)))"
    }

    // MARK: Sync with

    private func tiles(pick: @escaping (Method) -> Void) -> some View {
        HStack(alignment: .top, spacing: Tokens.space2) {
            tile(.koreCloud, note: "Instant", icon: "Cloud", pick: pick)
            tile(.github, note: "Your own repo", icon: "GithubMark", pick: pick)
            tile(.icloud, note: cloud.connected ? "Off with Kore Cloud" : "Apple only", icon: "ICloudMark", pick: pick)
        }
    }

    /// One way to carry the vault, logo first. The active one carries the
    /// accent and a check; another jumps to its controls. iCloud Drive is
    /// shown, not pressable: this app does not open an iCloud vault.
    private func tile(_ method: Method, note: String, icon: String, pick: @escaping (Method) -> Void) -> some View {
        let active = primary == method
        let enabled = method != .icloud
        return Button { pick(method) } label: {
            VStack(alignment: .leading, spacing: Tokens.space2 + 2) {
                ZStack {
                    Circle().fill(Color(token: Tokens.surfaceActive))
                    KoreIcon(name: icon, size: 20)
                        .foregroundStyle(Color(token: Tokens.text))
                }
                .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name(method)).font(.kore(.control, .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(active ? "On" : note)
                        .font(.kore(.meta))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(Color(token: enabled ? Tokens.text : Tokens.textMuted))
            .frame(maxWidth: .infinity, minHeight: KoreLayout.rowSingle, alignment: .topLeading)
            .padding(Tokens.space3)
            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous)
                .fill(Color(token: Tokens.surface)))
            .overlay(alignment: .topTrailing) {
                if active {
                    KoreIcon(name: "Check", size: 16).foregroundStyle(Color(token: Tokens.accent)).padding(Tokens.space3)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!enabled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name(method)), \(active ? "on" : note)")
        .accessibilityIdentifier("sync-with-\(method)")
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Devices

    private func deviceRow(_ device: CloudDevice) -> some View {
        let seen = device.id == cloud.access?.deviceId ? "This device" : "Seen \(device.lastSeen?.formatted(.relative(presentation: .named)) ?? "a while ago")"
        return KoreRow(glyph: device.kind == "mac" ? "Monitor" : "Phone", title: device.name, accessory: .value(seen))
            .padding(.horizontal, Tokens.rowPadding)
            .accessibilityElement(children: .combine)
    }

    // MARK: Kore Cloud

    @ViewBuilder private var cloudConnected: some View {
        if let access = cloud.access {
            KoreValueRow(title: "Kore Cloud", value: access.host)
            KoreValueRow(title: "This iPhone", value: access.deviceName)
        }
        KoreValueRow(title: "Notes in sync", value: "\(cloud.notesInSync)")
        actionRow("Sync now") { cloud.syncSoon(force: true) }
            .disabled(cloud.status == .syncing)
        KoreButtonRow(row: KoreRow(title: "Disconnect this iPhone"), role: .destructive) { confirmCloudDisconnect = true }
            .confirmationDialog("Disconnect this iPhone?", isPresented: $confirmCloudDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { cloud.disconnect() }
            } message: {
                Text("Your notes stay on this iPhone. Sync stops until you connect it again from your Mac.")
            }
    }

    @ViewBuilder private var cloudFooter: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            if let error {
                Text(error).foregroundStyle(Color(token: Tokens.destructive))
            }
            Text("Private notes and hidden folders stay on this iPhone. Attachments sync too once files are on in your Kore Cloud; one over 95 MB stays here.")
        }
    }

    // MARK: GitHub

    private var githubLine: SyncStatusLine? {
        SyncStatusLine(github.status, step: github.step, connected: github.connected, lastSyncedAt: github.lastSyncedAt)?.reviewing(store.conflicts.count)
    }

    @ViewBuilder private var githubRows: some View {
        if let repo = github.repo ?? github.linkedRepo {
            KoreValueRow(title: "Repository", value: repo.fullName)
        }
        if let line = githubLine {
            KoreValueRow(title: "Status", value: line.label)
        }
        if github.canConnect {
            actionRow("Connect GitHub") { connectingGitHub = true }
        }
        if github.pausedDeletion != nil {
            KoreButtonRow(row: KoreRow(title: "Delete files anyway", tint: Tokens.destructive), role: .destructive) { confirmGitHubDeletions = true }
                .confirmationDialog("Delete these files?", isPresented: $confirmGitHubDeletions, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { github.confirmDeletions() }
                } message: {
                    Text("Notes deleted here go to the vault's trash. Files deleted in GitHub stay in its history.")
                }
        }
        if github.repo != nil {
            actionRow("Sync now") { github.syncSoon() }
                .disabled(github.status == .syncing)
        }
        if github.repo != nil || github.linkedRepo != nil {
            KoreButtonRow(row: KoreRow(title: "Disconnect GitHub"), role: .destructive) { confirmGitHubDisconnect = true }
                .confirmationDialog("Disconnect GitHub?", isPresented: $confirmGitHubDisconnect, titleVisibility: .visible) {
                    Button("Disconnect", role: .destructive) { github.disconnect() }
                } message: {
                    Text("Your notes stay on this iPhone. Sync with the repository stops, and Kore forgets the GitHub sign-in.")
                }
        }
    }

    @ViewBuilder private var githubFooter: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            if github.canConnect, github.linkedRepo == nil, !github.connected {
                Text("Sync notes with Kore on your other devices.")
            } else if let detail = githubLine?.detail {
                Text(detail)
            }
            if !github.tooLarge.isEmpty {
                Text("\(github.tooLarge.count) \(github.tooLarge.count == 1 ? "file is" : "files are") over 25 MB and stay\(github.tooLarge.count == 1 ? "s" : "") on this iPhone.")
            }
        }
    }

    private func actionRow(_ title: String, action: @escaping () -> Void) -> some View {
        KoreButtonRow(row: KoreRow(title: title), action: action)
    }
}

// MARK: - State of sync, in the words of the page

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
    /// `paths`: every note the paused deletion would take, to check before saying yes.
    var pausedDeletion: (deleted: Int, tracked: Int, paths: [String])?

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

    /// Kore Cloud's state. Nil before its first cycle: nothing is claimed.
    init?(_ status: KoreCloudSync.Status) {
        switch status {
        case .off: return nil
        case .syncing: self.init(tone: .syncing)
        case .synced(let date): self.init(tone: .inSync, lastChangeAt: date)
        case .offline(let message): self.init(tone: .offline, message: message)
        case .failed(let message): self.init(tone: .error, message: message)
        case .needsDeviceVault:
            self.init(tone: .paused, message: "This vault is in iCloud Drive, which Kore Cloud doesn’t sync: iOS can take notes off this iPhone at any time. Move your notes to this iPhone and Kore Cloud fills them in. The iCloud folder stays as it is.")
        case .paused(let held):
            switch held {
            case .incoming(let deleted, let tracked, let paths):
                self.init(tone: .paused, pausedDeletion: (deleted, tracked, paths))
            case .outgoing(let deleted, let tracked, let paths):
                self.init(tone: .paused, pausedDeletion: (deleted, tracked, paths))
            }
        }
    }

    /// In sync, but with notes that still hold both versions: not all is well yet.
    func reviewing(_ needed: Bool) -> SyncOverview {
        needed && tone == .inSync ? SyncOverview(tone: .review, lastChangeAt: lastChangeAt) : self
    }

    /// GitHub's state. A pause says its own words: the way out is in the GitHub group.
    init?(_ status: GitHubSync.Status, lastSyncedAt: Date?) {
        switch status {
        case .idle:
            guard let lastSyncedAt else { return nil }
            self.init(tone: .inSync, lastChangeAt: lastSyncedAt)
        case .syncing: self.init(tone: .syncing, lastChangeAt: lastSyncedAt)
        case .offline(let message): self.init(tone: .offline, message: message)
        case .failed(_, let message): self.init(tone: .error, message: message)
        case .paused(let held):
            switch held {
            case .incoming(let deleted, let tracked):
                self.init(tone: .paused, message: "Sync paused: changes from another device would delete \(deleted.formatted()) of \(tracked.formatted()) files here. Nothing has been deleted.")
            case .outgoing(let deleted, let tracked):
                self.init(tone: .paused, message: "Sync paused: this iPhone would delete \(deleted.formatted()) of \(tracked.formatted()) files on your other devices. Nothing has been uploaded.")
            }
        }
    }

    private init(tone: Tone, lastChangeAt: Date? = nil, message: String? = nil, pausedDeletion: (deleted: Int, tracked: Int, paths: [String])? = nil) {
        self.tone = tone
        self.lastChangeAt = lastChangeAt
        self.message = message
        self.pausedDeletion = pausedDeletion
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

/// How much of Kore Cloud the vault uses (settings-sync-overview,
/// `SyncStorageMeter`): the database split into notes, history and trash,
/// PDFs and images against their own cap, and the plan, amber near a cap.
private struct SpaceMeter: View {
    let storage: CloudDevices.Storage
    let files: CloudDevices.Files?

    /// From here a bar turns amber (Tauri's NEAR_FULL).
    private static let nearFull = 0.8

    /// The parts, darkest first: one accent in three tones.
    private static let parts: [(label: String, tone: Double, bytes: (CloudDevices.Storage.Parts) -> Int)] = [
        ("Notes", 1, \.notes), ("History", 0.55, \.history), ("Trash", 0.25, \.trash),
    ]

    /// Cloudflare counts in binary units: its 500 MB cap is 500 x 1024^2.
    static func size(_ bytes: Int) -> String {
        let mb = 1024.0 * 1024, gb = mb * 1024
        if Double(bytes) >= gb { return "\((Double(bytes) / gb).formatted(.number.precision(.fractionLength(0...1)))) GB" }
        return "\(max(1, Int((Double(bytes) / mb).rounded()))) MB"
    }

    private static func share(_ used: Int, of limit: Int) -> Double { limit > 0 ? min(1, Double(used) / Double(limit)) : 0 }

    var body: some View {
        let full = Self.share(storage.usedBytes, of: storage.limitBytes) >= Self.nearFull
        let ink = Color(token: full ? Tokens.warning : Tokens.accentFill)
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Meter(title: "Space used", used: storage.usedBytes, limit: storage.limitBytes, full: full,
                  segments: storage.parts.map { parts in Self.parts.map { (ink.opacity($0.tone), $0.bytes(parts)) }.filter { $0.1 > 0 } }
                      ?? [(ink, storage.usedBytes)])
            if let parts = storage.parts {
                HStack(spacing: Tokens.space3) {
                    ForEach(Self.parts, id: \.label) { part in
                        HStack(spacing: Tokens.space1) {
                            Circle().fill(ink.opacity(part.tone)).frame(width: 8, height: 8)
                            Text(part.label).foregroundStyle(Color(token: Tokens.textMuted))
                            Text(part.bytes(parts) > 0 ? Self.size(part.bytes(parts)) : "empty").monospacedDigit()
                                .foregroundStyle(Color(token: Tokens.text))
                        }
                    }
                }
                .font(.kore(.secondary))
            }
            if let files {
                let filesFull = Self.share(files.usedBytes, of: files.limitBytes) >= Self.nearFull
                Meter(title: "PDFs and images", used: files.usedBytes, limit: files.limitBytes, full: filesFull,
                      segments: files.usedBytes > 0 ? [(Color(token: filesFull ? Tokens.warning : Tokens.accentFill), files.usedBytes)] : [])
                    .padding(.top, Tokens.space1)
            }
            Text(note(full: full))
                .font(.kore(.secondary))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, KoreLayout.glyphSlot + KoreLayout.glyphGap)
        .padding(.horizontal, Tokens.rowPadding)
        .padding(.vertical, Tokens.space2)
    }

    /// The plan, R2 when it is off, and Cloudflare's daily pause (midnight UTC).
    private func note(full: Bool) -> String {
        let plan = storage.plan == "paid" ? "Workers Paid on your Cloudflare."
            : "\(full ? "Almost full." : "Free on your Cloudflare.") Upgrade to Workers Paid and the limit grows to 10 GB by itself."
        let r2 = files == nil ? " PDFs and images sync once R2 file storage is on in your Cloudflare." : ""
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let midnight = utc.nextDate(after: .now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) ?? .now
        return "\(plan)\(r2) A busy day can pause sync until \(DatePrefs.time(midnight)), nothing is lost or charged."
    }

    /// One bar: its title and "used of limit" over the parts, side by side.
    private struct Meter: View {
        let title: String
        let used: Int
        let limit: Int
        let full: Bool
        let segments: [(Color, Int)]

        var body: some View {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text))
                    Spacer()
                    Text("\(used > 0 ? SpaceMeter.size(used) : "0 MB") of \(SpaceMeter.size(limit))")
                        .font(.kore(.secondary)).monospacedDigit()
                        .foregroundStyle(Color(token: full ? Tokens.warning : Tokens.textMuted))
                }
                GeometryReader { box in
                    HStack(spacing: 2) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                            Capsule().fill(segment.0)
                                .frame(width: box.size.width * max(Double(segment.1) / Double(max(limit, 1)), 0.015))
                        }
                    }
                }
                .frame(height: Tokens.space1 + 2)
                .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
                .clipShape(Capsule())
                .accessibilityElement()
                .accessibilityLabel(title)
                .accessibilityValue("\(SpaceMeter.size(used)) of \(SpaceMeter.size(limit))")
            }
        }
    }
}

/// The camera, looking for the Mac's pairing QR code.
private struct CodeScanner: UIViewControllerRepresentable {
    let onFound: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .fast,
                                                isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void
        private var done = false
        init(onFound: @escaping (String) -> Void) { self.onFound = onFound }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in items {
                guard !done, case .barcode(let code) = item, let payload = code.payloadStringValue,
                      CloudClient.parsePairingLink(payload) != nil else { continue }
                done = true
                scanner.stopScanning()
                onFound(payload)
            }
        }
    }
}

// MARK: - Connect GitHub

/// The "Connect GitHub" sheet (mobile/connect-github-drawer.tsx): pick the
/// repository, sign in, connect. Each open starts a fresh run.
struct ConnectGitHubSheet: View {
    @State private var wizard: GitHubConnectWizard
    @State private var usePat: Bool
    @State private var copied = false
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    init(github: GitHubSync, resume: GitHubRepoRef?, onDone: @escaping () -> Void) {
        _wizard = State(initialValue: GitHubConnectWizard(github: github, resume: resume, onDone: onDone))
        _usePat = State(initialValue: false)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(description).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardPadding, bottom: 0, trailing: Tokens.cardPadding))
                switch wizard.step {
                case .repo: repoStep
                case .auth: authStep
                case .finish: finishStep
                }
                if wizard.step != .finish, let error = wizard.error {
                    Section { errorText(error) }
                }
            }
            .listRowSeparatorTint(.clear)
            .listRowSeparator(.hidden)
            .font(.kore(.row))
            .koreList()
            .navigationTitle("Connect GitHub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
            .task(id: wizard.step) {
                if wizard.step == .auth { usePat = usePat || wizard.startWithToken; await wizard.probeSignIn() }
            }
        }
        .presentationDetents([.large])
        .onDisappear { wizard.cancel() }
    }

    private var description: String {
        switch wizard.step {
        case .repo: "Sync this vault to a private GitHub repository and with Kore on your other devices."
        case .auth: "Sign in so Kore can push your changes."
        case .finish: "Connecting your repository…"
        }
    }

    private func errorText(_ message: String) -> some View {
        Text(message).foregroundStyle(Color(token: Tokens.destructive)).font(.kore(.control))
            .accessibilityIdentifier("connect-error")
    }

    // MARK: Repository

    private var repoStep: some View {
        Group {
            Section {
                choice("Create a new private repository", selected: wizard.mode == .create) { wizard.mode = .create }
                if wizard.mode == .create {
                    TextField("Repository name", text: $wizard.repoName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { wizard.continueFromRepo() }
                        .frame(minHeight: KoreLayout.rowSingle)
                        .accessibilityIdentifier("repo-name")
                }
                choice("Use an existing repository", selected: wizard.mode == .existing) { wizard.mode = .existing }
                if wizard.mode == .existing {
                    TextField("owner/name", text: $wizard.existingRepo)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit { wizard.continueFromRepo() }
                        .frame(minHeight: KoreLayout.rowSingle)
                        .accessibilityIdentifier("repo-existing")
                }
            }
            Section { primary("Continue") { wizard.continueFromRepo() } }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.space3) {
                Text(title).foregroundStyle(Color(token: Tokens.text))
                Spacer()
                if selected { KoreIcon(name: "Check", size: 20).foregroundStyle(Color(token: Tokens.accent)) }
            }
            .frame(minHeight: KoreLayout.rowSingle)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func primary(_ title: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.kore(.control, .medium)).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.glassProminent)
        .tint(Color(token: Tokens.accentFill))
        .disabled(!enabled)
    }

    private func secondary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.kore(.control, .medium)).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.glass)
    }

    private func quietLink(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.kore(.secondary)).underline().foregroundStyle(Color(token: Tokens.textMuted)).frame(minHeight: KoreLayout.target, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    // MARK: Sign in

    @ViewBuilder private var authStep: some View {
        if let code = wizard.code {
            Section {
                VStack(spacing: Tokens.space3) {
                    Text(copied ? "Code copied. Paste it on the GitHub page:" : "GitHub will ask for this one-time code:")
                        .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    Text(code.userCode)
                        .font(.system(.title, design: .monospaced, weight: .medium))
                        .tracking(4)
                        .foregroundStyle(Color(token: Tokens.text))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("device-code")
                    HStack(spacing: Tokens.space2) {
                        ProgressView()
                        Text("Waiting for GitHub…").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Tokens.space2)
            }
            Section {
                // The code goes to the clipboard before the browser opens: GitHub's
                // page asks for it at once, and the app is out of sight by then.
                primary("Copy code and open GitHub") {
                    UIPasteboard.general.string = code.userCode
                    copied = true
                    if let url = URL(string: code.verificationURI) { openURL(url) }
                }
                secondary("Cancel") { wizard.cancelDeviceFlow() }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        } else if !usePat && !wizard.startWithToken {
            Section {
                primary("Sign in with GitHub") { wizard.startDeviceFlow() }
                quietLink("Use a personal access token instead") { usePat = true }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        } else {
            tokenSteps
        }
    }

    @ViewBuilder private var tokenSteps: some View {
        let target = wizard.tokenTarget
        let repoLabel = target.name
        if target.createFirst, let name = repoLabel {
            tokenStep(1, "Create \(name) on GitHub", "Do this first: a token can only include repositories that already exist.", button: "Create repository") {
                if let url = GitHubEndpoints.newRepoURL(name) { openURL(url) }
            }
        }
        let next = target.createFirst && repoLabel != nil ? 2 : 1
        tokenStep(next, "Create a token",
                  "On GitHub, under Repository access, choose Only select repositories, then \(repoLabel ?? "your sync repository"). Everything else is already filled in. It lasts a year.",
                  button: "Create token") {
            if let url = GitHubEndpoints.newTokenURL(owner: target.owner, name: target.name) { openURL(url) }
        }
        Section {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                HStack(alignment: .top, spacing: Tokens.space3) {
                    badge(next + 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Paste it here").font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.text))
                        Text("It stays in this iPhone's Keychain, never in your vault.").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                }
                SecureField("", text: $wizard.token, prompt: Text("github_pat_…").foregroundStyle(Color(token: Tokens.textMuted)))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit { Task { await wizard.saveToken() } }
                    .foregroundStyle(Color(token: Tokens.text))
                    .padding(.horizontal, Tokens.space3)
                    .frame(minHeight: KoreLayout.rowSingle)
                    .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                    .accessibilityIdentifier("github-token")
            }
            .padding(.vertical, Tokens.space1)
        }
        Section {
            primary(wizard.pending ? "Checking…" : "Save token", enabled: !wizard.pending) { Task { await wizard.saveToken() } }
            quietLink("Sign in with GitHub instead") { usePat = false; wizard.startWithToken = false }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func tokenStep(_ n: Int, _ title: String, _ hint: String, button: String, action: @escaping () -> Void) -> some View {
        Section {
            HStack(alignment: .top, spacing: Tokens.space3) {
                badge(n)
                VStack(alignment: .leading, spacing: Tokens.space2) {
                    Text(title).font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.text))
                    Text(hint).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    Button(action: action) {
                        HStack(spacing: Tokens.space2) {
                            KoreIcon(name: "ExternalLink", size: 16)
                            Text(button).font(.kore(.control, .medium))
                        }
                        .frame(minHeight: KoreLayout.rowSingle)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(token: Tokens.accent))
                }
            }
            .padding(.vertical, Tokens.space1)
        }
    }

    private func badge(_ n: Int) -> some View {
        Text("\(n)")
            .font(.kore(.meta, .medium))
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .frame(width: 22, height: 22)
            .background(Circle().fill(Color(token: Tokens.surfaceActive)))
    }

    // MARK: Connect

    @ViewBuilder private var finishStep: some View {
        if let user = wizard.user {
            Section {
                Text("Signed in as \(Text(user.login).fontWeight(.semibold).foregroundStyle(Color(token: Tokens.text)))")
                    .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        switch wizard.finish {
        case .publicConfirm(let repo):
            Section {
                Text("\(repo.fullName) is public. Anyone on the internet can read everything in this vault, including notes marked private.")
                    .foregroundStyle(Color(token: Tokens.destructive))
            }
            Section {
                Button(role: .destructive) { Task { await wizard.confirmPublic() } } label: {
                    Text("Sync to a public repo").font(.kore(.control, .medium)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.glass)
                .tint(Color(token: Tokens.destructive))
                .disabled(wizard.pending)
                secondary("Choose another repo") { wizard.backToRepo() }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        case .createGuide(let repo):
            Section {
                Text("Create \(Text(repo.fullName).fontWeight(.semibold)) on GitHub. Kore will connect it as soon as it exists.")
                    .foregroundStyle(Color(token: Tokens.text))
                Text("Waiting for the repository…").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                Text(wizard.isAppSignIn
                     ? "If it doesn't connect, grant the Kore app access to just this repository."
                     : "If it doesn't connect, add it to your token's repository access.")
                    .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
            }
            Section {
                primary("Create on GitHub…") { if let url = GitHubEndpoints.newRepoURL(repo.name) { openURL(url) } }
                if wizard.isAppSignIn {
                    secondary("Grant the Kore app access") { openURL(GitHubEndpoints.installURL) }
                } else {
                    secondary("Edit the token") { openURL(GitHubEndpoints.tokensURL) }
                }
                secondary("Change repository") { wizard.backToRepo() }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        case .grantAccess(let repo):
            Section {
                if wizard.isAppSignIn {
                    Text("Give Kore access to \(Text(repo.fullName).fontWeight(.semibold)) so it can sync here.").foregroundStyle(Color(token: Tokens.text))
                    Text("On GitHub, choose Only select repositories. Kore only needs this one.").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                } else {
                    Text("Your saved token can't see \(Text(repo.fullName).fontWeight(.semibold)).").foregroundStyle(Color(token: Tokens.text))
                    Text("Add the repository to the token on GitHub (open the token, then Repository access), or paste a different token. Check the name too.")
                        .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                }
                Text("Waiting for access…").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
            }
            Section {
                if wizard.isAppSignIn {
                    primary("Grant access on GitHub…") { openURL(GitHubEndpoints.installURL) }
                } else {
                    primary("Edit token on GitHub…") { openURL(GitHubEndpoints.tokensURL) }
                    secondary("Use a different token") { usePat = true; wizard.switchToken() }
                }
                secondary("Change repository") { wizard.backToRepo() }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        case .connecting:
            Section {
                HStack(spacing: Tokens.space2) { ProgressView(); Text("Connecting…").foregroundStyle(Color(token: Tokens.textSecondary)) }
            }
        case .idle:
            EmptyView()
        }
        if wizard.finish == .idle || wizard.finish == .connecting, !wizard.pending, let error = wizard.error {
            Section { errorText(error) }
            if wizard.finish == .idle {
                Section { secondary("Change repository") { wizard.backToRepo() } }.listRowBackground(Color.clear)
            }
        }
    }
}

// MARK: - Joining Kore Cloud

/// What opened the join steps: a pairing link that opened the app, or a tap
/// on the Kore Cloud card.
struct JoinStart: Identifiable {
    let link: String?
    let id = UUID()
}

/// Joining Kore Cloud, one step at a time (`KoreCloudPairing`): scan the
/// Mac's code or paste its link, connecting, the first notes coming in, done.
struct KoreCloudJoinSheet: View {
    let start: JoinStart
    let onDone: () -> Void

    private enum Step: Equatable { case pick, ask(KoreCloudSync.Invite), connecting, pulling, done, joined }

    @Environment(KoreCloudSync.self) private var cloud
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.pick
    @State private var typed = ""
    /// The link waiting for a yes before it takes over.
    @State private var pending: String?
    @State private var error: String?
    @State private var scanning = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(description).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                        .accessibilityIdentifier("join-description")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardPadding, bottom: 0, trailing: Tokens.cardPadding))
                switch step {
                case .pick: pickStep
                case .ask: askStep
                case .connecting, .pulling: progressStep
                case .done, .joined: doneStep
                }
            }
            .listRowSeparator(.hidden)
            .font(.kore(.row))
            .koreList()
            .navigationTitle("Connect to Kore Cloud")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { finish() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.large])
        .sheet(isPresented: $scanning) {
            CodeScanner { found in
                scanning = false
                Task { await connect(found) }
            }
            .ignoresSafeArea()
        }
        .task {
            guard step == .pick, let link = start.link else { return }
            await connect(link)
        }
        // A link that opened the app hears only now that its key is refused.
        .onChange(of: cloud.refused) { _, refused in
            if refused, step == .joined { step = .ask(.again) }
        }
        // The first pull is over once Kore Cloud reports anything but syncing.
        .onChange(of: cloud.status) { _, status in
            guard step == .pulling else { return }
            if case .synced = status { step = .done }
            if case let .failed(message) = status { error = message; step = .done }
            if case let .offline(message) = status { error = message; step = .done }
            if case .paused = status { step = .done }
        }
    }

    private var description: String {
        switch step {
        case .pick: "On your Mac: Settings, Sync, Add iPhone. Scan the code it shows, or paste the link it copies. The code works once, for ten minutes."
        case .ask where session.openIsICloud: "Kore Cloud can't sync a vault in iCloud Drive. Its notes come into a new vault on this iPhone, and the iCloud Drive folder stays as it is."
        case .ask(.again): "Kore Cloud removed this iPhone. Connecting adds it again. " + Self.differs
        case .ask(.moves): "Kore Cloud syncs another vault on this iPhone now. Connecting moves it to this vault, whose notes go to Kore Cloud. The other one keeps its notes and stops syncing. " + Self.differs
        case .ask: "This replaces the Kore Cloud this iPhone syncs with now. The notes here go to the new one. " + Self.differs
        case .joined: "This iPhone is already connected to this Kore Cloud and keeps the vault in sync. There is nothing to do."
        case .connecting: "Connecting to your Kore Cloud…"
        case .pulling: "Bringing in your notes. You can close this: it carries on."
        case .done: error == nil ? "This iPhone keeps the vault in sync with your Mac and your agents, the moment anything changes." : "Connected. Kore Cloud will try again on its own."
        }
    }

    private static let differs = "Where a note differs, Kore Cloud's version is kept and this copy moves to the trash, so nothing is lost. Private notes never leave this iPhone."

    @ViewBuilder private var pickStep: some View {
        if DataScannerViewController.isSupported {
            Section {
                Button { scanning = true } label: {
                    HStack(spacing: Tokens.space3) {
                        KoreIcon(name: "Locate", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                        Text("Scan the code on your Mac").foregroundStyle(Color(token: Tokens.text))
                        Spacer()
                    }
                    .frame(minHeight: KoreLayout.rowSingle)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("join-scan")
            }
        }
        Section {
            HStack(spacing: KoreLayout.glyphGap) {
                KoreGlyph(name: "Link")
                TextField("Link from your Mac", text: $typed)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit { Task { await connect(typed) } }
                    .accessibilityIdentifier("pairing-link")
                Button {
                    Task { await connect(typed.isEmpty ? Self.pasted : typed) }
                } label: {
                    Text(typed.isEmpty ? "Paste" : "Connect")
                        .font(.kore(.control, .medium))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .padding(.horizontal, Tokens.space4)
                        .padding(.vertical, Tokens.space2)
                        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                        .frame(minHeight: KoreLayout.rowSingle)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pairing-paste")
            }
            .frame(minHeight: KoreLayout.rowSingle)
        } footer: {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                if let error {
                    Text(error).foregroundStyle(Color(token: Tokens.destructive)).accessibilityIdentifier("join-error")
                }
                Text(Self.differs)
            }
            .font(.kore(.secondary))
        }
    }

    private var progressStep: some View {
        Section {
            HStack(spacing: Tokens.space3) {
                ProgressView()
                Text(step == .connecting ? "Connecting…" : "\(cloud.notesInSync.formatted()) notes in sync")
                    .foregroundStyle(Color(token: Tokens.text))
                    .monospacedDigit()
                    .accessibilityIdentifier("join-progress")
                Spacer()
            }
            .frame(minHeight: KoreLayout.rowSingle)
        }
    }

    private var askStep: some View {
        Section {
            wideButton("Connect") {
                guard let link = pending else { return }
                step = .pick
                Task { await connect(link, sure: true) }
            }
            .accessibilityIdentifier("join-replace")
        }
    }

    private var doneStep: some View {
        Group {
            Section {
                HStack(spacing: KoreLayout.glyphGap) {
                    KoreGlyph(name: error == nil ? "Check" : "CloudOff", tint: error == nil ? Tokens.accent : Tokens.textSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Kore Cloud is on").font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.text))
                        Text(error ?? "\(cloud.notesInSync.formatted()) notes in sync")
                            .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: KoreLayout.rowDouble)
                .accessibilityIdentifier("join-done")
            }
            Section {
                wideButton("Done", action: finish)
                    .accessibilityIdentifier("join-finish")
            }
        }
    }

    private func wideButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.kore(.control, .medium))
                .foregroundStyle(Color(token: Tokens.textOnAccent))
                .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
                .background(Capsule().fill(Color(token: Tokens.accentFill)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    /// The clipboard as text: a link copied on the Mac can arrive as a URL
    /// item with no plain text.
    private static var pasted: String {
        UIPasteboard.general.string ?? UIPasteboard.general.url?.absoluteString ?? ""
    }

    /// Connects with a link, however it came. One for the Kore Cloud this
    /// vault already syncs with changes nothing, and one that takes something
    /// over waits for a yes.
    private func connect(_ link: String, sure: Bool = false) async {
        guard step == .pick else { return }
        error = nil
        if !sure, let url = CloudClient.parsePairingLink(link)?.url {
            switch cloud.invite(to: url) {
            case .first: break
            case .known: (pending, step) = (link, .joined); return
            case let found: (pending, step) = (link, .ask(found)); return
            }
        }
        step = .connecting
        do {
            try await session.connectCloud(link: link)
            typed = ""
            if case .synced = cloud.status { step = .done } else { step = .pulling }
        } catch {
            self.error = error.localizedDescription
            step = .pick
        }
    }

    private func finish() {
        onDone()
        dismiss()
    }
}
