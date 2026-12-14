import SwiftUI

/// The vault switcher (mobile/screens/graphs.tsx): iCloud Drive vaults first,
/// because they sync across devices, then the ones on this device, each a
/// row with a check on the open one. A tap switches; the whole app is rebuilt
/// on the new vault. New vault opens a sheet. The lists are read again every
/// time the screen opens: another device may have added a vault.
struct VaultsScreen: View {
    @Environment(VaultSession.self) private var session
    @State private var pending: String?
    @State private var error: String?
    @State private var creating: VaultEntry.Storage?
    @State private var picking = false
    /// With Kore Cloud on, iCloud vaults are listed but closed (VaultSession refuses them too).
    @State private var cloudOn = KoreCloudSync.isOn

    private var storage: VaultSession.Storage { session.storage }
    private var busy: Bool { pending != nil }

    /// The harness's folder is not in either list: show it as the open one.
    private var openElsewhere: VaultEntry? {
        session.entry.flatMap { $0.storage == .folder ? $0 : nil }
    }

    var body: some View {
        List {
            Section {
                if storage.resolving {
                    HStack(spacing: Tokens.space3) {
                        ProgressView()
                        Text("Looking for your notes…").foregroundStyle(Color(token: Tokens.textMuted))
                    }
                    .frame(minHeight: 44)
                } else {
                    ForEach(storage.icloud) { row($0, closed: cloudOn) }
                    if storage.documents != nil, !cloudOn {
                        newRow(.icloud)
                    }
                }
            } header: { SectionTitle(text: "iCloud Drive") } footer: {
                if !storage.resolving {
                    Text(cloudOn ? "Kore Cloud is on, so your notes stay on this iPhone and sync through Kore Cloud. iCloud Drive comes back if you disconnect Kore Cloud." : storage.documents == nil ? "iCloud Drive isn’t available on this device." : "Syncs with Kore on your other devices.")
                        .font(.inter(13))
                }
            }
            .listRowSeparator(.hidden)

            Section {
                if let openElsewhere { row(openElsewhere) }
                ForEach(storage.device) { row($0) }
                newRow(.device)
            } header: { SectionTitle(text: "This device") } footer: {
                Text("Notes stay on this device.").font(.inter(13))
            }
            .listRowSeparator(.hidden)

            Section {
                ForEach(storage.picked) { row($0) }
                Button { picking = true } label: {
                    Label { Text("Open a folder").foregroundStyle(Color(token: Tokens.accent)) } icon: {
                        KoreIcon(name: "FolderOpen", size: 20).foregroundStyle(Color(token: Tokens.accent))
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .disabled(busy)
                .accessibilityIdentifier("open-folder-vault")
            } header: { SectionTitle(text: "Files") } footer: {
                Text(cloudOn ? "Any folder in Files works as a vault, as it is. With Kore Cloud on, a folder in iCloud Drive can't be used." : "Any folder in Files works as a vault, as it is: On My iPhone, a drive, or another app's storage.")
                    .font(.inter(13))
            }
            .listRowSeparator(.hidden)

            if let error {
                Section { VaultNotice(tone: .error, error).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
                    .listRowSeparator(.hidden)
            }
        }
        .font(.inter(15))
        .koreList()
        .navigationTitle("Vaults")
        .navigationBarTitleDisplayMode(.inline)
        .task { await session.refreshStorage() }
        .sheet(item: $creating) { kind in
            NewVaultSheet(storage: kind)
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            guard case let .success(url) = result else { return }
            error = nil
            Task {
                do { try await session.openFolder(url) } catch { self.error = error.localizedDescription }
            }
        }
        .accessibilityIdentifier("vaults")
    }

    private func row(_ vault: VaultEntry, closed: Bool = false) -> some View {
        let selected = session.entry?.id == vault.id
        return Button {
            guard !busy, !selected else { return }
            pending = vault.id
            error = nil
            Task {
                do { try await session.switchTo(vault) } catch { self.error = error.localizedDescription }
                pending = nil
            }
        } label: {
            HStack(spacing: Tokens.space3) {
                KoreIcon(name: "Folder", size: 20).foregroundStyle(Color(token: closed ? Tokens.textMuted : Tokens.textSecondary))
                Text(vault.name).foregroundStyle(Color(token: closed ? Tokens.textMuted : Tokens.text)).lineLimit(1)
                Spacer(minLength: 0)
                if pending == vault.id {
                    ProgressView()
                } else if selected {
                    KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent))
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .disabled((busy && pending != vault.id) || (closed && !selected))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func newRow(_ kind: VaultEntry.Storage) -> some View {
        Button { creating = kind } label: {
            Label { Text("New vault").foregroundStyle(Color(token: Tokens.accent)) } icon: {
                KoreIcon(name: "Plus", size: 20).foregroundStyle(Color(token: Tokens.accent))
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .disabled(busy)
        .accessibilityIdentifier(kind == .icloud ? "new-icloud-vault" : "new-device-vault")
    }
}

extension VaultEntry.Storage: Identifiable {
    var id: String { rawValue }
}

/// New vault: a name and where it lives. A taken name is said at once; a
/// failure keeps the sheet open with the reason.
struct NewVaultSheet: View {
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var kind: VaultEntry.Storage
    @State private var typed: String?
    @State private var pending = false
    @State private var error: String?

    private let cloudOn = KoreCloudSync.isOn

    init(storage: VaultEntry.Storage) {
        _kind = State(initialValue: KoreCloudSync.isOn ? .device : storage)
    }

    private var existing: [VaultEntry] { kind == .icloud ? session.storage.icloud : session.storage.device }
    private var name: String { typed ?? (kind == .icloud && existing.isEmpty ? "Notes" : "") }
    private var clean: String? { VaultLibrary.clean(name) }
    private var taken: Bool { clean.map { VaultLibrary.isTaken($0, in: existing) } ?? false }
    private var icloudAvailable: Bool { session.storage.documents != nil }
    private var canCreate: Bool { clean != nil && !taken && !pending && (kind == .device || icloudAvailable) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.space5) {
                    VaultTextField(label: "Name", text: Binding(get: { name }, set: { typed = $0; error = nil }),
                                   prompt: existing.isEmpty ? "" : "New name", invalid: taken, disabled: pending, submit: create)
                    VStack(alignment: .leading, spacing: Tokens.space2) {
                        Text("Storage")
                            .font(.inter(13, .medium))
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                        Picker("Storage", selection: $kind) {
                            Text("iCloud Drive").tag(VaultEntry.Storage.icloud)
                            Text("This device").tag(VaultEntry.Storage.device)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .disabled(pending || cloudOn)
                        Text(cloudOn ? "Kore Cloud is on, so new vaults stay on this iPhone." : kind == .icloud
                             ? (icloudAvailable ? "Syncs with Kore on your other devices." : "iCloud Drive isn’t available on this device.")
                             : "Notes stay on this device.")
                            .font(.inter(13))
                            .foregroundStyle(Color(token: Tokens.textMuted))
                    }
                    if taken {
                        Text(kind == .icloud ? "That name already exists in iCloud Drive." : "That name already exists on this device.")
                            .font(.inter(13))
                            .foregroundStyle(Color(token: Tokens.destructive))
                    }
                    if let error { VaultNotice(tone: .error, error) }
                    VaultPrimaryButton(title: pending ? "Setting up…" : "Create", busy: pending, disabled: !canCreate, action: create)
                }
                .padding(Tokens.space5)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
            .navigationTitle("New vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                        .disabled(pending)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(pending)
    }

    private func create() {
        guard canCreate, let clean else { return }
        pending = true
        error = nil
        Task {
            do {
                try await session.create(name: clean, storage: kind)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                pending = false
            }
        }
    }
}
