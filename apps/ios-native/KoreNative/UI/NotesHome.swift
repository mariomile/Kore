import SwiftUI

// The pieces of the Notes tab (vault v2): the home's Pinned card, the folder
// tree, the types list, a type's notes, the Filter sheet, and the round icon
// and pill a folder or a type wears.

extension Notification.Name {
    /// Opens a type's page on the Notes tab (`object`: its folded key).
    static let koreOpenType = Notification.Name("koreOpenType")
    /// Opens a folder's page on the Notes tab (`object`: its vault path).
    static let koreOpenFolder = Notification.Name("koreOpenFolder")
    /// The Notes tab tapped while on its root: back to its home.
    static let koreNotesHome = Notification.Name("koreNotesHome")
}

/// A folder's or a type's round icon: the accent glyph on its soft tone.
struct PlaceIcon: View {
    let symbol: String
    var glyph: String? = nil
    var size: CGFloat = 44
    var muted = false

    var body: some View {
        ZStack {
            Circle().fill(Color(token: muted ? Tokens.surfaceHover : Tokens.accentSoft))
            if let glyph {
                Text(glyph).font(.system(size: size * 0.45))
            } else {
                KoreIcon(name: symbol, size: size * 0.45)
                    .foregroundStyle(Color(token: muted ? Tokens.textSecondary : Tokens.accentSoftText))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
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
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0, content: content)
            .padding(Tokens.cardInset)
            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
            .padding(.horizontal, Tokens.screenMargin)
    }
}

/// A place's glyph in the row's 24 slot: its emoji if the user set one, else
/// the Kore glyph. No disc.
private struct PlaceGlyph: View {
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

/// One row of the home: the glyph in its slot, the name over its detail
/// ("12 notes", "Type · 3 notes"), a chevron. No tile behind the glyph.
private struct PlaceRow: View {
    let icon: String
    var glyph: String? = nil
    let title: String
    var detail: String? = nil
    /// The row's action in the accent (Add folder or type).
    var accent = false
    var chevron = true
    /// Pinned's Edit: an unpin button and the drag handle trail.
    var editing = false
    var unpin: (() -> Void)? = nil
    var handle: AnyView? = nil
    let action: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: KoreLayout.glyphGap) {
                    PlaceGlyph(symbol: icon, glyph: glyph, tint: accent ? Tokens.accent : Tokens.textSecondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.kore(.row))
                            .foregroundStyle(Color(token: accent ? Tokens.accent : Tokens.text))
                            .lineLimit(1)
                        if let detail {
                            Text(detail)
                                .font(.kore(.secondary))
                                .foregroundStyle(Color(token: Tokens.textSecondary))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: Tokens.space2)
                    if chevron && !editing {
                        KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                    }
                }
                .padding(.horizontal, Tokens.rowPadding)
                .frame(minHeight: detail == nil ? KoreLayout.rowSingle : KoreLayout.rowDouble)
                .contentShape(Rectangle())
            }
            .buttonStyle(KorePressStyle())
            .disabled(editing)
            // Trailing, where the chevron was: the icon and the title keep
            // their keylines in Edit, so the rows never jump sideways.
            if editing, let unpin {
                Button(action: unpin) {
                    KoreIcon(name: "PinOff", size: 18)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(width: KoreLayout.target, height: KoreLayout.target)
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Unpin \(title)")
                .transition(.opacity)
            }
            if editing, let handle {
                handle.transition(.opacity)
            }
        }
    }
}

/// "1 note" / "212 notes", as Tauri's rows.
func noteCountLabel(_ count: Int) -> String {
    "\(count.formatted()) \(count == 1 ? "note" : "notes")"
}

/// The home under the search field: Pinned (folders and types from
/// `.kore.json`, then pinned notes) with Edit, and the All notes row. Edit
/// unpins and reorders in place, and adds a folder or type from a picker.
struct NotesHomeList: View, Equatable {
    /// Its actions reach the stack through bindings that stay the same, so a
    /// redraw of the screen around it (a note pushed) is never its own; what
    /// it shows changes through the store and its own state.
    static func == (_: Self, _: Self) -> Bool { true }

    let open: (VaultPin) -> Void
    let allNotes: () -> Void
    let canvases: () -> Void
    let recentlyDeleted: () -> Void
    let openNote: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(KoreCloudSync.self) private var cloud
    @State private var editing = false
    @State private var adding = false
    @State private var dragging: String?

