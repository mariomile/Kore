import SwiftUI

// The pieces of the Notes tab (vault v2): the rows of its places, the folder
// tree, the types list, and the pill a type wears.

extension Notification.Name {
    /// Opens a type's page on the Notes tab (`object`: its folded key).
    static let koreOpenType = Notification.Name("koreOpenType")
    /// Opens a folder's page on the Notes tab (`object`: its vault path).
    static let koreOpenFolder = Notification.Name("koreOpenFolder")
    /// The Notes tab tapped while on its root: back to its home.
    static let koreNotesHome = Notification.Name("koreNotesHome")
}

/// A type as a pill: its icon and name, neutral (surfaceHover, textSecondary).
struct TypePill: View {
    let type: NoteType
    var compact = false

    var body: some View {
        HStack(spacing: Tokens.space1) {
            if let glyph = type.glyph {
                Text(glyph).font(.kore(compact ? .meta : .control))
            } else {
                KoreIcon(name: type.symbol ?? "Sym-widget", size: compact ? 14 : 18)
            }
            Text(type.name).lineLimit(1)
        }
        .font(.kore(compact ? .meta : .control, .medium))
        .foregroundStyle(Color(token: Tokens.textSecondary))
        .padding(.horizontal, compact ? Tokens.space2 : Tokens.space3)
        .padding(.vertical, compact ? Tokens.space1 : Tokens.space2)
        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Type \(type.name)")
    }
}

/// Notes | Folders | Types: a plain segmented control (surfaceHover track, raised thumb), never glass.
struct SegmentedPicker: View {
    @Binding var selection: NoteListScreen.Segment

    var body: some View {
        KoreSegmented(options: [
            .init(value: .notes, title: "Notes", icon: "Notes", label: "Notes"),
            .init(value: .folders, title: "Folders", icon: "Folder", label: "Folders"),
            .init(value: .types, title: "Types", icon: "Sym-widget", label: "Types"),
        ], selection: $selection, fullWidth: true)
        .koreFeedback(.selection, trigger: selection)
    }
}

/// A rounded card of rows (Notes home, Settings): the surface tone alone
/// sets it off the page, no border (house rule: state and grouping as tone).
/// KoreCard on the screen margin.
struct Card<Content: View>: View {
    private let content: Content

    /// Made with the page around it: rows made later, from a closure, kept
    /// what they showed when that page's own state changed.
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        VStack(spacing: 0) { content }
            .padding(Tokens.cardInset)
            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
            .padding(.horizontal, Tokens.screenMargin)
    }
}

/// A place's glyph in the row's 24 slot: its emoji if the user set one, else
/// the Kore glyph. No disc.
struct PlaceGlyph: View {
    let symbol: String
    var glyph: String? = nil
    var tint: UIColor = Tokens.textSecondary

    var body: some View {
        if let glyph {
            Text(glyph).font(.kore(.row)).frame(width: KoreLayout.glyphSlot)
        } else {
            KoreGlyph(name: symbol, tint: tint)
        }
    }
}

/// One row of the home, on one line: the glyph in its slot, the name, how
/// many notes it holds, a chevron. No tile behind the glyph.
struct PlaceRow: View {
    let icon: String
    var glyph: String? = nil
    let title: String
    var count: Int? = nil
    /// Where the place is, in the count's spot.
    var detail: String? = nil
    /// The row's action in the accent (Add folder or type).
    var accent = false
    var chevron = true
    /// What the count is of, said aloud: notes, unless told.
    var counted: (Int) -> String = noteCountLabel
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: KoreLayout.glyphGap) {
                PlaceGlyph(symbol: icon, glyph: glyph, tint: accent ? Tokens.accent : Tokens.textSecondary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.kore(.row))
                    .foregroundStyle(Color(token: accent ? Tokens.accent : Tokens.text))
                    .lineLimit(1)
                Spacer(minLength: Tokens.space2)
                if let count {
                    Text(count.formatted())
                        .font(.kore(.control))
                        .monospacedDigit()
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .accessibilityLabel(counted(count))
                }
                if let detail {
                    Text(detail).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                }
                if chevron {
                    KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                }
            }
            .padding(.horizontal, Tokens.rowPadding)
            .frame(minHeight: KoreLayout.rowSingle)
            .contentShape(Rectangle())
        }
        .buttonStyle(KorePressStyle())
    }
}

/// "1 note" / "212 notes", as Tauri's rows.
func noteCountLabel(_ count: Int) -> String {
    "\(count.formatted()) \(count == 1 ? "note" : "notes")"
}

