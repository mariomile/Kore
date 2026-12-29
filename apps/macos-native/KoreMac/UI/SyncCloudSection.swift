import SwiftUI

/// Settings > Sync, the part on Kore Cloud: once connected, the devices that
/// sync, the space used and the service; before, setting it up or joining
/// one with a pairing link.
struct KoreCloudSection: View {
    let cloud: KoreCloudSync
    @Environment(MacSession.self) private var session
    @State private var link = ""
    @State private var pairing = false
    @State private var settingUp = false
    @State private var joining = false
    @State private var problem: String?
    @State private var devices: CloudDevices?
    /// The Tauri app keeps a Kore Cloud on this Mac (attributes only: no prompt).
    @State private var koreHasCloud = KoreAppCloud.available
    /// The Kore Cloud this Mac set up for this vault (owner entry), once connected.
    @State private var owner: KoreAppCloud.Owner?
    @State private var adding = false

    var body: some View {
        Group {
            if cloud.connected { connected } else { disconnected }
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

    @ViewBuilder private var connected: some View {
        SettingsSection("Devices") {
            if let devices {
                ForEach(devices.devices) { device in
                    let mine = device.id == cloud.access?.deviceId
                    // The Mac that set Kore Cloud up holds the owner key: it alone adds and removes devices.
                    DeviceRow(device: device, mine: mine, onRemove: owner == nil || mine ? nil : { remove(device) })
                }
            } else {
                SettingsNote("Loading…")
            }
            if owner != nil { SettingsAddRow("Add iPhone", tile: true) { adding = true } }
            problemRow
        }
        SettingsSection("Kore Cloud", footer: Self.promise) {
            if let storage = devices?.storage { SpaceMeter(storage: storage, files: devices?.files) }
            // Every device shows it, not only the Mac that set Kore Cloud up.
            if let address = cloud.connectorURL {
                LabeledRow("Address for your agents", "Works even when this Mac is off.") { SettingsCopyPill(address) }
            }
            if let owner {
                KoreCloudOwnerRows(cloud: cloud, owner: owner) { self.owner = nil; koreHasCloud = false }
            }
            LabeledRow("Stop syncing this Mac", "Your notes stay here.") {
                SettingsButton(title: "Disconnect", kind: .removal) { cloud.disconnect() }
            }
        }
    }

    private var disconnected: some View {
        SettingsSection("Kore Cloud", footer: Self.promise) {
            if koreHasCloud {
                // Kore T set Kore Cloud up on this Mac: join it in one click.
                LabeledRow("Kore Cloud is already set up on this Mac", "Kore T, the older app, set it up. macOS asks once whether Kore may read Kore T’s key.") {
                    SettingsButton(title: joining ? "Connecting…" : "Connect to Kore Cloud", kind: .primary, disabled: joining) { joinKore() }
                }
            } else {
                LabeledRow("Sync with your iPhone and your agents", "Changes arrive in seconds, even when this Mac is off. Free, in your own Cloudflare account.") {
                    if !settingUp { SettingsButton(title: "Set up", kind: .primary) { setUp() } }
                }
                if settingUp {
                    KoreCloudSetupField(cloud: cloud, onDone: { settingUp = false; koreHasCloud = KoreAppCloud.available }, onCancel: { settingUp = false })
                }
            }
            LabeledRow("Already on another device?", pairing ? "In Kore on that device: Settings, Sync, Add iPhone, Copy link." : nil) {
                if !pairing { SettingsButton(title: "Use a pairing link") { pairing = true } }
            }
            if pairing {
                SettingsForm {
                    HStack(spacing: MacTokens.space2) {
                        SettingsTextField(placeholder: "kore://pair?…", text: $link, mono: true, width: nil)
                            .onSubmit { join() }
                        SettingsButton(title: joining && !link.isEmpty ? "Connecting…" : "Connect", disabled: joining || link.isEmpty) { join() }
                    }
                }
            }
            problemRow
        }
    }

    private static let promise = "The text of private notes never goes to Kore Cloud. Their pictures and files do, for your own devices only."

    @ViewBuilder private var problemRow: some View {
        if let problem { SettingsProblem(problem) }
    }

    private func setUp() {
        do {
            try KoreCloudSetup.checkCanSetUp()
            problem = nil
            settingUp = true
            KoreCloudSetupField.openTokenPage()
        } catch { problem = error.localizedDescription }
    }

    private func remove(_ device: CloudDevice) {
        guard let owner else { return }
        problem = nil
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

    /// Kore Cloud and iCloud Drive never carry the same vault.
    private func allowed() -> Bool {
        if let id = session.store?.vaultID, KoreCloudSync.isICloud(id) {
            problem = "This vault is in iCloud Drive. Kore Cloud syncs a folder on this Mac only: open one first."
            return false
        }
        return true
    }
}

/// A device that syncs this vault: what it is, its name, when it last did.
private struct DeviceRow: View {
    let device: CloudDevice
    let mine: Bool
    /// Disconnects it, on the Mac with the owner key.
    var onRemove: (() -> Void)? = nil

    var body: some View {
        LabeledRow(device.name, tile: { SettingsTile(icon: device.kind == "mac" ? "Monitor" : "Sym-smartphone") }) {
            HStack(spacing: MacTokens.space2) {
                Text(mine ? "This Mac" : device.lastSeen.map { "Seen \(RelativeDay.recency($0).lowercased())" } ?? "")
                    .font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
                if let onRemove {
                    Menu {
                        Button("Disconnect", role: .destructive, action: onRemove)
                    } label: {
                        KoreIcon(name: "MoreHorizontal", size: 16, spoken: "\(device.name) options").foregroundStyle(MacTokens.textSecondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .padding(.trailing, -6)
                    .help("\(device.name) options")
                }
            }
        }
    }
}

/// How much of the free database is used, and by what.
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
                            Text(part.label).foregroundStyle(MacTokens.textSecondary)
                            Text(part.bytes(parts) > 0 ? Self.size(part.bytes(parts)) : "empty").monospacedDigit().foregroundStyle(MacTokens.text)
                        }
                    }
                }
                .font(MacTokens.secondary)
            }
            if let files {
                let fileShare = files.limitBytes > 0 ? min(1, Double(files.usedBytes) / Double(files.limitBytes)) : 0
                let filesFull = fileShare >= Self.nearFull
                Meter(title: "PDFs and images", used: files.usedBytes, limit: files.limitBytes, full: filesFull,
                      segments: files.usedBytes > 0 ? [(filesFull ? MacTokens.warning : MacTokens.accentFill, files.usedBytes)] : [])
                    .padding(.top, MacTokens.space1)
            }
            Text(note(full: full))
                .font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, SettingsMetrics.inset)
        .padding(.vertical, MacTokens.space2)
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
                    Text(title).font(MacTokens.row).foregroundStyle(MacTokens.text)
                    Spacer()
                    Text("\(used > 0 ? SpaceMeter.size(used) : "0 MB") of \(SpaceMeter.size(limit))")
                        .font(MacTokens.control).monospacedDigit()
                        .foregroundStyle(full ? MacTokens.warning : MacTokens.textSecondary)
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
