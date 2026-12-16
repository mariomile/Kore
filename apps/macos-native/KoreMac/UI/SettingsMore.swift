import AppKit
import EventKit
import SwiftUI

// MARK: Connected apps

/// Settings > Connected apps (Tauri's integrations section): one card per
/// source, two to a row, each with its logo, what it brings and whether it
/// is on. A card opens its own settings in place, with a way back.
struct ConnectedAppsSettings: View {
    enum Card: Hashable { case connector(ConnectorID), calendar }

    @Environment(MacSession.self) private var session
    @State private var open: Card?
    private let sync = ConnectorSync.shared
    private let calendar = MacDayEvents.shared

    var body: some View {
        if let open {
            VStack(alignment: .leading, spacing: MacTokens.space4) {
                SettingsButton(title: "Connected apps", icon: "ChevronLeft", kind: .link) {
                    withAnimation(MacTokens.smooth) { self.open = nil }
                }
                switch open {
                case .connector(let id): ConnectorDetail(id: id)
                case .calendar: CalendarDetail()
                }
            }
            .transition(.opacity)
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: MacTokens.space3), GridItem(.flexible(), spacing: MacTokens.space3)],
                      alignment: .leading, spacing: MacTokens.space3) {
                ForEach(ConnectorDef.all, id: \.id) { def in
                    AppCard(logo: Image(def.id == .granola ? "LogoGranola" : "LogoReadwise"), title: def.label, detail: def.detail,
                            status: status(def.id)) { show(.connector(def.id)) }
                }
                AppCard(logo: nil, title: "Calendar", detail: "Your Mac’s calendars: today’s meetings on the daily page, read where they live.",
                        status: calendar.status == .fullAccess ? "On" : "Off") { show(.calendar) }
            }
            .transition(.opacity)
        }
    }

    private func show(_ card: Card) { withAnimation(MacTokens.smooth) { open = card } }

    private func status(_ id: ConnectorID) -> String {
        guard sync.connected.contains(id) else { return "Not connected" }
        if sync.running.contains(id) { return "Syncing…" }
        if !sync.current(id).enabled { return "Paused" }
        if let at = sync.current(id).lastSyncedAt { return "Synced \(RelativeDay.recency(at))" }
        return "Connected"
    }

    private struct AppCard: View {
        let logo: Image?
        let title: String
        let detail: String
        let status: String
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 0) {
                    Group {
                        if let logo { logo.resizable().scaledToFit() } else {
                            KoreIcon(name: "CalendarDays", size: 20).foregroundStyle(MacTokens.text)
                        }
                    }
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(MacTokens.surfaceApp))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.bottom, MacTokens.space3)
                    Text(title).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                    Text(detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                        .lineLimit(2, reservesSpace: true)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                    HStack {
                        Text(status).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                        Spacer()
                        KoreIcon(name: "ChevronRight", size: 14).foregroundStyle(MacTokens.textMuted)
                            .offset(x: hovering ? 2 : 0)
                    }
                    .padding(.top, MacTokens.space4)
                }
                .padding(MacTokens.space4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hovering ? MacTokens.surfaceHover : MacTokens.surface))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MacTokens.textMuted.opacity(0.2), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.korePlain)
            .onHover { on in withAnimation(MacTokens.fade) { hovering = on } }
        }
    }
}

/// One source: its key while it is not connected; once it is, the switch,
/// where its notes go, when it last ran, Sync now and Disconnect.
private struct ConnectorDetail: View {
    let id: ConnectorID
    @Environment(MacSession.self) private var session
    @State private var token = ""
    @State private var importPast = false
    @State private var busy = false
    @State private var problem: String?
    private let sync = ConnectorSync.shared

    private var def: ConnectorDef { ConnectorDef.of(id) }

    var body: some View {
        SettingsSection(def.label) {
            if sync.connected.contains(id) { connected } else { connect }
        }
    }

    @ViewBuilder private var connect: some View {
        SettingsField(def.tokenLabel, def.tokenHint ?? def.detail) {
            HStack(spacing: MacTokens.space2) {
                SettingsTextField(placeholder: "Paste your \(def.tokenNoun)", text: $token, mono: true, width: 300, secure: true)
                SettingsButton(title: "Get \(def.tokenNoun)", icon: "ExternalLink", kind: .link) { NSWorkspace.shared.open(def.tokenURL) }
            }
        }
        SettingsSwitch("Import past items", "Off brings in only what is new from now, so notes another app already wrote stay single.", isOn: $importPast)
        HStack(spacing: MacTokens.space2) {
            SettingsButton(title: busy ? "Connecting…" : "Connect", kind: .primary,
                           disabled: busy || token.trimmingCharacters(in: .whitespaces).isEmpty || session.store == nil) { join() }
            if let problem {
                Text(problem).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
            }
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.bottom, 14)
    }