/// The home's "Add folder or type" sheet: the vault's types, then its
/// folder tree, each checked while pinned. A tap pins or unpins at once and
/// the sheet stays open, so several go in one visit. The field narrows both.
struct PinPickerSheet: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var folders: [String] = []
    @State private var expanded: Set<String> = []
    @FocusState private var focused: Bool

    var body: some View {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        let types = needle.isEmpty ? store.types : store.types.filter { $0.name.lowercased().contains(needle) || $0.key.contains(needle) }
        let rows = folderRows(needle)
        NavigationStack {
            List {
                Section {
                    SearchPill(placeholder: "Find a folder or type", text: $query, focused: $focused)
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                if !types.isEmpty {
                    Section {
                        ForEach(types, id: \.key) { type in
                            row(icon: type.symbol ?? "Sym-widget", glyph: type.glyph, title: type.name, detail: nil, depth: 0, folder: nil, disclosure: nil,
                                pinned: store.isPinned(type: type.key)) { store.togglePin(VaultPin(kind: .type, target: type.key)) }
                        }
                    } header: { SectionTitle(text: "Types") }
                }
                if !rows.isEmpty {
                    Section {
                        ForEach(rows, id: \.path) { item in
                            row(icon: store.folderIcon(item.path), glyph: store.type(homedIn: item.path)?.glyph, title: (item.path as NSString).lastPathComponent,
                                detail: needle.isEmpty ? nil : parent(item.path), depth: item.depth, folder: item.path,
                                disclosure: needle.isEmpty && item.hasChildren ? expanded.contains(item.path) : nil,
                                pinned: store.isPinned(folder: item.path)) { store.togglePin(VaultPin(kind: .folder, target: item.path)) }
                        }
                    } header: { SectionTitle(text: "Folders") }
                }
                if !needle.isEmpty && types.isEmpty && rows.isEmpty {
                    Text("No folder or type matches")
                        .font(.kore(.control))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            .koreList()
            .navigationTitle("Add to Pinned")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Check") }
                        .accessibilityLabel("Done")
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task { folders = await store.folders() }
    }

    private func parent(_ path: String) -> String? {
        let parent = (path as NSString).deletingLastPathComponent
        return parent.isEmpty ? nil : parent
    }

    /// The tree, open where the user opened it; a flat list of matches while searching.
    private func folderRows(_ needle: String) -> [(path: String, depth: Int, hasChildren: Bool)] {
        let sorted = folders.filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if !needle.isEmpty {
            return sorted.filter { ($0 as NSString).lastPathComponent.lowercased().contains(needle) }.map { ($0, 0, false) }
        }
        let children = Set(sorted.map { ($0 as NSString).deletingLastPathComponent })
        return sorted.compactMap { path in
            let parts = path.split(separator: "/")
            var ancestor = ""
            for part in parts.dropLast() {
                ancestor = ancestor.isEmpty ? String(part) : ancestor + "/" + part
                if !expanded.contains(ancestor) { return nil }
            }
            return (path, parts.count - 1, children.contains(path))
        }
    }

    /// A folder or type on the keylines: the icon column on the card's
    /// content edge, the title after it, the tick and a sub-folder's
    /// disclosure at the trailing end (as iOS outlines), so a deeper folder
    /// only indents and nothing else moves.
    private func row(icon: String, glyph: String?, title: String, detail: String?, depth: Int, folder: String?, disclosure: Bool?, pinned: Bool, toggle: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button {
                Haptics.selection()
                toggle()
            } label: {
                HStack(spacing: Tokens.iconGap) {
                    PlaceGlyph(symbol: icon, glyph: glyph)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                        if let detail {
                            Text(detail).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: Tokens.space2)
                    if pinned {
                        KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent))
                    }
                }
                .padding(.leading, CGFloat(depth) * Tokens.space6)
                .frame(minHeight: KoreLayout.rowSingle)
                .contentShape(Rectangle())
            }
            .buttonStyle(KorePressStyle())
            .accessibilityValue(pinned ? "Pinned" : "")
            if let disclosure, let folder {
                Button {
                    withAnimation(.koreSnappy) {
                        if disclosure { expanded.remove(folder) } else { expanded.insert(folder) }
                    }
                } label: {
                    KoreIcon(name: disclosure ? "ChevronDown" : "ChevronRight", size: 16)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(width: Tokens.space6 + Tokens.space2, height: KoreLayout.target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(disclosure ? "Close \(title)" : "Open \(title)")
            }
        }
        .listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardPadding, bottom: 0, trailing: Tokens.rowPadding))
        .listRowSeparator(.hidden)
        .listRowBackground(Color(token: Tokens.surface))
    }
}

/// Pin or unpin a folder, for its long-press menu.
struct FolderPinMenu: View {
    let path: String
    @Environment(VaultStore.self) private var store

    var body: some View {
        PinMenuButton(pinned: store.isPinned(folder: path)) { store.togglePin(VaultPin(kind: .folder, target: path)) }
    }
}