    var body: some View {
        let pinnedNotes = store.notes.filter(\.pinned)
        let pins = store.shownPins
        let empty = pins.isEmpty && pinnedNotes.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            // The label on the card content's edge, the same height with or
            // without Edit, so the card never jumps when the first pin lands.
            SectionLabel(text: "Pinned", action: empty ? nil : (editing ? "Done" : "Edit", {
                Haptics.selection()
                withAnimation(.koreSnappy) { editing.toggle() }
            }))
            .frame(minHeight: KoreLayout.target, alignment: .bottom)
            .padding(.horizontal, Tokens.sectionInset)
            .padding(.bottom, Tokens.space1)
            Card {
                if empty {
                    // On the left edge of the row tile below it (Tauri #967).
                    Text("Keep the folders and types you open most here.")
                        .font(.kore(.control))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, Tokens.rowPadding)
                        .padding(.trailing, Tokens.rowPadding)
                        .padding(.top, Tokens.space3)
                }
                ForEach(pins) { pin in
                    pinRow(pin)
                        .onDrop(of: [.text], delegate: PinDrop(target: pin.id, dragging: $dragging, store: store))
                }
                ForEach(pinnedNotes) { note in
                    PlaceRow(icon: "Note", title: note.displayTitle, editing: editing, unpin: {
                        Task { await store.setPinned(false, note: note) }
                    }) { openNote(note) }
                }
                if editing || empty {
                    PlaceRow(icon: "Plus", title: "Add folder or type", accent: true, chevron: false) { adding = true }
                }
            }
            .padding(.bottom, Tokens.space6)
            // Every type not pinned (Kore #988): a type made on the Mac shows
            // here on its own, since pins live in `.kore.json`, which Kore
            // Cloud does not carry. Pinning one moves it up; none left, no card.
            let types = store.types.filter { !store.isPinned(type: $0.key) }
            if !types.isEmpty {
                SectionLabel(text: "Types", count: types.count)
                    .padding(.horizontal, Tokens.sectionInset)
                    .padding(.bottom, Tokens.space1)
                Card {
                    ForEach(types, id: \.key) { type in
                        PlaceRow(icon: type.symbol ?? "Sym-widget", glyph: type.glyph, title: type.name,
                                 detail: noteCountLabel(store.noteCount(ofType: type.key))) {
                            open(VaultPin(kind: .type, target: type.key))
                        }
                        .contextMenu {
                            Button { store.togglePin(VaultPin(kind: .type, target: type.key)) } label: { Label("Pin to Notes", image: "Pin") }
                        }
                    }
                }
                .padding(.bottom, Tokens.space6)
                .accessibilityIdentifier("home-types")
            }
            Card {
                PlaceRow(icon: "Note", title: "All notes", detail: noteCountLabel(store.notes.count), action: allNotes)
                PlaceRow(icon: "BoardView", title: "Canvases", action: canvases)
                if cloud.connected || VersionsDemo.on {
                    PlaceRow(icon: "Trash", title: "Recently deleted", action: recentlyDeleted)
                }
            }
        }
        .onChange(of: empty) { _, now in if now { editing = false } }
        .sheet(isPresented: $adding) { PinPickerSheet().environment(store) }
    }

    @ViewBuilder private func pinRow(_ pin: VaultPin) -> some View {
        let unpin = { Haptics.selection(); store.unpin(pin.id) }
        let handle = AnyView(
            KoreIcon(name: "List", size: 18)
                .foregroundStyle(Color(token: Tokens.textMuted))
                .frame(width: KoreLayout.target, height: KoreLayout.target)
                .contentShape(Rectangle())
                .onDrag {
                    dragging = pin.id
                    return NSItemProvider(object: pin.id as NSString)
                }
                .accessibilityLabel("Reorder \(label(pin))")
        )
        switch pin.kind {
        case .folder:
            PlaceRow(icon: store.folderIcon(pin.target), glyph: store.type(homedIn: pin.target)?.glyph, title: label(pin),
                     detail: noteCountLabel(store.noteCount(in: pin.target)),
                     editing: editing, unpin: unpin, handle: handle) { open(pin) }
                .contextMenu { Button { store.unpin(pin.id) } label: { Label("Unpin", image: "PinOff") } }
        case .page:
            PlaceRow(icon: store.pages.pinned(pin.target).symbol, title: label(pin), detail: "Live page",
                     editing: editing, unpin: unpin, handle: handle) { open(pin) }
                .contextMenu { Button { store.unpin(pin.id) } label: { Label("Unpin", image: "PinOff") } }
        case .type:
            // A type with no notes yet still shows, at zero.
            let type = store.type(pin.target)
            PlaceRow(icon: type?.symbol ?? "Sym-widget", glyph: type?.glyph, title: label(pin), detail: "Type · " + noteCountLabel(store.noteCount(ofType: pin.target)),
                     editing: editing, unpin: unpin, handle: handle) { open(pin) }
                .contextMenu { Button { store.unpin(pin.id) } label: { Label("Unpin", image: "PinOff") } }
        }
    }

    private func label(_ pin: VaultPin) -> String {
        switch pin.kind {
        case .folder: pin.label ?? store.folderLabel(pin.target)
        case .type: pin.label ?? store.type(pin.target)?.name ?? pin.target
        case .page: pin.label ?? store.pages.pinned(pin.target).name
        }
    }
}