    @ViewBuilder private var connected: some View {
        SettingsSwitch("Sync", "Checks for new items every few minutes while Kore Native is open.", isOn: Binding(
            get: { sync.current(id).enabled },
            set: { on in sync.update(id) { $0.enabled = on } }))
        LabeledRow("Folder", "Where its notes land, one Markdown file per item.") {
            Text(sync.current(id).folder ?? def.defaultFolder).font(.system(size: 12, design: .monospaced)).foregroundStyle(MacTokens.textSecondary)
        }
        LabeledRow("Last run", outcome) {
            HStack(spacing: MacTokens.space2) {
                SettingsButton(title: sync.running.contains(id) ? "Syncing…" : "Sync now", icon: "Refresh",
                               disabled: sync.running.contains(id) || session.koreAppRunning) { sync.syncNow(id) }
                SettingsButton(title: "Disconnect", kind: .danger) { sync.disconnect(id) }
            }
        }
        if session.koreAppRunning {
            SettingsNote("Kore is open and brings \(def.label) in itself, so this app waits.")
        }
    }

    private var outcome: String {
        switch sync.outcome[id] {
        case .failed(let why): return "Failed: \(why)"
        case .synced(let created, let updated):
            let at = sync.current(id).lastSyncedAt.map { " · \(RelativeDay.recency($0))" } ?? ""
            return created + updated == 0 ? "Up to date\(at)" : "\(created) new, \(updated) updated\(at)"
        case nil:
            return sync.current(id).lastSyncedAt.map { "Synced \(RelativeDay.recency($0))" } ?? "Not run yet"
        }
    }

    private func join() {
        if let store = session.store, sync.connected.isEmpty { sync.attach(store) }
        busy = true
        problem = nil
        Task {
            do {
                try await sync.connect(id, token: token, importPast: importPast)
                token = ""
            } catch {
                problem = error.localizedDescription
            }
            busy = false
        }
    }
}

/// The calendar on the daily page: ask once, or the way to System Settings.
private struct CalendarDetail: View {
    private let calendar = MacDayEvents.shared

    var body: some View {
        SettingsSection("Calendar") {
            LabeledRow("Today’s meetings", detail) {
                switch calendar.status {
                case .fullAccess: SettingsPill(text: "On")
                case .notDetermined:
                    SettingsButton(title: "Allow access", kind: .primary) { Task { await calendar.requestAccess() } }
                default:
                    SettingsButton(title: "Open System Settings", icon: "ExternalLink") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
                    }
                }
            }
            SettingsNote("One click on a meeting writes it into the daily note as plain Markdown. Calendar access stays on this Mac.")
        }
    }

    private var detail: String {
        switch calendar.status {
        case .fullAccess: "They show in the daily page’s right panel."
        case .notDetermined: "Kore asks macOS once for your calendars."
        default: "macOS has calendar access off for Kore Native."
        }
    }
}

// MARK: Vault

/// Settings > Vault > Search (search-section.tsx's Rebuild index). Kore
/// Native searches the files themselves, so there is no model to download.
private struct SearchSettings: View {
    @Environment(MacSession.self) private var session
    @State private var rebuilding = false
    @State private var rebuilt: Int?

    var body: some View {
        SettingsSection("Search") {
            LabeledRow("Rebuild index", "Kore keeps a list of your notes for search, links and Spotlight. If results ever look stale or incomplete, rebuild it. Your notes are never changed.") {
                SettingsButton(title: rebuilding ? "Rebuilding…" : rebuilt.map { "\($0) notes read" } ?? "Rebuild", disabled: rebuilding) {
                    guard !rebuilding else { return }
                    rebuilding = true
                    Task {
                        await session.rebuildIndex()
                        rebuilt = session.store?.notes.count
                        rebuilding = false
                    }
                }
            }
        }
    }
}

/// Settings > Vault: the folder, another vault, and the danger zone.
struct VaultSettings: View {
    @Environment(MacSession.self) private var session
    @State private var confirmDelete = false

