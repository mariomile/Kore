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
    @FocusState private var naming: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            Text("New canvas").font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
            SettingsTextField(placeholder: "Canvas name", text: $name, width: nil)
                .focused($naming)
                .onSubmit(create)
                .accessibilityLabel("Canvas name")
                .accessibilityIdentifier("canvas.name")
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
            naming = true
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
            try Data(#"{"nodes":[],"edges":[]}"#.utf8).write(to: vault.url(for: path), options: .withoutOverwriting)
        } catch {
            self.error = error.localizedDescription
            return
        }
        Vault.wrote(vault.url(for: path))
        dismiss()
        session.go(.canvas(path))
    }
}
