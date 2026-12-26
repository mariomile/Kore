import SwiftUI

/// The loose files of a folder shown as its type's collection (PDFs, pictures,
/// boards): one row of pills under the notes, newest first. Nothing when the
/// folder has none.
struct FolderFilesBar: View {
    let folder: String
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @State private var files: [VaultFile] = []

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            if !files.isEmpty {
                Text(files.count == 1 ? "1 file" : "\(files.count.formatted()) files")
                    .font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                    .padding(.leading, NotesTable.inset)
                    .accessibilityIdentifier("folder.files.count")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: MacTokens.space2) {
                        ForEach(files) { FolderFilePill(file: $0) }
                    }
                    .padding(.leading, NotesTable.inset)
                    .padding(.trailing, MacTokens.space6)
                }
                .frame(height: MacTokens.space8)
                .accessibilityIdentifier("folder.files")
            }
        }
        .padding(.vertical, files.isEmpty ? 0 : MacTokens.space4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: visibility.front) {
            if visibility.front { await load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .koreFilesChangedOnDisk).receive(on: RunLoop.main)) { _ in
            Task { await load() }
        }
    }

    private func load() async {
        let vault = store.vault, folder = folder
        let found = await Task.detached(priority: .userInitiated) { vault.files().filter { $0.folder == folder } }.value
        guard !Task.isCancelled, found != files else { return }
        files = found
    }
}

private struct FolderFilePill: View {
    let file: VaultFile
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var hovering = false

    var body: some View {
        Button { session.openPath(file.path) } label: {
            MacFileChip(name: file.title, kind: file.kindName, hovering: hovering, remove: nil)
        }
        .buttonStyle(KorePress(scale: 0.99))
        .onPointer { hovering = $0 }
        .contextMenu { MenuItems(items: MenuAction.attachment(file.path, store: store, session: session)) }
        .accessibilityLabel("\(file.kindName), \(file.title)")
        .accessibilityIdentifier("folder.file")
    }
}
