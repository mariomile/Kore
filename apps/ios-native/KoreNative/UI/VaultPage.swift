import SwiftUI

/// Settings, Vault: which vault is open and where it lives (the row into the
/// switcher, as Tauri's mobile Settings has it), then what applies to a phone
/// of the Mac's Vault page: Search, Obsidian compatibility, deleting it.
/// The three groups are views of their own: Settings search shows them in place.
struct VaultPage: View {
    var body: some View {
        KorePage {
            VaultStoredGroup()
            VaultSearchGroup()
            VaultManageGroup()
        }
        .koreCollectionTitle("Vault")
    }
}

/// The open vault, where it lives and the iCloud state (the `graph` search section).
struct VaultStoredGroup: View {
    @Environment(VaultStore.self) private var store
    @Environment(VaultSession.self) private var session

    var body: some View {
        Group {
            KoreSection(footer: "Tap to open another vault or make a new one.") {
                KoreLinkRow(row: KoreRow(glyph: "Folder", title: store.vault.root.lastPathComponent, subtitle: session.holding(store.notes.count), accessory: .chevron)) {
                    VaultsScreen()
                }
                .accessibilityIdentifier("vault-row")
            }

            if let icloud = session.icloud { ICloudSection(icloud: icloud) }
        }
    }
}

/// Finding by meaning and reading the vault again (the `search` search section).
struct VaultSearchGroup: View {
    @Environment(VaultStore.self) private var store
    @State private var reloading = false
    @State private var semantic = SemanticPrefs.enabled
    /// How far the reading for it has come, once asked.
    @State private var progress: String?

    var body: some View {
        KoreSection(label: "Search") {
            KoreToggleRow(title: "Find notes by meaning", subtitle: semantic ? "\(progress.map { $0 + ". " } ?? "")Runs on this iPhone." : "Search finds the exact words only.", isOn: $semantic)
                .onChange(of: semantic) { _, on in
                    SemanticPrefs.enabled = on
                    if on {
                        let notes = store.notes, root = store.vault.root
                        Task {
                            let indexed = await Task.detached { SemanticExclusions.indexed(notes, root: root) }.value
                            await SemanticIndex.shared.update(indexed, root: root)
                            await refreshStatus()
                        }
                    }
                    else { progress = nil }
                }
                .accessibilityIdentifier("semantic-search")
            KoreButtonRow(row: KoreRow(title: reloading ? "Reading the vault…" : "Read the vault again", subtitle: "If search looks out of date.",
                                       tint: Tokens.accent, trailingView: reloading ? AnyView(ProgressView()) : nil)) {
                guard !reloading else { return }
                reloading = true
                Task {
                    await store.load()
                    let notes = store.notes, root = store.vault.root
                    let indexed = await Task.detached { SemanticExclusions.indexed(notes, root: root) }.value
                    await SemanticIndex.shared.update(indexed, root: root)
                    reloading = false
                }
            }
            .disabled(reloading)
        }
        .task(id: semantic) { await refreshStatus() }
    }

    /// "Ready, 312 notes", or how many are read while the first pass runs.
    private func refreshStatus() async {
        guard semantic else { return }
        for _ in 0..<40 {
            let state = await SemanticIndex.shared.status()
            progress = state.building ? "\(noteCountLabel(state.notes)) read so far" : "Ready, \(noteCountLabel(state.notes))"
            if !state.building { return }
            try? await Task.sleep(for: .seconds(1.5))
        }
    }
}

/// Obsidian compatibility and deleting the vault (the rest of the `graph` search section).
struct VaultManageGroup: View {
    @Environment(VaultStore.self) private var store
    @Environment(VaultSession.self) private var session
    @State private var report: VaultCompatReport?
    @State private var scanning = false
    @State private var deleting = false
    /// Convert to Kore layout sits between the compatibility report and
    /// deleting, as on the Mac; Settings search shows it as its own section.
    var withConvert = true

