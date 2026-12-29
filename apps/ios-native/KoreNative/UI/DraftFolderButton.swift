import SwiftUI

/// Where a new note goes, in the middle of its bar until something is written
/// in it: the vault's folders, the chosen one checked.
struct DraftFolderButton: View {
    let folder: String
    let choose: (String) -> Void
    @Environment(VaultStore.self) private var store
    @State private var topOnce = Once<Int, [String]>()

    var body: some View {
        let name = store.folderLabel(folder)
        Menu {
            Picker("Folder", selection: Binding(get: { folder }, set: choose)) {
                ForEach(folders, id: \.self) { choice in
                    MenuLabel(store.folderLabel(choice), icon: choice.isEmpty ? "Notes" : "Folder").tag(choice)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: Tokens.space1) {
                Text(name)
                    .font(.kore(.secondary, .medium))
                    .lineLimit(1)
                KoreIcon(name: "ChevronDown", size: 14)
            }
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .padding(.horizontal, Tokens.space2)
            .frame(minHeight: KoreLayout.target)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Folder, \(name)")
        .accessibilityIdentifier("draft-folder")
    }

    /// The vault's top, its folders, and the chosen one when it is deeper.
    private var folders: [String] {
        let top = topOnce(store.notesVersion) { [""] + FolderPeek.children(of: "", notes: store.notes).map(\.path) }
        return top.contains(folder) ? top : top + [folder]
    }
}