/// A pin dragged by its handle over another row takes that row's place.
private struct PinDrop: DropDelegate {
    let target: String
    @Binding var dragging: String?
    let store: VaultStore

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        Haptics.selection()
        withAnimation(.koreSnappy) { store.movePin(dragging, onto: target) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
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
        if store.isPinned(folder: path) {
            Button { store.unpin(VaultPin(kind: .folder, target: path).id) } label: { Label("Unpin", image: "PinOff") }
        } else {
            Button { store.pin(VaultPin(kind: .folder, target: path)) } label: { Label("Pin to Notes", image: "Pin") }
        }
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
        for note in store.notes where !note.folder.isEmpty { held[note.folder, default: 0] += 1 }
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
    @Environment(VaultStore.self) private var store
    /// Nil until first read, so a vault with tags never says it has nothing.
    @State private var tags: [TagNode]?

    private struct Source: Equatable { let tags: [String: [String]], types: [String] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            types
            if let tags, !tags.isEmpty {
                SectionLabel(text: "Tags")
                    .padding(.horizontal, Tokens.sectionInset)
                    .padding(.top, store.types.isEmpty ? 0 : Tokens.space5)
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
            EmptyState(title: "No types yet", icon: "Sym-widget", message: "A type is a tag with fields, like Person or Project. Make one in Kore on the Mac, or ask Chat.")
                .padding(.top, 60)
                .frame(maxWidth: .infinity)
        } else if !store.types.isEmpty {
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
                        if store.isPinned(type: type.key) {
                            Button { store.unpin(VaultPin(kind: .type, target: type.key).id) } label: { Label("Unpin", image: "PinOff") }
                        } else {
                            Button { store.pin(VaultPin(kind: .type, target: type.key)) } label: { Label("Pin to Notes", image: "Pin") }
                        }
                    }
                }
            }
        }
    }
}

/// A type's notes: one row each with the first fields that have a value.
/// A type whose home gives each note its own folder lists those folders,
/// with the note's status and how many notes each holds.
struct TypeNotesView: View {
    let type: NoteType
    let zoom: Namespace.ID
    var query = ""
    var sort: NoteListScreen.Sort = .titleAsc
    /// Cards in two columns instead of rows (the folder page's grid).
    var grid = false
    let open: (NoteSummary) -> Void
    let openFolder: (String) -> Void
    @Environment(VaultStore.self) private var store
    @State private var values: [String: [String: FrontmatterValue]] = [:]

