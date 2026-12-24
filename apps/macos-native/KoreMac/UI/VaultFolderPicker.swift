import SwiftUI

/// Where a copy goes in the vault: the folder used last, ready for Return,
/// then all of them; typing finds one at any depth. ↑ ↓ move, Esc closes.
struct VaultFolderPicker: View {
    let vault: Vault
    /// What the pick does, for VoiceOver.
    let label: String
    let pick: (String) -> Void
    let close: () -> Void
    @State private var tree: FolderTree?
    @State private var last: String?
    @State private var rows: [FolderPickerRow] = []
    @State private var query = ""
    @State private var lit = 0

    private static let tallest: CGFloat = 286
    private static let lastGap = MacTokens.space2

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: "Search", size: 14).foregroundStyle(MacTokens.textMuted)
                KeyField(text: $query, placeholder: "Find a folder", weight: .regular, accessibilityLabel: "Find a folder",
                         submit: { choose(lit) }, cancel: close, keys: { key in
                             switch key {
                             case .down: lit = min(lit + 1, max(0, rows.count - 1))
                             case .up: lit = max(lit - 1, 0)
                             }
                         })
                    .onChange(of: query) {
                        lit = 0
                        list()
                    }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Capsule().fill(MacTokens.surfaceHover))
            if tree != nil, rows.isEmpty {
                Text("No folder with that name").font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
            } else {
                folders.frame(height: tree == nil ? Self.tallest : min(Self.tallest, Self.height(of: rows)))
            }
        }
        .menuCard(width: 288)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("folderpicker")
        .task {
            let vault = vault
            let (found, recent) = await Task.detached(priority: .userInitiated) {
                let tree = FolderTree.load(vault)
                return (tree, RecentFolders().last(in: tree))
            }.value
            (tree, last) = (found, recent)
            list()
        }
    }

    private func list() { rows = tree.map { FolderPickerRow.rows(in: $0, last: last, query: query) } ?? [] }

    private var folders: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        Button { choose(index) } label: { FolderPickerRowView(row: row, lit: index == lit) }
                            .buttonStyle(.korePlain)
                            .onHover { if $0 { lit = index } }
                            .accessibilityIdentifier("folderpicker.row")
                            .accessibilityLabel([row.name, row.note].compactMap(\.self).joined(separator: ", "))
                            .accessibilityAddTraits(index == lit ? .isSelected : [])
                            .padding(.bottom, row.isLast ? Self.lastGap : 0)
                    }
                }
            }
            .scrollIndicators(.never)
            .mask(fade(rows.count > 8))
            .onChange(of: lit) { if rows.indices.contains(lit) { scroll.scrollTo(rows[lit].id) } }
        }
    }

    /// More folders below go out softly at the list's foot.
    private func fade(_ on: Bool) -> some View {
        VStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, on ? .clear : .black], startPoint: .top, endPoint: .bottom).frame(height: 28)
        }
    }

    private static func height(of rows: [FolderPickerRow]) -> CGFloat {
        CGFloat(rows.count) * FolderPickerRowView.height + (rows.contains(where: \.isLast) ? lastGap : 0)
    }

    private func choose(_ index: Int) {
        guard rows.indices.contains(index) else { return }
        close()
        pick(rows[index].folder)
    }
}

/// One folder as the picker lists it.
struct FolderPickerRow: Identifiable, Equatable {
    let folder: String
    var depth = 0
    /// "Last used", or where a found folder is.
    var note: String?
    /// The row over the list: the folder used last, listed again in its place.
    var isLast = false

    var id: String { isLast ? "last:" + folder : folder }
    var name: String { FolderTree.name(of: folder) }
    var icon: String { folder.isEmpty ? "Home" : name.caseInsensitiveCompare("Inbox") == .orderedSame ? "Inbox" : "Folder" }

    /// With nothing typed, the last folder, the vault's top and every folder
    /// under its parent; else the ones that match, best first.
    static func rows(in tree: FolderTree, last: String?, query: String) -> [FolderPickerRow] {
        func parent(of folder: String) -> String? {
            let parts = folder.split(separator: "/")
            return parts.count > 1 ? String(parts[parts.count - 2]) : nil
        }
        guard query.allSatisfy(\.isWhitespace) else {
            return tree.search(query).map { FolderPickerRow(folder: $0, note: parent(of: $0)) }
        }
        func under(_ folder: String, depth: Int) -> [FolderPickerRow] {
            tree.subfolders(of: folder).flatMap { [FolderPickerRow(folder: $0, depth: depth)] + under($0, depth: depth + 1) }
        }
        let ready = last.map {
            FolderPickerRow(folder: $0, note: [parent(of: $0), "Last used"].compactMap(\.self).joined(separator: " \u{00B7} "), isLast: true)
        }
        return [ready, FolderPickerRow(folder: "")].compactMap(\.self) + under("", depth: 0)
    }
}

private struct FolderPickerRowView: View {
    static let height: CGFloat = 32
    let row: FolderPickerRow
    let lit: Bool

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            KoreIcon(name: row.icon, size: 16).foregroundStyle(MacTokens.textSecondary)
            Text(row.name).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1).truncationMode(.middle)
                .layoutPriority(1)
            Spacer(minLength: MacTokens.space2)
            if let note = row.note {
                Text(note).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
            }
        }
        .padding(.leading, 10 + 18 * CGFloat(row.depth))
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(lit ? MacTokens.surfaceHover : .clear))
        .contentShape(Rectangle())
    }
}
