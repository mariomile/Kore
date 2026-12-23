import AppKit
import SwiftUI

/// Settings > Vault: its folder, how search reads it, and leaving it.
struct VaultSettings: View {
    @Environment(MacSession.self) private var session
    @State private var confirmDelete = false

    var body: some View {
        SettingsSection("Folder", footer: "Plain Markdown files. Obsidian and any editor can open them.") {
            if let root = session.store?.vault.root {
                LabeledRow(root.lastPathComponent, (root.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath) {
                    HStack(spacing: MacTokens.space2) {
                        SettingsButton(title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([root]) }
                        SettingsButton(title: "Open another…") { session.chooseVault() }
                    }
                }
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
            SettingsSection("Remove") {
                LabeledRow("Forget this vault", "Kore stops opening it. The folder stays where it is.") {
                    SettingsButton(title: "Forget", kind: .removal) { close() }
                }
                LabeledRow("Delete this vault", "The whole folder goes to the Trash.") {
                    SettingsButton(title: "Delete…", kind: .removal) { confirmDelete = true }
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

/// Settings > Vault > Search: by meaning, with the folders it leaves out,
/// text inside images and PDFs, and reading the vault again. ⌘K runs on
/// Apple's own language model; the agents on this Mac run on the one they
/// share with every Kore (`AgentModel`), downloaded once when turned on.
private struct SearchSettings: View {
    @Environment(MacSession.self) private var session
    @State private var rebuilding = false
    @State private var rebuilt: Int?
    @State private var semantic = SemanticPrefs.enabled
    @State private var semanticStatus: String?
    @State private var excluded: [String] = []
    @State private var folders: [String] = []
    @State private var ocrAuto = AssetOCR.automatic
    @State private var backfilling = false
    @State private var backfilled: AssetOCR.Outcome?

    var body: some View {
        SettingsSection("Search") {
            SettingsSwitch("Find notes by meaning", semantic ? semanticStatus.map { "\($0). Runs on this Mac." } ?? "Runs on this Mac." : "Search finds the exact words only.", isOn: $semantic)
                .onChange(of: semantic) { _, on in
                    SemanticPrefs.enabled = on
                    if on, let store = session.store { MacSemantic.update(store) }
                }
            if semantic { excludedRows }
            agentsRow
            SettingsSwitch("Find text inside images and PDFs", "Read on this Mac. Private notes are skipped.", isOn: $ocrAuto)
                .onChange(of: ocrAuto) { _, on in AssetOCR.automatic = on }
            LabeledRow("Images and PDFs already here", backfilled.map { "\($0.described) read, \($0.skipped) skipped: already read, private or not shown in any note." }) {
                SettingsButton(title: backfilling ? "Reading…" : "Read them now", working: backfilling) {
                    guard let root = session.store?.vault.root else { return }
                    backfilling = true
                    Task {
                        backfilled = await AssetOCR.run(root: root)
                        backfilling = false
                    }
                }
            }
            LabeledRow("Search looks out of date?", rebuilt.map { "\($0) notes read again." } ?? "Kore reads the vault again. Your notes don’t change.") {
                SettingsButton(title: rebuilding ? "Rebuilding…" : "Rebuild", working: rebuilding) {
                    rebuilding = true
                    Task {
                        await session.rebuildIndex()
                        rebuilt = session.store?.notes.count
                        rebuilding = false
                    }
                }
            }
        }
        .task(id: semantic) { await load() }
    }

    @ViewBuilder private var agentsRow: some View {
        let model = AgentModel.shared
        SettingsSwitch("Find by meaning for your agents too", agentsDetail(model), isOn: Binding(get: { model.on }, set: { model.set($0) }))
        if model.on, case .failed(let why) = model.state {
            LabeledRow("The download stopped", why) { SettingsButton(title: "Try again") { model.set(true) } }
        }
    }

    private func agentsDetail(_ model: AgentModel) -> String {
        guard model.on else { return "A 330 MB download, then it runs on this Mac." }
        return switch model.state {
        case .downloading(let fraction): "Downloading… \(Int(fraction * 100))%"
        case .ready: "Ready on this Mac"
        case .failed, .unknown, .missing: "A 330 MB download, then it runs on this Mac."
        }
    }

    /// The folders left out, each with its way back in, and a menu of those
    /// not already covered by one of them. Word search still finds their notes.
    @ViewBuilder private var excludedRows: some View {
        let offered = folders.filter { !SemanticExclusions.isExcluded($0 + "/", excluded) }
        LabeledRow("Folders to leave out", excluded.isEmpty ? nil : "Search still finds their exact words.") {
            Menu {
                ForEach(offered, id: \.self) { folder in Button(folder) { save(excluded + [folder]) } }
            } label: {
                SettingsMenuLabel(text: excluded.isEmpty ? "None" : "Add a folder") {}
            }
            .settingsMenu()
            .disabled(offered.isEmpty)
            .accessibilityLabel("Folders to leave out")
        }
        ForEach(excluded, id: \.self) { folder in
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: "Folder", size: 16).foregroundStyle(MacTokens.textSecondary)
                Text(folder).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                StripButton(icon: "Close", size: 12, help: "Include \(folder) again") { save(excluded.filter { $0 != folder }) }
                    .padding(.trailing, -MacTokens.space2)
            }
            .modifier(SettingsRowFrame(tall: false))
        }
    }

    private func load() async {
        guard let store = session.store else { return }
        excluded = SemanticExclusions.excluded(root: store.vault.root)
        folders = await store.folders()
        guard semantic else { semanticStatus = nil; return }
        for _ in 0..<40 {
            let state = await SemanticIndex.shared.status()
            semanticStatus = state.building ? "Indexing… \(state.notes) notes" : "Ready, \(state.notes) notes"
            if !state.building { return }
            try? await Task.sleep(for: .seconds(1.5))
        }
    }

    private func save(_ next: [String]) {
        guard let store = session.store else { return }
        try? SemanticExclusions.setExcluded(next, root: store.vault.root)
        excluded = SemanticExclusions.excluded(root: store.vault.root)
        MacSemantic.update(store)
    }
}
