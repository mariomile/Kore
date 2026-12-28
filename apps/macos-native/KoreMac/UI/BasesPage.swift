import SwiftUI

/// Bases (Tauri's bases-index.tsx): every `.base` file in the vault, each
/// opening its base page. Reached as `.base("", nil)`, Tauri's base route
/// with no path.
struct BasesPage: View {
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var paths: [String]?

    var body: some View {
        VStack(spacing: 0) {
            HStack { PageTitle("Bases", count: paths.flatMap { $0.isEmpty ? nil : $0.count.formatted() }); Spacer(minLength: 0) }
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, MacTokens.space6)
                .frame(height: MacTokens.pageBar)
            PageScroll {
                VStack(alignment: .leading, spacing: MacTokens.space4) {
                    if let paths {
                        if paths.isEmpty {
                            EmptyState(icon: "TableView", title: "No bases yet",
                                       detail: "A base you build in Obsidian shows up here, live over your notes, the moment its file is in the vault.")
                                .frame(maxWidth: .infinity, minHeight: 360)
                        } else {
                            Text("These tables come from Obsidian and still work there.")
                                .font(MacTokens.row).foregroundStyle(MacTokens.textSecondary).lineSpacing(3)
                                .frame(maxWidth: 480, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                            VStack(spacing: 0) {
                                ForEach(paths, id: \.self) { path in BaseRow(path: path) }
                            }
                            .padding(.horizontal, -MacTokens.space3)
                        }
                    } else {
                        ProgressView().controlSize(.small).accessibilityLabel("Loading bases")
                            .frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, MacTokens.space6)
                .padding(.bottom, MacTokens.space12)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: store.revision) {
            let vault = store.vault
            let found = await Task.detached(priority: .userInitiated) {
                vault.files().filter { $0.kind == .base }.map(\.path)
                    .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            }.value
            if found != paths { paths = found }
        }
    }

    private struct BaseRow: View {
        let path: String
        @Environment(MacSession.self) private var session
        @State private var hovering = false

        var body: some View {
            Button { session.go(.base(path, nil)) } label: {
                HStack(spacing: MacTokens.space3) {
                    KoreIcon(name: "TableView", size: 16).foregroundStyle(MacTokens.textSecondary)
                    Text(BaseFile.displayName(path)).font(MacTokens.row).foregroundStyle(MacTokens.text)
                    Spacer(minLength: MacTokens.space3)
                    Text(CanvasLibrary.folderName(path)).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                }
                .lineLimit(1)
                .padding(.horizontal, MacTokens.space3)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .onPointer { hovering = $0 }
        }
    }
}