    var body: some View {
        SettingsSection("Folder") {
            if let root = session.store?.vault.root {
                LabeledRow(root.lastPathComponent, root.deletingLastPathComponent().path(percentEncoded: false)) {
                    HStack(spacing: MacTokens.space2) {
                        SettingsButton(title: "Show in Finder", icon: "Folder") { NSWorkspace.shared.activateFileViewerSelecting([root]) }
                        SettingsButton(title: "Open another…") { session.chooseVault() }
                    }
                }
                SettingsNote("Plain Markdown files. The folder opens in Obsidian and any editor as it is.")
            } else {
                LabeledRow("No vault open", "Pick a folder of Markdown notes.") {
                    SettingsButton(title: "Open a vault…", kind: .primary) { session.chooseVault() }
                }
            }
        }
        if session.store != nil { SearchSettings() }
        if let store = session.store, FileManager.default.fileExists(atPath: store.vault.root.appending(path: ".obsidian").path(percentEncoded: false)) {
            ConvertSettings(store: store)
        }
        if let root = session.store?.vault.root {
            SettingsSection("Danger zone") {
                LabeledRow("Forget vault", "Kore Native stops opening this folder. Your notes stay where they are.") {
                    SettingsButton(title: "Forget", kind: .danger) { close() }
                }
                LabeledRow("Delete vault", "Moves the whole folder to the Trash. You can put it back from there.") {
                    SettingsButton(title: "Delete…", kind: .danger) { confirmDelete = true }
                }
            }
            .alert("Move “\(root.lastPathComponent)” to the Trash?", isPresented: $confirmDelete) {
                Button("Move to Trash", role: .destructive) {
                    NSWorkspace.shared.recycle([root]) { _, _ in }
                    close()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Every note in it goes with it. Notes already synced stay in Kore Cloud’s Recently deleted.")
            }
        }
    }

    private func close() {
        session.showsSettings = false
        session.closeVault()
    }
}

// MARK: About

/// Settings > About Kore: the version and what's new, updates, and the
/// memory this app holds (Tauri's About and Updates).
struct AboutSettings: View {
    @Environment(MacSession.self) private var session
    @State private var autoUpdate = Updates.shared.installsAutomatically
    @State private var memory = MemoryUse.now()

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    var body: some View {
        SettingsSection("About") {
            LabeledRow("Kore Native for Mac") {
                HStack(spacing: MacTokens.space3) {
                    Text("v\(version)").font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
                    SettingsButton(title: "What’s new", icon: "Sparkles") {
                        session.showsSettings = false
                        session.showsWhatsNew = true
                    }
                }
            }
            SettingsField("Memory", "What this app holds right now. Kore Native has no web view, so this is all of it.") {
                VStack(spacing: 6) {
                    row("Footprint", memory.footprint)
                    row("Peak", memory.peak)
                    row("Resident (RSS)", memory.resident)
                    HStack {
                        SettingsButton(title: "Refresh") { memory = MemoryUse.now() }
                        Spacer()
                    }
                    .padding(.top, 6)
                }
            }
        }
        SettingsSection("Updates") {
            SettingsSwitch("Install updates automatically",
                           Updates.shared.available
                           ? "Kore downloads new versions in the background and opens the new one the next time you start it."
                           : "This build doesn’t update itself. Install the signed DMG from the Kore releases page.",
                           isOn: $autoUpdate)
                .disabled(!Updates.shared.available)
                .onChange(of: autoUpdate) { _, on in Updates.shared.installsAutomatically = on }
            LabeledRow("New version", "Kore checks once a day on its own.") {
                SettingsButton(title: "Check now", disabled: !Updates.shared.available) { Updates.shared.check() }
            }
        }
        SettingsSection("Privacy") {
            SettingsNote("Your notes stay plain Markdown files in your folder. Notes marked private never leave this Mac.")
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
            Spacer()
            Text(value).font(MacTokens.font(MacTokens.textSm)).monospacedDigit().foregroundStyle(MacTokens.text)
        }
    }
}

/// This process's memory, as Activity Monitor counts it (task_vm_info).
private struct MemoryUse {
    let footprint: String
    let peak: String
    let resident: String

    static func now() -> MemoryUse {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return MemoryUse(footprint: "Unavailable", peak: "Unavailable", resident: "Unavailable") }
        func bytes(_ n: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .memory) }
        return MemoryUse(footprint: bytes(info.phys_footprint), peak: bytes(UInt64(max(0, info.ledger_phys_footprint_peak))), resident: bytes(info.resident_size))
    }
}
