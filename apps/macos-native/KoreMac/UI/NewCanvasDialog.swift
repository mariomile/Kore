import SwiftUI

/// New canvas (canvas/new-canvas-dialog.tsx): a name and the folder to save
/// it in, the newest canvas's to start with; then the empty board opens.
struct NewCanvasDialog: View {
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.koreDismiss) private var dismiss
    @State private var name = "Untitled canvas"
    @State private var folder = ""
    @State private var picking = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            Text("New canvas").font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
            DialogField(text: $name, name: "Canvas name", placeholder: "Canvas name", identifier: "canvas.name", opens: true, submit: create)
            HStack(spacing: MacTokens.space2) {
                Text("Save in").font(MacTokens.control).foregroundStyle(MacTokens.textMuted)
                Button { picking = true } label: {
                    SettingsMenuLabel(text: folder.isEmpty ? "Vault root" : folder.replacingOccurrences(of: "/", with: " \u{203A} "), inForm: true) {
                        KoreIcon(name: "Folder", size: 14).foregroundStyle(MacTokens.textMuted)
                    }
                }
                .buttonStyle(.korePlain)
                .accessibilityLabel("Folder to save in")
                .accessibilityIdentifier("canvas.folder")
                .popover(isPresented: $picking, arrowEdge: .bottom) {
                    VaultFolderPicker(vault: store.vault, label: "Folder to save in", pick: { folder = $0 }) { picking = false }
                }
            }
            if let error {
                Text(error).font(MacTokens.meta).foregroundStyle(MacTokens.destructive).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: MacTokens.space2) {
                Spacer()
                SettingsButton(title: "Cancel") { dismiss() }
                SettingsButton(title: "Create", kind: .primary, action: create)
                    .disabled(name.allSatisfy(\.isWhitespace))
            }
        }
        .dialogCard(width: 384)
        .onChange(of: name) { error = nil }
        .task {
            let vault = store.vault
            let newest = await Task.detached { CanvasLibrary.entries(vault.files()).first { !$0.archived } }.value
            if let newest, folder.isEmpty { folder = CanvasLibrary.folder(newest.path) }
        }
    }

    private func create() {
        if let problem = CanvasLibrary.problem(name) { error = problem; return }
        let vault = store.vault
        let there = (try? FileManager.default.contentsOfDirectory(atPath: vault.url(for: folder).path)) ?? []
        let path = CanvasLibrary.newPath(name, in: folder, existing: there.map { folder.isEmpty ? $0 : folder + "/" + $0 })
        do {
            try vault.change(path) { onDisk in
                guard onDisk == nil else { throw CocoaError(.fileWriteFileExists) }
                return #"{"nodes":[],"edges":[]}"#
            }
        } catch {
            self.error = error.localizedDescription
            return
        }
        dismiss()
        session.go(.canvas(path))
    }
}
