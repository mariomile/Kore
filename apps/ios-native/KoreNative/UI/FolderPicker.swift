import SwiftUI

/// Where a note goes: the vault's folders as rows, the root first, and a new
/// folder by name. Used by Move to… on the note page and on list rows.
struct FolderPicker: View {
    let current: String
    /// Moving a folder: it and the folders inside it are not places to go.
    var excluding: String? = nil
    let pick: (String) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var folders: [String]?
    @State private var query = ""
    @State private var naming = false
    @State private var newFolder = ""

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    row("", label: "Vault", icon: "Home")
                }
                ForEach(filtered, id: \.self) { folder in
                    row(folder, label: folder, icon: "Folder")
                }
                Button { naming = true } label: {
                    Label { Text("New folder").foregroundStyle(Color(token: Tokens.accent)) } icon: {
                        KoreIcon(name: "Plus", size: 20).foregroundStyle(Color(token: Tokens.accent))
                    }
                    .frame(minHeight: 44)
                }
                .listRowSeparator(.hidden)
            }
            .font(.inter(16))
            .koreList()
            .overlay { if folders == nil { ProgressView() } }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a folder")
            .navigationTitle("Move to")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                }
            }
            .alert("New folder", isPresented: $naming) {
                TextField("Name", text: $newFolder)
                Button("Cancel", role: .cancel) {}
                Button("Move") {
                    let name = newFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
                    guard !name.isEmpty, !name.contains("..") else { return }
                    choose(name)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { folders = await store.folders() }
    }

    private var filtered: [String] {
        let all = (folders ?? []).filter { folder in excluding.map { folder != $0 && !folder.hasPrefix($0 + "/") } ?? true }
        return query.isEmpty ? all : all.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    private func row(_ folder: String, label: String, icon: String) -> some View {
        Button { choose(folder) } label: {
            HStack(spacing: Tokens.space3) {
                KoreIcon(name: icon, size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                Text(label).foregroundStyle(Color(token: Tokens.text)).lineLimit(1).truncationMode(.head)
                Spacer()
                if folder == current {
                    KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent))
                }
            }
            .frame(minHeight: 44)
        }
        .disabled(folder == current)
        .listRowSeparator(.hidden)
    }

    private func choose(_ folder: String) {
        dismiss()
        pick(folder)
    }
}
