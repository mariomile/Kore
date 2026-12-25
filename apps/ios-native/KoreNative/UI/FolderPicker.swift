import SwiftUI

/// Where a note goes: a new folder by name, the vault's top, then its folders
/// nested as they are. Used by Move to… on the note page and on list rows, and
/// by Add to vault, which has the folder used last on top instead.
struct FolderPicker: View {
    /// Where the note is now; nil for a file that is not in the vault.
    let current: String?
    /// Moving a folder: it and the folders inside it are not places to go.
    var excluding: String? = nil
    let pick: (String) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var tree: FolderTree?
    @State private var query = ""
    @State private var naming: NameAsk?
    /// The whole list's height: the sheet keeps it while a search shortens the list.
    @State private var tallest: CGFloat = 0

    var body: some View {
        KoreSheet(title: current == nil ? "Add to vault" : "Move to") {
            VStack(spacing: Tokens.space3) {
                SearchPill(placeholder: "Find a folder", text: $query)
                if current != nil { newFolder } else if !searching, let last = tree.flatMap({ RecentFolders().last(in: $0) }) { lastUsed(last) }
                if let tree { places(tree) } else { ProgressView().frame(height: KoreLayout.rowDouble) }
            }
            .padding(.top, Tokens.space2)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in if !searching { tallest = height } }
            .frame(minHeight: searching ? tallest : nil, alignment: .top)
        }
        .asksName($naming)
        .task { tree = FolderTree(folders: await store.folders(), notes: [], newNoteFolder: "") }
    }

    private var newFolder: some View {
        KoreCard {
            Button { naming = NameAsk(title: "New folder", save: moveToNew) } label: {
                KoreRow(glyph: "FolderPlus", title: "New folder…", tint: Tokens.accent, glyphTint: Tokens.accent)
                    .padding(.horizontal, Tokens.rowPadding)
            }
            .buttonStyle(KorePressStyle())
        }
    }

    /// The folder used last, one tap away, on the tone of a selected row.
    private func lastUsed(_ folder: String) -> some View {
        Button { choose(folder) } label: {
            KoreRow(glyph: folder.isEmpty ? "Home" : store.folderIcon(folder), title: FolderTree.name(of: folder), accessory: .value("Last used"))
                .padding(.horizontal, Tokens.rowPadding)
                .padding(Tokens.cardInset)
                .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surfaceActive)))
        }
        .buttonStyle(KorePressStyle())
        .accessibilityIdentifier("folder-last-used")
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    @ViewBuilder private func places(_ tree: FolderTree) -> some View {
        if searching {
            let found = tree.search(query).filter { folder in excluding.map { folder != $0 && !folder.hasPrefix($0 + "/") } ?? true }
            if found.isEmpty {
                Text("No folder matches")
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .padding(.top, Tokens.space6)
            } else {
                card {
                    ForEach(found, id: \.self) { folder in
                        let parent = (folder as NSString).deletingLastPathComponent
                        row(folder, subtitle: parent.isEmpty ? nil : FolderTree.breadcrumb(parent))
                    }
                }
            }
        } else {
            card {
                row("")
                ForEach(tree.nested(excluding: excluding), id: \.path) { row($0.path, depth: $0.depth) }
            }
        }
    }

    /// Lazy, for a vault of hundreds of folders.
    private func card(@ViewBuilder _ rows: @escaping () -> some View) -> some View {
        KoreCard { LazyVStack(spacing: 0, content: rows) }
    }

    private func row(_ folder: String, depth: Int = 0, subtitle: String? = nil) -> some View {
        let glyph = store.type(homedIn: folder)?.glyph
        return Button { choose(folder) } label: {
            KoreRow(glyph: folder.isEmpty ? "Home" : store.folderIcon(folder), leading: glyph.map { AnyView(Text($0).font(.kore(.row))) },
                    title: FolderTree.name(of: folder), subtitle: subtitle, accessory: folder == current ? .check : .none)
                .padding(.leading, CGFloat(depth) * Tokens.space6)
                .padding(.horizontal, Tokens.rowPadding)
        }
        .buttonStyle(KorePressStyle())
        .disabled(folder == current)
        .accessibilityAddTraits(folder == current ? .isSelected : [])
    }

    private func moveToNew(_ typed: String) {
        let name = typed.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !name.isEmpty, !name.contains("..") else {
            Operations.shared.fail("Moving to a new folder", "“\(typed)” can’t be a folder’s name.")
            return
        }
        choose(name)
    }

    private func choose(_ folder: String) {
        dismiss()
        pick(folder)
    }
}