    var body: some View {
        // A folder per note: only the notes whose folder sits in the home
        // are its folders (one filed elsewhere is no subfolder here).
        let typed = store.notes(ofType: type.key)
        let all = sort.ordered(type.isFolderNoteHome ? typed.filter { type.holds(folder: $0.folder) } : typed, opened: sort == .openedDesc ? store.opens : [:])
        let words = TypeSearch.words(query)
        let notes = words.isEmpty ? all : all.filter { TypeSearch.matches(words, title: $0.displayTitle, cells: cells($0)) }
        Group {
            if notes.isEmpty && !words.isEmpty {
                EmptyState(title: "No matches", icon: "Search", message: "No \(type.name.lowercased()) has every word of \u{201C}\(query.trimmingCharacters(in: .whitespaces))\u{201D}.")
                    .padding(.top, 40)
                    .frame(maxWidth: .infinity)
            } else if notes.isEmpty {
                EmptyState(title: "No \(type.name.lowercased()) yet", icon: type.symbol ?? "Sym-widget", message: "Tap + to write the first one.")
                    .padding(.top, 60)
                    .frame(maxWidth: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    SectionLabel(text: type.isFolderNoteHome ? "Folders" : type.name, count: notes.count)
                        .padding(.horizontal, Tokens.sectionInset)
                        .padding(.bottom, Tokens.space2)
                    if grid {
                        cards(notes)
                    } else if type.isFolderNoteHome {
                        // Folders are navigation rows: in a card.
                        Card {
                            ForEach(notes) { note in folderRow(note) }
                        }
                    } else {
                        // Notes are free rows on the app background.
                        VStack(spacing: 0) {
                            ForEach(notes) { note in
                                NoteRowButton(note: note, zoom: zoom, open: open, swipe: true) { noteRow(note) }
                            }
                        }
                        .padding(.horizontal, Tokens.screenMargin)
                    }
                }
            }
        }
        .task(id: all.map(\.path) + [String(store.revision)]) {
            let vault = store.vault, paths = all.map(\.path)
            let read = await Task.detached(priority: .userInitiated) { vault.frontmatter(of: paths) }.value
            values = read
        }
    }

    /// Every field of the note as its row shows it, for the search.
    private func cells(_ note: NoteSummary) -> [String] {
        let stored = values[note.path] ?? [:]
        return type.properties.compactMap { property in
            stored[property.key].map { $0.items.map(NoteField.linkLabel).joined(separator: ", ") }
        }
    }

    /// The first two of the type's fields that hold a short value, then the day.
    private func subtitle(_ note: NoteSummary) -> String {
        let stored = values[note.path] ?? [:]
        let parts = type.properties.compactMap { property -> String? in
            guard let value = stored[property.key], !value.items.isEmpty else { return nil }
            let text = value.items.map(NoteField.linkLabel).joined(separator: ", ")
            return text.count > 32 ? nil : text
        }
        return (Array(parts.prefix(2)) + [note.modified.koreShort]).joined(separator: " · ")
    }

    /// The type's status (a status or select field), with its option's
    /// colour for the dot, as the table's badge shows it.
    private func status(_ note: NoteSummary) -> (text: String, color: OptionColor)? {
        let stored = values[note.path] ?? [:]
        guard let property = type.properties.first(where: { $0.type == "status" }) ?? type.properties.first(where: { $0.type == "select" }),
              let text = stored[property.key]?.items.first else { return nil }
        return (text, OptionColor.of(text, colors: property.shownColors))
    }