/// Every folder of the vault as a tree: open one to see its subfolders, tap
/// one to open its page. Pinned folders say so.
struct FolderTreeView: View {
    @Binding var expanded: Set<String>
    let open: (String) -> Void
    @Environment(VaultStore.self) private var store
    /// Folders that hold attachments, so one with only PDFs (`assets`)
    /// shows too (Tauri #984).
    @State private var fileFolders: [String] = []

    private struct Node: Identifiable {
        let path: String
        var count = 0
        var children: [String] = []
        var id: String { path }
    }

    var body: some View {
        content.task {
            let vault = store.vault
            fileFolders = await Task.detached(priority: .utility) { Array(Set(vault.files().map(\.folder).filter { !$0.isEmpty })) }.value
        }
    }

    @ViewBuilder private var content: some View {
        let nodes = tree
        let roots = (nodes[""]?.children ?? []).sorted(by: order)
        if roots.isEmpty {
            EmptyState(title: "No folders", icon: "Folder", message: "Every note sits at the top of the vault.")
                .padding(.top, 60)
                .frame(maxWidth: .infinity)
        } else {
            Card {
                ForEach(flatten(roots, nodes: nodes, depth: 0), id: \.path) { item in
                    row(item.path, depth: item.depth, node: nodes[item.path])
                }
            }
        }
    }

    private func order(_ a: String, _ b: String) -> Bool {
        (a as NSString).lastPathComponent.localizedStandardCompare((b as NSString).lastPathComponent) == .orderedAscending
    }

    /// Folders from the note and attachment paths, each counting the notes below it.
    private var tree: [String: Node] {
        var nodes: [String: Node] = ["": Node(path: "")]
        func add(_ folder: String, notes: Int) {
            var path = ""
            for segment in folder.split(separator: "/") {
                let parent = path
                path = path.isEmpty ? String(segment) : path + "/" + segment
                if nodes[path] == nil {
                    nodes[path] = Node(path: path)
                    nodes[parent]?.children.append(path)
                }
                nodes[path]?.count += notes
            }
        }
        // Each folder's path is split once, however many notes it holds.
        var held: [String: Int] = [:]
        for note in store.filed where !note.folder.isEmpty { held[note.folder, default: 0] += 1 }
        for (folder, notes) in held { add(folder, notes: notes) }
        for folder in fileFolders { add(folder, notes: 0) }
        return nodes
    }

    private func flatten(_ paths: [String], nodes: [String: Node], depth: Int) -> [(path: String, depth: Int)] {
        paths.flatMap { path -> [(path: String, depth: Int)] in
            let children = (nodes[path]?.children ?? []).sorted(by: order)
            return [(path, depth)] + (expanded.contains(path) ? flatten(children, nodes: nodes, depth: depth + 1) : [])
        }
    }

    private func row(_ path: String, depth: Int, node: Node?) -> some View {
        TreeRow(glyph: store.folderIcon(path), title: (path as NSString).lastPathComponent, count: node?.count ?? 0, depth: depth,
                isPinned: store.isPinned(folder: path), isOpen: (node?.children.isEmpty ?? true) ? nil : expanded.contains(path),
                open: { open(path) }, toggle: { expanded.formSymmetricDifference([path]) }) { FolderPinMenu(path: path) }
    }
}

/// A row of a tree, the folders' or the tags'. The icon in the card's icon
/// column and the name on its text edge, as every other row; a child one
/// step in; the disclosure at the end.
private struct TreeRow<Actions: View>: View {
    let glyph: String
    let title: String
    let count: Int
    let depth: Int
    var isPinned = false
    /// Nil for a row with nothing under it.
    let isOpen: Bool?
    let open: () -> Void
    let toggle: () -> Void
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: Tokens.iconGap) {
                    KoreGlyph(name: glyph)
                    Text(title)
                        .font(.kore(.row))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                    if isPinned {
                        HStack(spacing: 2) {
                            KoreIcon(name: "Pin", size: 12)
                            Text("Pinned")
                        }
                        .font(.kore(.meta, .medium))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .padding(.horizontal, Tokens.space2)
                        .padding(.vertical, Tokens.space1)
                        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                    }
                    Spacer(minLength: Tokens.space2)
                    Text(count.formatted())
                        .font(.kore(.meta))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .monospacedDigit()
                }
                .padding(.leading, Tokens.rowPadding)
                .frame(minHeight: KoreLayout.rowSingle)
                .contentShape(Rectangle())
            }
            .buttonStyle(KorePressStyle())
            .contextMenu { actions }
            Button { withAnimation(.koreSnappy, toggle) } label: {
                KoreIcon(name: "ChevronRight", size: 14)
                    .rotationEffect(.degrees(isOpen == true ? 90 : 0))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .frame(width: Tokens.space6 + Tokens.space2, height: KoreLayout.target)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isOpen == nil ? 0 : 1)
            .disabled(isOpen == nil)
            .accessibilityHidden(isOpen == nil)
            .accessibilityLabel(isOpen == true ? "Close \(title)" : "Open \(title)")
        }
        .padding(.leading, CGFloat(depth) * Tokens.space6)
        .padding(.trailing, Tokens.cardInset)
    }
}

