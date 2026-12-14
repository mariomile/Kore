import SwiftUI

/// Settings, Vault: which vault is open and where it lives (the row into the
/// switcher, as Tauri's mobile Settings has it), then what applies to a phone
/// of the Mac's Vault page: Search, Obsidian compatibility, Danger zone.
/// The three groups are views of their own: Settings search shows them in place.
struct VaultPage: View {
    var body: some View {
        List {
            PageIntro(page: .vault)
            VaultStoredGroup()
            VaultSearchGroup()
            VaultManageGroup()
        }
        .font(.inter(15))
        .koreList()
        .navigationTitle("Vault")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The open vault, where it lives and the iCloud state (the `graph` search section).
struct VaultStoredGroup: View {
    @Environment(VaultStore.self) private var store
    @Environment(VaultSession.self) private var session

    private var entry: VaultEntry? { session.entry }

    var body: some View {
        Group {
            Section {
                NavigationLink {
                    VaultsScreen()
                } label: {
                    HStack(spacing: Tokens.space3) {
                        KoreIcon(name: "Folder", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                        Text(store.vault.root.lastPathComponent).lineLimit(1)
                        Spacer(minLength: Tokens.space2)
                        Text(entry?.storageLabel ?? "").foregroundStyle(Color(token: Tokens.textMuted))
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityIdentifier("vault-row")
            } footer: {
                Text("Tap to open another vault or make a new one.").font(.inter(13))
            }
            .listRowSeparator(.hidden)

            Section {
                LabeledContent("Notes", value: "\(store.notes.count)").frame(minHeight: 44)
                LabeledContent("Stored in", value: entry?.storageLabel ?? "").frame(minHeight: 44)
                LabeledContent("List from", value: store.source == .index ? "Kore index" : "Folder walk").frame(minHeight: 44)
            }
            .listRowSeparator(.hidden)

            if let icloud = session.icloud { ICloudSection(icloud: icloud) }
        }
    }
}

/// Semantic search and reload (the `search` search section).
struct VaultSearchGroup: View {
    @Environment(VaultStore.self) private var store
    @State private var reloading = false
    @State private var semantic = SemanticPrefs.enabled
    @State private var semanticStatus: String?

    var body: some View {
        Group {
            Section {
                Toggle("Semantic search", isOn: $semantic)
                    .tint(Color(token: Tokens.accent))
                    .frame(minHeight: 44)
                    .onChange(of: semantic) { _, on in
                        SemanticPrefs.enabled = on
                        if on { Task { await SemanticIndex.shared.update(store.notes, root: store.vault.root); await refreshStatus() } }
                        else { semanticStatus = nil }
                    }
                    .accessibilityIdentifier("semantic-search")
                if semantic, let semanticStatus {
                    LabeledContent("Status", value: semanticStatus).frame(minHeight: 44)
                }
                Button {
                    guard !reloading else { return }
                    reloading = true
                    Task {
                        await store.load()
                        let notes = store.notes, root = store.vault.root
                        await SemanticIndex.shared.update(notes, root: root)
                        reloading = false
                    }
                } label: {
                    HStack(spacing: Tokens.space3) {
                        if reloading { ProgressView() } else { KoreIcon(name: "Refresh", size: 20).foregroundStyle(Color(token: Tokens.textSecondary)) }
                        Text(reloading ? "Reloading…" : "Reload notes").foregroundStyle(Color(token: Tokens.text))
                        Spacer()
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .disabled(reloading)
            } header: { SectionTitle(text: "Search") } footer: {
                Text("Find notes by meaning in search and chat, in any language. It runs on this iPhone. Kore reads your notes again and refreshes search when you reload; your notes are never changed.")
                    .font(.inter(13))
            }
            .listRowSeparator(.hidden)
            .task(id: semantic) { await refreshStatus() }
        }
    }

    /// "Ready, N notes", or "Indexing…" while the first pass runs.
    private func refreshStatus() async {
        guard semantic else { return }
        for _ in 0..<40 {
            let state = await SemanticIndex.shared.status()
            semanticStatus = state.building ? "Indexing… \(state.notes) notes" : "Ready, \(state.notes) notes"
            if !state.building { return }
            try? await Task.sleep(for: .seconds(1.5))
        }
    }
}

/// Obsidian compatibility and the danger zone (the rest of the `graph` search section).
struct VaultManageGroup: View {
    @Environment(VaultStore.self) private var store
    @Environment(VaultSession.self) private var session
    @State private var report: VaultCompatReport?
    @State private var scanning = false
    @State private var deleting = false
    /// Convert to Kore layout sits between the compatibility report and the
    /// danger zone, as on the Mac; Settings search shows it as its own section.
    var withConvert = true

    private var entry: VaultEntry? { session.entry }

    var body: some View {
        Group {
            if store.vault.isObsidian { compat }
            if withConvert, store.vault.isObsidian { ConvertControls() }

            Section {
                Button(role: .destructive) { deleting = true } label: {
                    HStack(spacing: Tokens.space3) {
                        KoreIcon(name: "Trash", size: 20)
                        Text("Delete vault")
                        Spacer()
                    }
                    .foregroundStyle(Color(token: Tokens.destructive))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("delete-vault")
            } header: { SectionTitle(text: "Danger zone") } footer: {
                Text(entry?.storage == .icloud
                     ? "Moves the vault and everything in it to the trash, on every device that uses it."
                     : "Moves the vault and everything in it to the trash.")
                    .font(.inter(13))
            }
            .listRowSeparator(.hidden)
            .sheet(isPresented: $deleting) { DeleteVaultSheet() }
        }
    }

    // MARK: Obsidian compatibility

    @ViewBuilder private var compat: some View {
        Section {
            if let report {
                if report.groups.isEmpty {
                    Label { Text("Nothing Kore draws differently") } icon: { KoreIcon(name: "CheckCircle", size: 20).foregroundStyle(Color(token: Tokens.success)) }
                        .frame(minHeight: 44)
                }
                ForEach(report.groups) { group in
                    NavigationLink {
                        CompatGroupPage(group: group)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(group.label).font(.inter(15, .medium))
                                Spacer(minLength: Tokens.space2)
                                Text("\(group.notes.count)").foregroundStyle(Color(token: Tokens.textMuted))
                            }
                            Text(group.hint).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                        .padding(.vertical, Tokens.space2)
                    }
                }
            }
            Button {
                guard !scanning else { return }
                scanning = true
                let vault = store.vault, paths = store.notes.map(\.path)
                Task {
                    report = await Task.detached(priority: .userInitiated) { vault.compatReport(of: paths) }.value
                    scanning = false
                }
            } label: {
                HStack(spacing: Tokens.space3) {
                    if scanning { ProgressView() } else { KoreIcon(name: "Refresh", size: 20).foregroundStyle(Color(token: Tokens.textSecondary)) }
                    Text(report == nil ? "Check this vault" : "Check again").foregroundStyle(Color(token: Tokens.text))
                    Spacer()
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .disabled(scanning)
        } header: { SectionTitle(text: "Obsidian compatibility") } footer: {
            Text(report.map { "Read \($0.scanned) notes\($0.skipped > 0 ? ", skipped \($0.skipped) not on this iPhone yet" : ""). Nothing here changes a file." }
                 ?? "This vault has Obsidian settings. Check what it holds that Kore doesn’t draw yet: plugin blocks, Templater commands, some diagrams.")
                .font(.inter(13))
        }
        .listRowSeparator(.hidden)
    }
}

/// The notes behind one compatibility kind.
private struct CompatGroupPage: View {
    let group: VaultCompatGroup
    var body: some View {
        List {
            Section {
                ForEach(group.notes) { note in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.title + (note.details.isEmpty ? "" : " · " + note.details.joined(separator: ", ")))
                            .font(.inter(15, .medium))
                            .lineLimit(1)
                        Text(note.path).font(.inter(12)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                    }
                    .frame(minHeight: 44, alignment: .leading)
                }
            } footer: { Text(group.hint).font(.inter(13)) }
            .listRowSeparator(.hidden)
        }
        .font(.inter(15))
        .koreList()
        .navigationTitle(group.label)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// An iCloud vault's page section: notes still arriving from other devices,
/// and a button to ask again (the pull-down gesture on the lists opens
/// search, so the manual refresh lives here).
private struct ICloudSection: View {
    let icloud: ICloudRefresh

    private var status: String {
        if icloud.pending > 0 { return "Downloading \(icloud.pending) \(icloud.pending == 1 ? "note" : "notes") from iCloud" }
        if icloud.checking { return "Checking iCloud…" }
        return icloud.checkedAt == nil ? "Up to date" : "Up to date · checked \(icloud.checkedAt!.formatted(.relative(presentation: .named)))"
    }

    var body: some View {
        Section {
            HStack(spacing: Tokens.space3) {
                if icloud.pending > 0 || icloud.checking { ProgressView() } else { KoreIcon(name: "Cloud", size: 20).foregroundStyle(Color(token: Tokens.textSecondary)) }
                Text(status).foregroundStyle(Color(token: Tokens.text))
                Spacer()
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("icloud-status")
            Button { icloud.refreshNow() } label: {
                HStack(spacing: Tokens.space3) {
                    KoreIcon(name: "Refresh", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                    Text("Check now").foregroundStyle(Color(token: Tokens.text))
                    Spacer()
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .disabled(icloud.checking)
        } header: { SectionTitle(text: "iCloud Drive") } footer: {
            Text("Kore asks iCloud for notes edited on your other devices each time you open it.").font(.inter(13))
        }
        .listRowSeparator(.hidden)
    }
}

/// Delete vault (Tauri's Danger zone): type the vault's name to confirm.
private struct DeleteVaultSheet: View {
    @Environment(VaultSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var pending = false
    @State private var error: String?

    private var name: String { store.vault.root.lastPathComponent }
    private var confirmed: Bool { typed == name }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.space5) {
                    Text("This moves the vault’s folder, \(name), and everything inside it to the trash. Type the name to confirm.")
                        .font(.inter(15))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                    VaultTextField(label: "Vault name", text: $typed, prompt: name, disabled: pending, autocapitalize: false, submit: delete)
                    if let error { VaultNotice(tone: .error, error) }
                    Button(action: delete) {
                        HStack(spacing: Tokens.space2) {
                            if pending { ProgressView().tint(.white) }
                            Text(pending ? "Deleting…" : "Delete vault").font(.inter(16, .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Capsule().fill(Color(token: Tokens.destructive)))
                        .opacity(confirmed && !pending ? 1 : 0.4)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                    .disabled(!confirmed || pending)
                    .accessibilityIdentifier("confirm-delete-vault")
                }
                .padding(Tokens.space5)
            }
            .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
            .navigationTitle("Delete vault?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }.disabled(pending)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(pending)
    }

    private func delete() {
        guard confirmed, !pending else { return }
        pending = true
        error = nil
        Task {
            do { try await session.deleteOpenVault() } catch {
                self.error = error.localizedDescription
                pending = false
            }
        }
    }
}