    var body: some View {
        Group {
            if store.vault.isObsidian { compat }
            if withConvert, store.vault.isObsidian { ConvertControls() }

            KoreSection(footer: session.entry?.storage == .icloud
                        ? "Everything in it goes to the trash, on every device that uses it."
                        : "Everything in it goes to the trash.") {
                // The sheet sits on the row that opens it, not on the section.
                KoreButtonRow(row: KoreRow(title: "Delete this vault", tint: Tokens.destructive), role: .destructive) { deleting = true }
                    .accessibilityIdentifier("delete-vault")
                    .sheet(isPresented: $deleting) { DeleteVaultSheet() }
            }
        }
    }

    // MARK: Obsidian compatibility

    @ViewBuilder private var compat: some View {
        KoreSection(label: "Obsidian compatibility", footer: report.map { "Read \($0.scanned) notes\($0.skipped > 0 ? ", skipped \($0.skipped) not on this iPhone yet" : ""). Nothing here changes a file." }
                    ?? "This vault has Obsidian settings. Check what it holds that Kore doesn’t draw yet: plugin blocks, Templater commands, some diagrams.") {
            if let report {
                if report.groups.isEmpty {
                    KoreRow(title: "Nothing Kore draws differently", accessory: .check)
                        .padding(.horizontal, Tokens.rowPadding)
                }
                ForEach(report.groups) { group in
                    KoreLinkRow(row: KoreRow(title: group.label, subtitle: group.hint, accessory: .valueChevron("\(group.notes.count)"))) {
                        CompatGroupPage(group: group)
                    }
                }
            }
            KoreButtonRow(row: KoreRow(title: report == nil ? "Check this vault" : "Check again", trailingView: scanning ? AnyView(ProgressView()) : nil)) {
                guard !scanning else { return }
                scanning = true
                let vault = store.vault, paths = store.notes.map(\.path)
                Task {
                    report = await Task.detached(priority: .userInitiated) { vault.compatReport(of: paths) }.value
                    scanning = false
                }
            }
            .disabled(scanning)
        }
    }
}

/// The notes behind one compatibility kind.
private struct CompatGroupPage: View {
    let group: VaultCompatGroup
    var body: some View {
        KorePage {
            KoreSection(footer: group.hint) {
                ForEach(group.notes) { note in
                    KoreRow(title: note.title + (note.details.isEmpty ? "" : " · " + note.details.joined(separator: ", ")), subtitle: note.path)
                        .padding(.horizontal, Tokens.rowPadding)
                }
            }
        }
        .koreCollectionTitle(group.label)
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
        return icloud.checkedAt == nil ? "Up to date" : "Up to date, checked \(icloud.checkedAt!.formatted(.relative(presentation: .named)))"
    }

    var body: some View {
        KoreSection(label: "iCloud Drive", footer: "Kore asks iCloud for notes edited on your other devices each time you open it.") {
            KoreRow(leading: icloud.pending > 0 || icloud.checking ? AnyView(ProgressView()) : AnyView(KoreGlyph(name: "Cloud")), title: status)
                .padding(.horizontal, Tokens.rowPadding)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("icloud-status")
            KoreButtonRow(row: KoreRow(glyph: "Refresh", title: "Check now")) { icloud.refreshNow() }
                .disabled(icloud.checking)
        }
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
            PageScroll {
                VStack(alignment: .leading, spacing: Tokens.space5) {
                    Text("This moves the vault’s folder, \(name), and everything inside it to the trash. Type the name to confirm.")
                        .font(.kore(.control))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                    VaultTextField(label: "Vault name", text: $typed, prompt: name, disabled: pending, autocapitalize: false, submit: delete)
                    if let error { VaultNotice(tone: .error, error) }
                    Button(action: delete) {
                        HStack(spacing: Tokens.space2) {
                            if pending { ProgressView().tint(.white) }
                            Text(pending ? "Deleting…" : "Delete vault").font(.kore(.row, .medium))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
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
        .presentationDragIndicator(.visible)
        .koreFittedDetent(420)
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
