import SwiftUI
import VisionKit

/// Settings, Sync: connect this iPhone to Kore Cloud with the code the Mac
/// shows (Settings, Sync, Add iPhone), see that it is in step, settle a
/// paused deletion, or disconnect.
struct CloudSettingsView: View {
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(VaultSession.self) private var session
    /// A pairing link that opened the app (`korenative://pair?…`): joins at once.
    var link: String? = nil

    @State private var typed = ""
    @State private var connecting = false
    @State private var error: String?
    @State private var scanning = false
    @State private var confirmDisconnect = false
    @State private var confirmDelete = false
    @State private var fleet: CloudDevices?

    var body: some View {
        List {
            PageIntro(page: .sync)
            if cloud.connected { connected } else { notConnected }
        }
        .font(.inter(15))
        .koreList()
        .navigationTitle("Sync")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $scanning) {
            CodeScanner { found in
                scanning = false
                Task { await connect(found) }
            }
            .ignoresSafeArea()
        }
        .task {
            if let link, !cloud.connected { await connect(link) }
        }
        // The devices and the space, again after each sync (it moves them).
        .task(id: cloud.status) {
            guard cloud.connected else { fleet = nil; return }
            fleet = try? await cloud.devices()
        }
    }

    // MARK: Not connected

    @ViewBuilder private var notConnected: some View {
        Section {
            statusHero(icon: "CloudOff", tone: Color(token: Tokens.textSecondary), title: "Sync is off",
                       detail: icloud ? "With iCloud Drive" : "Your notes stay on this device. Pick a way to sync below.")
        }
        .listRowSeparator(.hidden)
        syncWith
        Section {
            if DataScannerViewController.isSupported {
                actionRow("Scan the code on your Mac", icon: "Locate") { scanning = true }
            }
            actionRow("Paste link", icon: "Link") {
                Task { await connect(UIPasteboard.general.string ?? "") }
            }
            TextField("kore://pair?…", text: $typed)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.go)
                .onSubmit { Task { await connect(typed) } }
                .frame(minHeight: 44)
        } header: { SectionTitle(text: "Connect") } footer: {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                if connecting {
                    HStack(spacing: Tokens.space2) { ProgressView(); Text("Connecting…") }
                } else if let error {
                    Text(error).foregroundStyle(Color(token: Tokens.destructive))
                }
                Text("On your Mac: Settings, Sync, Add iPhone. The code works once, for ten minutes.")
            }
            .font(.inter(13))
        }
        .listRowSeparator(.hidden)
        .disabled(connecting)
    }

    // MARK: Connected

    @ViewBuilder private var connected: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 30)) { _ in statusRow }
            if case .paused(let held) = cloud.status { pausedRow(held) }
        }
        .listRowSeparator(.hidden)
        syncWith
        Section {
            if let access = cloud.access {
                LabeledContent("Kore Cloud", value: access.host)
                LabeledContent("This iPhone", value: access.deviceName)
            }
            LabeledContent("Notes in sync", value: "\(cloud.notesInSync)")
            actionRow("Sync now", icon: "Refresh") { cloud.syncSoon() }
                .disabled(cloud.status == .syncing)
        } footer: {
            Text("Private notes, hidden folders and attachments stay on this iPhone.").font(.inter(13))
        }
        .listRowSeparator(.hidden)
        if let fleet {
            Section {
                ForEach(fleet.devices) { device in deviceRow(device) }
                if let storage = fleet.storage { SpaceMeter(storage: storage) }
            } header: { SectionTitle(text: "Devices") } footer: {
                Text("Add an iPhone from Kore on your Mac.").font(.inter(13))
            }
            .listRowSeparator(.hidden)
        }
        Section {
            Button(role: .destructive) { confirmDisconnect = true } label: {
                HStack(spacing: Tokens.space3) {
                    KoreIcon(name: "CloudOff", size: 20)
                    Text("Disconnect this iPhone")
                }
                .foregroundStyle(Color(token: Tokens.destructive))
                .frame(minHeight: 44)
            }
            .confirmationDialog("Disconnect this iPhone?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { cloud.disconnect() }
            } message: {
                Text("Your notes stay on this iPhone. Sync stops until you connect it again from your Mac.")
            }
        }
        .listRowSeparator(.hidden)
    }

    private var icloud: Bool { session.entry?.storage == .icloud }

    /// The page's first line: one round state icon, a headline and what it means.
    private func statusHero(icon: String, tone: Color, title: String, detail: String) -> some View {
        HStack(spacing: Tokens.space3) {
            ZStack {
                Circle().fill(Color(token: Tokens.surfaceHover))
                KoreIcon(name: icon, size: 20).foregroundStyle(tone)
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.inter(15, .semibold)).foregroundStyle(Color(token: Tokens.text))
                Text(detail).font(.inter(13)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(3)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 56)
        .accessibilityElement(children: .combine)
    }

    /// "Sync with": one tile per way to carry the vault; the active one wears
    /// the accent and a check (`SyncMethodTiles`). GitHub sync is set up on
    /// the Mac; this iPhone opens a GitHub repo once, from the vault switcher.
    private var syncWith: some View {
        let active: String? = cloud.connected ? "Kore Cloud" : (icloud ? "iCloud Drive" : nil)
        return Section {
            HStack(spacing: Tokens.space2) {
                tile("Kore Cloud", note: "Instant", icon: "Cloud", active: active == "Kore Cloud")
                tile("GitHub", note: "Your own repo", icon: "GithubMark", active: false)
                tile("iCloud Drive", note: "Apple only", icon: "HardDrive", active: active == "iCloud Drive")
            }
            .listRowInsets(EdgeInsets(top: Tokens.space2, leading: Tokens.space4, bottom: Tokens.space2, trailing: Tokens.space4))
            .listRowBackground(Color.clear)
        } header: { SectionTitle(text: "Sync with") }
        .listRowSeparator(.hidden)
    }

    private func tile(_ name: String, note: String, icon: String, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            ZStack {
                Circle().fill(Color(token: active ? Tokens.accentFill : Tokens.surfaceActive))
                KoreIcon(name: icon, size: 18).foregroundStyle(Color(token: active ? Tokens.textOnAccent : Tokens.text))
            }
            .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.inter(14, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(active ? "On" : note).font(.inter(12)).opacity(active ? 0.8 : 1)
                    .foregroundStyle(active ? Color(token: Tokens.accentSoftText) : Color(token: Tokens.textMuted)).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .foregroundStyle(Color(token: active ? Tokens.accentSoftText : Tokens.text))
        .padding(Tokens.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: active ? Tokens.accentSoft : Tokens.surface)))
        .overlay(alignment: .topTrailing) {
            if active { KoreIcon(name: "Check", size: 14).foregroundStyle(Color(token: Tokens.accent)).padding(Tokens.space3) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var statusRow: some View {
        let (icon, title, detail, tone) = describe(cloud.status)
        return HStack(spacing: Tokens.space3) {
            ZStack {
                Circle().fill(Color(token: Tokens.surfaceHover))
                if cloud.status == .syncing {
                    ProgressView().controlSize(.small)
                } else {
                    KoreIcon(name: icon, size: 20).foregroundStyle(tone)
                }
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.inter(15, .semibold)).foregroundStyle(Color(token: Tokens.text))
                if let detail {
                    Text(detail).font(.inter(13)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 56)
        .accessibilityElement(children: .combine)
    }

    private func describe(_ status: KoreCloudSync.Status) -> (String, String, String?, Color) {
        guard let line = SyncStatusLine(status, step: cloud.step, connected: true) else {
            return ("Cloud", "Starting", nil, Color(token: Tokens.textSecondary))
        }
        let tone: Color = switch line.kind {
        case .synced: Color(token: Tokens.accent)
        case .syncing: Color(token: Tokens.textSecondary)
        case .offline, .review: Color(token: Tokens.warning)
        case .error: Color(token: Tokens.destructive)
        }
        let icon = switch line.kind {
        case .synced: "Check"
        case .syncing: "Refresh"
        case .offline: "CloudOff"
        case .review, .error: "AlertTriangle"
        }
        return (icon, line.label, line.detail, tone)
    }

    private func deviceRow(_ device: CloudDevice) -> some View {
        HStack(spacing: Tokens.space3) {
            ZStack {
                Circle().fill(Color(token: Tokens.surfaceActive))
                KoreIcon(name: device.kind == "mac" ? "Monitor" : "Phone", size: 18).foregroundStyle(Color(token: Tokens.textSecondary))
            }
            .frame(width: 36, height: 36)
            Text(device.name).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
            Spacer(minLength: Tokens.space2)
            Text(device.id == cloud.access?.deviceId ? "This device" : "Seen \(device.lastSeen?.formatted(.relative(presentation: .named)) ?? "a while ago")")
                .font(.inter(13))
                .foregroundStyle(Color(token: Tokens.textMuted))
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private func pausedRow(_ held: CloudSyncEngine.Paused) -> some View {
        let text: String
        switch held {
        case .incoming(let deleted, let tracked):
            text = "Changes from your other devices would delete \(deleted) of \(tracked) notes on this iPhone."
        case .outgoing(let deleted, let tracked):
            text = "This iPhone would delete \(deleted) of \(tracked) notes on your other devices."
        }
        return VStack(alignment: .leading, spacing: Tokens.space3) {
            Text(text).font(.inter(15)).foregroundStyle(Color(token: Tokens.text))
            Text("If you didn't mean to delete them, leave sync paused and check the vault on your Mac.")
                .font(.inter(13)).foregroundStyle(Color(token: Tokens.textSecondary))
            Button(role: .destructive) { confirmDelete = true } label: {
                Text("Delete them").font(.inter(15, .semibold)).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.glass)
            .tint(Color(token: Tokens.destructive))
            .confirmationDialog("Delete these notes?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { cloud.confirmDeletions() }
            } message: {
                Text("Deleted notes go to the vault's trash, where you can still get them back.")
            }
        }
        .padding(.vertical, Tokens.space2)
    }

    private func actionRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.space3) {
                KoreIcon(name: icon, size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                Text(title).foregroundStyle(Color(token: Tokens.text))
                Spacer()
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    private func connect(_ link: String) async {
        error = nil
        connecting = true
        defer { connecting = false }
        do {
            try await cloud.connect(link: link)
            typed = ""
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// How much of Kore Cloud's free database the vault uses, as a bar and in
/// megabytes, amber near the cap (settings-sync-overview, `SyncStorageMeter`).
private struct SpaceMeter: View {
    let storage: CloudDevices.Storage

    /// From here the bar turns amber and says the space is nearly full.
    private static let nearFull = 0.8
    /// Cloudflare counts in binary megabytes: its 500 MB cap is 500 x 1024^2.
    private static let megabyte = 1024.0 * 1024

    private var share: Double { storage.limitBytes > 0 ? min(1, Double(storage.usedBytes) / Double(storage.limitBytes)) : 0 }
    private var isNearFull: Bool { share >= Self.nearFull }

    private func mb(_ bytes: Int) -> String { "\(max(1, Int((Double(bytes) / Self.megabyte).rounded()))) MB" }

    private var resetTime: String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let midnight = utc.nextDate(after: .now, matching: DateComponents(hour: 0), matchingPolicy: .nextTime) ?? .now
        return midnight.formatted(date: .omitted, time: .shortened)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            HStack(alignment: .firstTextBaseline) {
                Text("Space used").foregroundStyle(Color(token: Tokens.text))
                Spacer()
                Text("\(mb(storage.usedBytes)) of \(mb(storage.limitBytes))")
                    .font(.inter(13))
                    .monospacedDigit()
                    .foregroundStyle(Color(token: isNearFull ? Tokens.warning : Tokens.textMuted))
            }
            GeometryReader { box in
                Capsule().fill(Color(token: Tokens.surfaceActive))
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(Color(token: isNearFull ? Tokens.warning : Tokens.accent))
                            .frame(width: max(box.size.width * share, box.size.width * 0.02))
                    }
            }
            .frame(height: 6)
            Text("\(isNearFull ? "Almost full. The free plan holds \(mb(storage.limitBytes)). " : "Free on your Cloudflare. ")On a busy day Cloudflare can pause sync until \(resetTime). Nothing is lost or charged, and sync picks up again by itself.")
                .font(.inter(13))
                .foregroundStyle(Color(token: Tokens.textMuted))
        }
        .padding(.vertical, Tokens.space2)
        .accessibilityElement(children: .combine)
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
