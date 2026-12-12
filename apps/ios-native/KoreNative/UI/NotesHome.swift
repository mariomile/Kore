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

extension VaultStore {
    /// How many notes live in `folder` and below.
    func noteCount(in folder: String) -> Int {
        let prefix = folder + "/"
        return notes.reduce(0) { $0 + ($1.folder == folder || $1.folder.hasPrefix(prefix) ? 1 : 0) }
    }

    /// The glyph a folder shows: its type's, Daily's sun, the inbox tray, or a folder.
    func folderIcon(_ folder: String) -> String {
        if let symbol = type(homedIn: folder)?.symbol { return symbol }
        let name = folder.lowercased()
        if !daily.folder.isEmpty, name == daily.folder.lowercased() { return "Sun" }
        if (folder as NSString).lastPathComponent.lowercased() == "inbox" { return "Inbox" }
        return "Folder"
    }

    /// A folder's name, or the label its pin gives it.
    func folderLabel(_ folder: String) -> String {
        if let label = pins.first(where: { $0.kind == .folder && $0.target == folder })?.label { return label }
        return folder.isEmpty ? "Vault" : (folder as NSString).lastPathComponent
    }
}

extension Vault {
    /// The notes among `paths` whose frontmatter holds a value for `key`.
    func paths(holding key: String, among paths: [String]) -> Set<String> {
        var found = Set<String>()
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: paths.count) { i in
            guard let handle = try? FileHandle(forReadingFrom: url(for: paths[i])) else { return }
            defer { try? handle.close() }
            let head = String(decoding: (try? handle.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
            guard head.hasPrefix("---"), let value = NoteText.frontmatterValues(head).first(where: { $0.key == key })?.value,
                  !value.items.isEmpty else { return }
            lock.lock(); found.insert(paths[i]); lock.unlock()
        }
        return found
    }

    /// The frontmatter of each note among `paths`, from the first 4 KB.
    func frontmatter(of paths: [String]) -> [String: [String: FrontmatterValue]] {
        var out: [String: [String: FrontmatterValue]] = [:]
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: paths.count) { i in
            guard let handle = try? FileHandle(forReadingFrom: url(for: paths[i])) else { return }
            defer { try? handle.close() }
            let head = String(decoding: (try? handle.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
            guard head.hasPrefix("---") else { return }
            let values = Dictionary(NoteText.frontmatterValues(head).map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
            lock.lock(); out[paths[i]] = values; lock.unlock()
        }
        return out
    }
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

/// A type as a pill: its icon and name on the accent's soft tone.
struct TypePill: View {
    let type: NoteType
    var compact = false

    var body: some View {
        HStack(spacing: Tokens.space1) {
            if let glyph = type.glyph {
                Text(glyph).font(.system(size: compact ? 12 : 15))
            } else {
                KoreIcon(name: type.symbol ?? "Sym-widget", size: compact ? 14 : 18)
            }
            Text(type.name).lineLimit(1)
        }
        .font(.inter(compact ? 13 : 15, .medium))
        .foregroundStyle(Color(token: Tokens.accentSoftText))
        .padding(.horizontal, compact ? Tokens.space2 : Tokens.space3)
        .frame(minHeight: compact ? 26 : 36)
        .background(Capsule().fill(Color(token: Tokens.accentSoft)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Type \(type.name)")
    }
}

/// Notes | Folders | Types: three options on a tone track, the chosen one on the page surface.
struct SegmentedPicker: View {
    @Binding var selection: NoteListScreen.Segment
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            option(.notes, "Notes", icon: "Notes")
            option(.folders, "Folders", icon: "Folder")
            option(.types, "Types", icon: "Sym-widget")
        }
        .padding(3)
        .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
        .koreFeedback(.selection, trigger: selection)
    }

    private func option(_ value: NoteListScreen.Segment, _ title: String, icon: String) -> some View {
        Button {
            withAnimation(.snappy) { selection = value }
        } label: {
            HStack(spacing: Tokens.space1 + 2) {
                KoreIcon(name: icon, size: 18)
                Text(title).font(.inter(15, .medium)).lineLimit(1)
            }
            .foregroundStyle(Color(token: selection == value ? Tokens.text : Tokens.textSecondary))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                if selection == value {
                    Capsule().fill(Color(token: Tokens.surface)).matchedGeometryEffect(id: "thumb", in: thumb)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == value ? .isSelected : [])
    }
}

/// A rounded card of rows (Notes home, Settings): the surface tone alone
/// sets it off the page, no border (house rule: state and grouping as tone).
struct Card<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0, content: content)
            .padding(Tokens.cardInset)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
            .padding(.horizontal, Tokens.screenMargin)
    }
}

/// One row of the home, as Tauri's folder row: the icon on a soft tile,
/// the name over its detail ("12 notes", "Type · 3 notes"), a chevron.
private struct PlaceRow: View {
    let icon: String
    var glyph: String? = nil
    let title: String
    var detail: String? = nil
    var muted = false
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
                HStack(spacing: Tokens.iconGap) {
                    ZStack {
                        RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surfaceHover))
                        if let glyph {
                            Text(glyph).font(.system(size: 16))
                        } else {
                            KoreIcon(name: icon, size: 18).foregroundStyle(Color(token: accent ? Tokens.accent : Tokens.textMuted))
                        }
                    }
                    .frame(width: Tokens.iconColumn, height: Tokens.iconColumn)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.inter(16))
                            .foregroundStyle(Color(token: accent ? Tokens.accent : Tokens.text))
                            .lineLimit(1)
                        if let detail {
                            Text(detail)
                                .font(.inter(13))
                                .foregroundStyle(Color(token: Tokens.textMuted))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: Tokens.space2)
                    if chevron && !editing {
                        KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                    }
                }
                .padding(.horizontal, Tokens.rowPadding)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .disabled(editing)
            // Trailing, where the chevron was: the icon and the title keep
            // their keylines in Edit, so the rows never jump sideways.
            if editing, let unpin {
                Button(action: unpin) {
                    KoreIcon(name: "PinOff", size: 18)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(width: Tokens.rowMinHeight, height: Tokens.rowMinHeight)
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
private func noteCountLabel(_ count: Int) -> String {
    "\(count.formatted()) \(count == 1 ? "note" : "notes")"
}

/// The home under the search field: Pinned (folders and types from
/// `.kore.json`, then pinned notes) with Edit, and the All notes row. Edit
/// unpins and reorders in place, and adds a folder or type from a picker.
struct NotesHomeList: View {
    let open: (VaultPin) -> Void
    let allNotes: () -> Void
    let canvases: () -> Void
    let openNote: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store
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
            HStack(alignment: .lastTextBaseline) {
                SectionTitle(text: "Pinned")
                Spacer()
                if !empty {
                    Button(editing ? "Done" : "Edit") {
                        Haptics.selection()
                        withAnimation(.snappy) { editing.toggle() }
                    }
                    .font(.inter(15, .medium))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(minHeight: Tokens.rowMinHeight)
                }
            }
            .frame(minHeight: Tokens.rowMinHeight, alignment: .bottom)
            .padding(.leading, Tokens.sectionInset)
            .padding(.trailing, Tokens.screenMargin + Tokens.rowPadding)
            .padding(.bottom, Tokens.space1)
            Card {
                if empty {
                    // On the text edge of the row it explains (Add folder or type).
                    Text("Keep the folders and types you open most here.")
                        .font(.inter(15))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, Tokens.textLeading - Tokens.cardInset)
                        .padding(.trailing, Tokens.rowPadding)
                        .padding(.top, Tokens.space3)
                }
                ForEach(pins) { pin in
                    pinRow(pin)
                        .onDrop(of: [.text], delegate: PinDrop(target: pin.id, dragging: $dragging, store: store))
                }
                ForEach(pinnedNotes) { note in
                    PlaceRow(icon: "Note", title: note.displayTitle, muted: true, editing: editing, unpin: {
                        Task { await store.setPinned(false, note: note) }
                    }) { openNote(note) }
                }
                if editing || empty {
                    PlaceRow(icon: "Plus", title: "Add folder or type", accent: true, chevron: false) { adding = true }
                }
            }
            .padding(.bottom, Tokens.space6)
            Card {
                PlaceRow(icon: "Note", title: "All notes", detail: noteCountLabel(store.notes.count), muted: true, action: allNotes)
                PlaceRow(icon: "BoardView", title: "Canvases", muted: true, action: canvases)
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
                .frame(width: 44, height: 44)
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
        case .type:
            // A type with no notes yet still shows, at zero.
            let type = store.type(pin.target)
            PlaceRow(icon: type?.symbol ?? "Sym-widget", glyph: type?.glyph, title: label(pin), detail: "Type · " + noteCountLabel(store.notes(ofType: pin.target).count),
                     editing: editing, unpin: unpin, handle: handle) { open(pin) }
                .contextMenu { Button { store.unpin(pin.id) } label: { Label("Unpin", image: "PinOff") } }
        }
    }

    private func label(_ pin: VaultPin) -> String {
        switch pin.kind {
        case .folder: pin.label ?? store.folderLabel(pin.target)
        case .type: pin.label ?? store.type(pin.target)?.name ?? pin.target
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
        withAnimation(.snappy) { store.movePin(dragging, onto: target) }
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
                        .font(.inter(15))
                        .foregroundStyle(Color(token: Tokens.textMuted))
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
                    PlaceIcon(symbol: icon, glyph: glyph, size: Tokens.iconColumn, muted: !pinned)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                        if let detail {
                            Text(detail).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: Tokens.space2)
                    if pinned {
                        KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent))
                    }
                }
                .padding(.leading, CGFloat(depth) * Tokens.space6)
                .frame(minHeight: Tokens.rowMinHeight + Tokens.space2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(pinned ? "Pinned" : "")
            if let disclosure, let folder {
                Button {
                    withAnimation(.snappy) {
                        if disclosure { expanded.remove(folder) } else { expanded.insert(folder) }
                    }
                } label: {
                    KoreIcon(name: disclosure ? "ChevronDown" : "ChevronRight", size: 16)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(width: 32, height: Tokens.rowMinHeight)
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

    private struct Node: Identifiable {
        let path: String
        var count = 0
        var children: [String] = []
        var id: String { path }
    }

    var body: some View {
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

    /// Folders from the note paths, each counting the notes below it.
    private var tree: [String: Node] {
        var nodes: [String: Node] = ["": Node(path: "")]
        for note in store.notes where !note.folder.isEmpty {
            var path = ""
            for segment in note.folder.split(separator: "/") {
                let parent = path
                path = path.isEmpty ? String(segment) : path + "/" + segment
                if nodes[path] == nil {
                    nodes[path] = Node(path: path)
                    nodes[parent]?.children.append(path)
                }
                nodes[path]?.count += 1
            }
        }
        return nodes
    }

    private func flatten(_ paths: [String], nodes: [String: Node], depth: Int) -> [(path: String, depth: Int)] {
        paths.flatMap { path -> [(path: String, depth: Int)] in
            let children = (nodes[path]?.children ?? []).sorted(by: order)
            return [(path, depth)] + (expanded.contains(path) ? flatten(children, nodes: nodes, depth: depth + 1) : [])
        }
    }

    private func row(_ path: String, depth: Int, node: Node?) -> some View {
        let hasChildren = !(node?.children.isEmpty ?? true)
        let isOpen = expanded.contains(path)
        // The icon in the card's icon column and the name on its text edge,
        // as every other row; a child one step in; the disclosure at the end.
        return HStack(spacing: 0) {
            Button { open(path) } label: {
                HStack(spacing: Tokens.iconGap) {
                    KoreIcon(name: store.folderIcon(path), size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                        .frame(width: Tokens.iconColumn)
                    Text((path as NSString).lastPathComponent)
                        .font(.inter(16, .medium))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                    if store.isPinned(folder: path) {
                        HStack(spacing: 2) {
                            KoreIcon(name: "Pin", size: 12)
                            Text("Pinned")
                        }
                        .font(.inter(12, .medium))
                        .foregroundStyle(Color(token: Tokens.accentSoftText))
                        .padding(.horizontal, Tokens.space2)
                        .frame(minHeight: 22)
                        .background(Capsule().fill(Color(token: Tokens.accentSoft)))
                    }
                    Spacer(minLength: Tokens.space2)
                    Text((node?.count ?? 0).formatted())
                        .font(.inter(13))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .monospacedDigit()
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { FolderPinMenu(path: path) }
            Button {
                withAnimation(.snappy) { if isOpen { expanded.remove(path) } else { expanded.insert(path) } }
            } label: {
                KoreIcon(name: "ChevronRight", size: 14)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hasChildren ? 1 : 0)
            .disabled(!hasChildren)
            .accessibilityLabel(isOpen ? "Close \((path as NSString).lastPathComponent)" : "Open \((path as NSString).lastPathComponent)")
        }
        .padding(.leading, Tokens.rowPadding + CGFloat(depth) * Tokens.space6)
        .padding(.trailing, Tokens.cardInset)
    }
}

/// Every type: its icon, its name, where its notes live, how many there are.
struct TypesListView: View {
    let open: (String) -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        if store.types.isEmpty {
            EmptyState(title: "No types yet", icon: "Sym-widget", message: "A type is a tag with fields, like Person or Project. Make one in Kore on the Mac, or ask Chat.")
                .padding(.top, 60)
                .frame(maxWidth: .infinity)
        } else {
            Card {
                ForEach(store.types) { type in
                    Button { open(type.key) } label: {
                        HStack(spacing: Tokens.iconGap) {
                            PlaceIcon(symbol: type.symbol ?? "Sym-widget", glyph: type.glyph, size: Tokens.iconColumn)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: Tokens.space2) {
                                    Text(type.name)
                                        .font(.inter(17, .medium))
                                        .foregroundStyle(Color(token: Tokens.text))
                                    if store.isPinned(type: type.key) {
                                        KoreIcon(name: "Pin", size: 12).foregroundStyle(Color(token: Tokens.accentSoftText))
                                    }
                                }
                                Text(type.homeFolder.map { "In \($0)" } ?? "No folder")
                                    .font(.inter(13))
                                    .foregroundStyle(Color(token: Tokens.textMuted))
                                    .lineLimit(1)
                            }
                            Spacer(minLength: Tokens.space2)
                            Text(store.notes(ofType: type.key).count.formatted())
                                .font(.inter(15))
                                .foregroundStyle(Color(token: Tokens.textMuted))
                                .monospacedDigit()
                            KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                        .padding(.horizontal, Tokens.rowPadding)
                        .frame(minHeight: 60)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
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
                    SectionTitle(text: "\(type.isFolderNoteHome ? "Folders" : type.name) · \(notes.count)")
                        .padding(.horizontal, Tokens.space5)
                        .padding(.bottom, Tokens.space2)
                    if grid {
                        cards(notes)
                    } else {
                        Card {
                            ForEach(notes) { note in
                                if type.isFolderNoteHome {
                                    folderRow(note)
                                } else {
                                    NoteRowButton(note: note, zoom: zoom, open: open) { noteRow(note) }
                                }
                            }
                        }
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
        return (text, OptionColor.of(text, colors: property.colors))
    }

    private func noteRow(_ note: NoteSummary) -> some View {
        HStack(spacing: Tokens.space3) {
            PlaceIcon(symbol: type.symbol ?? "Note", glyph: type.glyph, size: 40, muted: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(note.displayTitle)
                    .font(.inter(17, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                Text(subtitle(note))
                    .font(.inter(14))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Tokens.space3)
        .frame(minHeight: 64)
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
                KoreIcon(name: "Folder", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                Text(note.displayTitle)
                    .font(.inter(16, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: Tokens.space1) {
                    if let status = status(note) {
                        Circle().fill(Color(token: Tokens.optionDot(status.color))).frame(width: 8, height: 8)
                        Text(status.text)
                        Text("·")
                    }
                    let count = store.noteCount(in: note.folder)
                    Text(count == 1 ? "1 note" : "\(count) notes")
                }
                .font(.inter(13))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .lineLimit(1)
            }
            .padding(Tokens.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
            .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(note.displayTitle)
    }

    private func folderRow(_ note: NoteSummary) -> some View {
        Button { openFolder(note.folder) } label: {
            HStack(spacing: Tokens.space3) {
                PlaceIcon(symbol: "Folder", size: 40, muted: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.displayTitle)
                        .font(.inter(17, .medium))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                    HStack(spacing: Tokens.space1) {
                        if let status = status(note) {
                            Circle().fill(Color(token: Tokens.optionDot(status.color))).frame(width: 8, height: 8)
                            Text(status.text)
                            Text("·")
                        }
                        let count = store.noteCount(in: note.folder)
                        Text(count == 1 ? "1 note" : "\(count) notes")
                    }
                    .font(.inter(14))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .lineLimit(1)
                }
                Spacer(minLength: Tokens.space2)
                KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
            }
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .padding(.horizontal, Tokens.space1)
    }
}

/// Filter on All notes: what to show, then Tag, Property, Linked to and
/// Updated. Each filter opens its own picker; an active one clears with ×.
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
    let updated: String?
    let pick: (NoteListScreen.Picking) -> Void
    let clear: (NoteListScreen.Picking) -> Void
    let reset: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    filter(.tags, "Tag", icon: "Hash", value: tags.isEmpty ? nil : tags.map { "#" + $0 }.joined(separator: ", "))
                    filter(.property, "Property", icon: "Sliders", value: property)
                    filter(.linkedTo, "Linked to", icon: "WikiLink", value: linkedTo)
                    filter(.updated, "Updated", icon: "History", value: updated)
                } header: { SectionTitle(text: "Filter by") }
                if show != nil {
                    Section {
                        ForEach(choices) { item in choice(item.value, item.count.map { "\(item.title) · \($0)" } ?? item.title) }
                    } header: { SectionTitle(text: "Show") }
                }
            }
            .koreList()
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset") { reset() }
                        .disabled((show?.wrappedValue ?? .notes) == .notes && tags.isEmpty && property == nil && linkedTo == nil && updated == nil)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Check") }
                        .accessibilityLabel("Done")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func choice(_ value: NoteListScreen.Show, _ title: String) -> some View {
        let chosen = show?.wrappedValue == value
        return Button { show?.wrappedValue = value } label: {
            HStack {
                Text(title).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                Spacer()
                if chosen { KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent)) }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowSeparator(.hidden)
        .listRowBackground(Color(token: Tokens.surface))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func filter(_ kind: NoteListScreen.Picking, _ title: String, icon: String, value: String?) -> some View {
        HStack(spacing: Tokens.space2) {
            Button { pick(kind) } label: {
                HStack(spacing: Tokens.iconGap) {
                    // The icon column every list shares, so the label sits on the text edge.
                    KoreIcon(name: icon, size: 20).foregroundStyle(Color(token: value == nil ? Tokens.textSecondary : Tokens.accent))
                        .frame(width: Tokens.iconColumn)
                    Text(title).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                    Spacer(minLength: Tokens.space2)
                    Text(value ?? "Any")
                        .font(.inter(15))
                        .foregroundStyle(Color(token: value == nil ? Tokens.textMuted : Tokens.accentSoftText))
                        .lineLimit(1)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if value != nil {
                Button { clear(kind) } label: {
                    KoreIcon(name: "Close", size: 16)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(width: 32, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear \(title)")
            }
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color(token: Tokens.surface))
    }
}