/// Every other tag, what a note is about, nested on `/` as in Kore on the
/// Mac. A tag opens its page, which lists the notes of the tags under it too.
private struct TagTreeView: View {
    let tags: [TagNode]
    @Binding var expanded: Set<String>
    let open: (String) -> Void

    var body: some View {
        Card {
            ForEach(flatten(tags, depth: 0), id: \.tag.key) { item in
                let tag = item.tag
                TreeRow(glyph: "Hash", title: NoteListScreen.tagDisplayName(tag.name), count: tag.count, depth: item.depth,
                        isOpen: tag.children.isEmpty ? nil : expanded.contains(tag.key),
                        open: { open(tag.tag) }, toggle: { expanded.formSymmetricDifference([tag.key]) }) {}
            }
        }
    }

    private func flatten(_ tags: [TagNode], depth: Int) -> [(tag: TagNode, depth: Int)] {
        tags.flatMap { tag in [(tag, depth)] + (expanded.contains(tag.key) ? flatten(tag.children, depth: depth + 1) : []) }
    }
}

/// Every type: its icon, its name, where its notes live, how many there are;
/// then every other tag.
struct TypesListView: View {
    @Binding var expandedTags: Set<String>
    let open: (String) -> Void
    let openTag: (String) -> Void
    let remove: (NoteType) -> Void
    @Environment(VaultStore.self) private var store
    /// Nil until first read, so a vault with tags never says it has nothing.
    @State private var tags: [TagNode]?
    @State private var making = false

    private struct Source: Equatable { let tags: [String: [String]], types: [String] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            types
            if let tags, !tags.isEmpty {
                SectionLabel(text: "Tags")
                    .padding(.horizontal, Tokens.sectionInset)
                    .padding(.top, Tokens.space5)
                    .padding(.bottom, Tokens.space1)
                TagTreeView(tags: tags, expanded: $expandedTags, open: openTag)
            }
        }
        .task(id: Source(tags: store.noteTags, types: store.types.map(\.key))) {
            tags = TagNode.shelf(await store.tagTree(), types: Set(store.types.map(\.key)))
        }
    }

    @ViewBuilder private var types: some View {
        if store.types.isEmpty, tags?.isEmpty == true {
            EmptyState(title: "No types yet", icon: "Sym-widget", message: "A type is a tag with fields, like Person or Project. Make one here, or ask Chat.")
                .padding(.top, 60)
                .frame(maxWidth: .infinity)
                .padding(.bottom, Tokens.space5)
        }
        if !store.types.isEmpty || tags != nil {
            Card {
                ForEach(store.types) { type in
                    Button { open(type.key) } label: {
                        HStack(spacing: KoreLayout.glyphGap) {
                            PlaceGlyph(symbol: type.symbol ?? "Sym-widget", glyph: type.glyph)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: Tokens.space2) {
                                    Text(type.name)
                                        .font(.kore(.row))
                                        .foregroundStyle(Color(token: Tokens.text))
                                    if store.isPinned(type: type.key) {
                                        KoreIcon(name: "Pin", size: 12).foregroundStyle(Color(token: Tokens.textSecondary))
                                    }
                                }
                                Text(type.homeFolder.map { "In \($0)" } ?? "No folder")
                                    .font(.kore(.secondary))
                                    .foregroundStyle(Color(token: Tokens.textSecondary))
                                    .lineLimit(1)
                            }
                            Spacer(minLength: Tokens.space2)
                            Text(store.noteCount(ofType: type.key).formatted())
                                .font(.kore(.control))
                                .foregroundStyle(Color(token: Tokens.textSecondary))
                                .monospacedDigit()
                            KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                        .padding(.horizontal, Tokens.rowPadding)
                        .frame(minHeight: KoreLayout.rowDouble)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(KorePressStyle())
                    .contextMenu {
                        PinMenuButton(pinned: store.isPinned(type: type.key)) { store.togglePin(VaultPin(kind: .type, target: type.key)) }
                        RemoveTypeButton { remove(type) }
                    }
                }
                PlaceRow(icon: "Plus", title: "New type", accent: true, chevron: false) { making = true }
                    .accessibilityIdentifier("types-new")
            }
            .sheet(isPresented: $making) { NewTypeSheet(made: open) }
        }
    }
}
