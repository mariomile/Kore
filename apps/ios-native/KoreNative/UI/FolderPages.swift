import SwiftUI

/// The folder a new note goes in, while it is being picked: in the share
/// sheet and in the app's New note.
@MainActor
@Observable
final class FolderChoice {
    enum Page: Hashable {
        /// The folder page: title, recent, all folders.
        case folders
        /// One level of the tree.
        case level(String)
    }

    /// The pages pushed, kept as a path so Done leaves them all in one tap.
    var pages: [Page] = []
    /// Where the note goes; `""` is the vault's top.
    var folder = ""
    private(set) var tree = FolderTree.empty
    private(set) var loaded = false

    /// Reads the vault's folders, off the main thread.
    func load(_ vault: Vault) async {
        tree = await Task.detached(priority: .userInitiated) { FolderTree.load(vault) }.value
        loaded = true
    }
}

extension View {
    /// The folder pages, pushed by `choice.pages` in the stack around this view.
    func folderPages(_ choice: FolderChoice, title: Binding<String>, footnote: String? = nil, done: @escaping () -> Void) -> some View {
        navigationDestination(for: FolderChoice.Page.self) { page in
            switch page {
            case .folders: FolderPage(choice: choice, title: title, footnote: footnote, done: done)
            case .level(let folder): FolderLevel(choice: choice, folder: folder, done: done)
            }
        }
    }
}

/// Where a new note goes: its title, then any folder of the vault. The
/// folders new notes went in last come first; the rest are browsed a level at
/// a time from the top, or found by name at any depth.
struct FolderPage: View {
    let choice: FolderChoice
    @Binding var title: String
    var footnote: String? = nil
    let done: () -> Void
    @State private var query = ""

    var body: some View {
        FolderPageBody(name: "Folder", done: done) {
            TextField("Title", text: $title)
                .font(.kore(.headline))
                .foregroundStyle(Color(token: Tokens.text))
                .submitLabel(.done)
                .onSubmit(done)
                .padding(.horizontal, KoreLayout.cardContent)
                .frame(minHeight: KoreLayout.rowDouble)
                .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
                .accessibilityIdentifier("folder-title")
            SearchPill(placeholder: "Search folders", text: $query)
                .accessibilityIdentifier("folder-search")
            if !choice.loaded {
                ProgressView().frame(maxWidth: .infinity, minHeight: KoreLayout.rowNote)
            } else if query.isEmpty {
                FolderRows(label: "Recent", folders: RecentFolders().list(in: choice.tree, chosen: choice.folder), choice: choice, detail: choice.tree.place)
                FolderRows(label: "All folders", folders: [""] + choice.tree.subfolders(of: ""), choice: choice, detail: choice.tree.contents)
            } else {
                FoundFolders(choice: choice, query: query, scope: "")
            }
            if let footnote {
                Text(footnote)
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

/// One level of the tree: the folder itself, then what is in it.
private struct FolderLevel: View {
    let choice: FolderChoice
    let folder: String
    let done: () -> Void
    @State private var query = ""

    var body: some View {
        FolderPageBody(name: FolderTree.name(of: folder), done: done) {
            SearchPill(placeholder: "Search in \(FolderTree.name(of: folder))", text: $query)
                .accessibilityIdentifier("folder-search")
            if query.isEmpty {
                FolderRows(label: "Vault \u{203A} \(FolderTree.breadcrumb(folder))", folders: [folder] + choice.tree.subfolders(of: folder),
                           choice: choice, detail: { $0 == folder ? choice.tree.itself($0) : choice.tree.contents(of: $0) }, itself: folder)
            } else {
                FoundFolders(choice: choice, query: query, scope: folder)
            }
        }
    }
}

private struct FolderPageBody<Content: View>: View {
    let name: String
    let done: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: Tokens.space4, content: content)
                .padding(.horizontal, KoreLayout.margin)
                .padding(.top, Tokens.space2)
                .padding(.bottom, Tokens.space6)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", action: done)
                    .tint(Color(token: Tokens.controlTint))
                    .font(.kore(.row, .semibold))
                    .accessibilityIdentifier("folder-done")
            }
        }
    }
}

private struct FoundFolders: View {
    let choice: FolderChoice
    let query: String
    /// The level searched; `""` is the whole vault.
    let scope: String

    var body: some View {
        let found = choice.tree.search(query, under: scope)
        if found.isEmpty {
            Text("No folder \(scope.isEmpty ? "" : "in \(FolderTree.name(of: scope)) ")matches \u{201C}\(query)\u{201D}.")
                .font(.kore(.secondary))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .frame(maxWidth: .infinity, minHeight: KoreLayout.rowNote)
        } else {
            FolderRows(label: "Folders", folders: found, choice: choice, detail: choice.tree.place)
        }
    }
}

/// A card of folders. Tapping a row picks the folder; one with folders inside
/// opens its level from the round button at its end.
private struct FolderRows: View {
    let label: String
    let folders: [String]
    let choice: FolderChoice
    let detail: (String) -> String
    /// The level's own folder, drawn as "Save in Input".
    var itself: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            SectionLabel(text: label).padding(.horizontal, KoreLayout.cardContent)
            KoreCard {
                LazyVStack(spacing: 0) { ForEach(folders, id: \.self, content: row) }
            }
        }
    }

    private func row(_ folder: String) -> some View {
        let name = FolderTree.name(of: folder)
        // The vault's top is the page itself: nothing to open.
        let isLevel = folder != itself && !folder.isEmpty && !choice.tree.subfolders(of: folder).isEmpty
        return WhereRow(icon: "Folder", title: folder == itself ? "Save in \(name)" : name, detail: detail(folder),
                         selected: choice.folder == folder, id: "folder-\(folder)",
                         open: isLevel ? { choice.pages.append(.level(folder)) } : nil) {
            Haptics.selection()
            choice.folder = folder
        }
    }
}
