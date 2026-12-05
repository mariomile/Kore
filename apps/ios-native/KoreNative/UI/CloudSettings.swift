import SwiftUI
import VisionKit

/// Settings, Sync: connect this iPhone to Kore Cloud with the code the Mac
/// shows (Settings, Sync, Add iPhone), see that it is in step, settle a
/// paused deletion, or disconnect.
struct CloudSettingsView: View {
    @Environment(KoreCloudSync.self) private var cloud
    /// A pairing link that opened the app (`korenative://pair?…`): joins at once.
    var link: String? = nil

    @State private var typed = ""
    @State private var connecting = false
    @State private var error: String?
    @State private var scanning = false
    @State private var confirmDisconnect = false
    @State private var confirmDelete = false

    var body: some View {
        List {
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
    }

    // MARK: Not connected

    @ViewBuilder private var notConnected: some View {
        Section {
            VStack(spacing: Tokens.space3) {
                KoreIcon(name: "Cloud", size: 40).foregroundStyle(Color(token: Tokens.accent))
                Text("Sync with your Mac").font(.inter(20, .semibold)).foregroundStyle(Color(token: Tokens.text))
                Text("Your notes stay in step with Kore on your Mac and with the agents you connect. Private notes never leave this iPhone.")
                    .font(.inter(15))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Tokens.space4)
            .listRowBackground(Color.clear)
        }
        .listRowSeparator(.hidden)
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
        } header: { SectionTitle(text: "Kore Cloud") }
        .listRowSeparator(.hidden)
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
        switch status {
        case .off: ("Cloud", "Starting", nil, Color(token: Tokens.textSecondary))
        case .syncing: ("Refresh", "Syncing", nil, Color(token: Tokens.textSecondary))
        case .synced(let date): ("Check", "In sync", "Updated \(date.formatted(.relative(presentation: .named)))", Color(token: Tokens.accent))
        case .offline(let message): ("CloudOff", "Not syncing", message, Color(token: Tokens.textSecondary))
        case .paused: ("AlertTriangle", "Paused", "Nothing has been deleted.", Color(token: Tokens.destructive))
        }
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