    private func noteRow(_ note: NoteSummary) -> some View {
        HStack(spacing: KoreLayout.glyphGap) {
            PlaceGlyph(symbol: type.symbol ?? "Note", glyph: type.glyph)
            VStack(alignment: .leading, spacing: 2) {
                Text(note.displayTitle)
                    .font(.kore(.row, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                Text(subtitle(note))
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Tokens.cardPadding)
        .frame(minHeight: KoreLayout.rowNote)
        .contentShape(Rectangle())
    }

    /// The grid: a folder per note as a compact card (Tauri's subfolder
    /// cards), other notes as the Notes tab's cards, two columns dealt row
    /// by row so the order still reads left to right.
    private func cards(_ notes: [NoteSummary]) -> some View {
        HStack(alignment: .top, spacing: Tokens.space3) {
            ForEach(0..<2, id: \.self) { column in
                LazyVStack(spacing: Tokens.space3) {
                    ForEach(Array(notes.enumerated()).filter { $0.offset % 2 == column }.map(\.element)) { note in
                        if type.isFolderNoteHome {
                            folderCard(note)
                        } else {
                            NoteRowButton(note: note, zoom: zoom, open: open) { NoteCard(note: note, type: type) }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Tokens.screenMargin)
    }

    private func folderCard(_ note: NoteSummary) -> some View {
        Button { openFolder(note.folder) } label: {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                KoreGlyph(name: "Folder").frame(maxWidth: .infinity, alignment: .leading)
                Text(note.displayTitle)
                    .font(.kore(.row, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: Tokens.space1) {
                    if let status = status(note) {
                        Circle().fill(Color(token: Tokens.optionDot(status.color))).frame(width: Tokens.space2, height: Tokens.space2)
                        Text(status.text)
                        Text("·")
                    }
                    let count = store.noteCount(in: note.folder)
                    Text(count == 1 ? "1 note" : "\(count) notes")
                }
                .font(.kore(.secondary))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .lineLimit(1)
            }
            .padding(Tokens.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
            .contentShape(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
        }
        .buttonStyle(KorePressStyle(shape: AnyShape(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))))
        .accessibilityLabel(note.displayTitle)
    }

    private func folderRow(_ note: NoteSummary) -> some View {
        Button { openFolder(note.folder) } label: {
            HStack(spacing: KoreLayout.glyphGap) {
                KoreGlyph(name: "Folder")
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.displayTitle)
                        .font(.kore(.row))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                    HStack(spacing: Tokens.space1) {
                        if let status = status(note) {
                            Circle().fill(Color(token: Tokens.optionDot(status.color))).frame(width: Tokens.space2, height: Tokens.space2)
                            Text(status.text)
                            Text("·")
                        }
                        let count = store.noteCount(in: note.folder)
                        Text(count == 1 ? "1 note" : "\(count) notes")
                    }
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineLimit(1)
                }
                Spacer(minLength: Tokens.space2)
                KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
            }
            .padding(.horizontal, Tokens.rowPadding)
            .frame(minHeight: KoreLayout.rowDouble)
            .contentShape(Rectangle())
        }
        .buttonStyle(KorePressStyle())
    }
}

/// Filter on All notes: what to show, then Tag, Property, Linked to,
/// Linked by and Updated. Each filter opens its own picker; an active one clears with ×.
struct NotesFilterSheet: View {
    struct Choice: Identifiable {
        let value: NoteListScreen.Show
        let title: String
        var count: Int? = nil
        var id: NoteListScreen.Show { value }
    }

    /// What the list shows: a folder's notes, files or both; on All notes
    /// also No type and each type.
    var show: Binding<NoteListScreen.Show>?
    var choices: [Choice] = []
    let tags: [String]
    let property: String?
    let linkedTo: String?
    var linkedBy: String? = nil
    let updated: String?
    let pick: (NoteListScreen.Picking) -> Void
    let clear: (NoteListScreen.Picking) -> Void
    let reset: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var nothingToReset: Bool {
        (show?.wrappedValue ?? .notes) == .notes && tags.isEmpty && property == nil && linkedTo == nil && linkedBy == nil && updated == nil
    }

    var body: some View {
        KoreSheet(title: "Filter", leading: ("Reset", { reset() }), leadingDisabled: nothingToReset, done: {}) {
            VStack(alignment: .leading, spacing: 0) {
                SectionLabel(text: "Filter by")
                    .padding(.horizontal, Tokens.cardPadding)
                KoreCard {
                    filter(.tags, "Tag", icon: "Hash", value: tags.isEmpty ? nil : tags.map { "#" + $0 }.joined(separator: ", "))
                    filter(.property, "Property", icon: "Sliders", value: property)
                    filter(.linkedTo, "Linked to", icon: "WikiLink", value: linkedTo)
                    filter(.linkedBy, "Linked by", icon: "WikiLink", value: linkedBy)
                    filter(.updated, "Updated", icon: "History", value: updated)
                }
                if show != nil {
                    SectionLabel(text: "Show")
                        .padding(.horizontal, Tokens.cardPadding)
                        .padding(.top, Tokens.space4)
                    KoreCard {
                        ForEach(choices) { item in choice(item.value, item.count.map { "\(item.title) · \($0)" } ?? item.title) }
                    }
                }
            }
        }
    }

    private func choice(_ value: NoteListScreen.Show, _ title: String) -> some View {
        let chosen = show?.wrappedValue == value
        return Button { show?.wrappedValue = value } label: {
            KoreRow(title: title, accessory: chosen ? .check : .none)
                .padding(.horizontal, Tokens.rowPadding)
        }
        .buttonStyle(KorePressStyle())
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func filter(_ kind: NoteListScreen.Picking, _ title: String, icon: String, value: String?) -> some View {
        HStack(spacing: 0) {
            Button { pick(kind) } label: {
                KoreRow(glyph: icon, title: title, accessory: .value(value ?? "Any"), glyphTint: value == nil ? Tokens.textSecondary : Tokens.accent)
                    .padding(.horizontal, Tokens.rowPadding)
            }
            .buttonStyle(KorePressStyle())
            if value != nil {
                Button { clear(kind) } label: {
                    KoreIcon(name: "Close", size: 16)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(width: Tokens.space6 + Tokens.space2, height: KoreLayout.target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear \(title)")
            }
        }
    }
}
