import SwiftUI

/// The Tauri Mac sidebar (components/sidebar): the primary destinations as
/// one row of round buttons, then the shelves (Pinned, Types, Folders, Tags).
/// Rows are Kore's rounded rows: no dividers, the selected row a step in the
/// surface ramp, never a coloured slab.
struct Sidebar: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    /// Starts from the last read, so a column toggled back in shows its tags at once.
    @State private var tags: [TagNode] = SidebarLists.tags
    /// The Folders shelf's filter (sidebar-folders.tsx "Filter folders").
    @State private var folderQuery = ""
    /// The Tags shelf's filter (sidebar-tag-shelf.tsx "Filter tags").
    @State private var tagQuery = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: MacTokens.space2) {
                SearchPill { session.showsQuickOpen = true }
                AudioMemoButton()
            }
            .padding(.horizontal, MacTokens.space2)
            .padding(.top, MacTokens.space1)
            // 12 pt under the search, the shelves 4 pt below (Tauri's mt-3, mt-1).
            NavRow()
                .padding(.horizontal, 10)
                .padding(.top, MacTokens.space3)
            ScrollView {
                // No gap between shelves: each title brings its own 16 pt
                // above it, as Tauri's sidebar-disclosure (pt-4).
                VStack(alignment: .leading, spacing: 0) {
                    if session.sidebarTabs { SidebarTabs() }
                    pinned
                    types
                    folders
                    tagShelf
                    LibraryShelf()
                }
                .padding(.horizontal, MacTokens.space2)
                .padding(.top, MacTokens.space1)
                .padding(.bottom, MacTokens.space2)
                // Rows take the column's width and truncate, so a narrow column
                // never clips them from the leading edge.
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)
            // The update card and the vault row hold the column's foot: the
            // list scrolls above them and fades into that edge, so a row
            // half out of view reads as more to scroll, never as cut.
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            if let reading = store.firstReadShown {
                // The first read of a big vault: lists still filling never read as frozen.
                HStack(spacing: MacTokens.space2) {
                    Circle().fill(MacTokens.accent).frame(width: 6, height: 6)
                    Text(reading.label).font(MacTokens.font(MacTokens.textXs, .medium)).monospacedDigit()
                        .foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                }
                .padding(.horizontal, MacTokens.space5)
                .padding(.bottom, MacTokens.space2)
                .transition(.opacity)
            }
            VaultFooter()
                .padding(.horizontal, MacTokens.space2)
                .padding(.bottom, MacTokens.space2)
        }
        .task(id: store.revision) {
            tags = await store.tagTree()
            SidebarLists.tags = tags
        }
    }

    // MARK: Shelves

    private var lists: SidebarLists { SidebarLists.of(store) }
    private var pinnedNotes: [NoteSummary] { lists.pinned }

    @ViewBuilder private var pinned: some View {
        let pins = store.shownPins
        if !pins.isEmpty || !pinnedNotes.isEmpty {
            Shelf(title: "Pinned") {
                ForEach(pins) { pin in
                    switch pin.kind {
                    case .folder:
                        SidebarRow(icon: "Folder", label: pin.label ?? (pin.target as NSString).lastPathComponent,
                                   active: session.route == .folder(pin.target)) { session.open(.folder(pin.target)) }
                            .routeMenu(.folder(pin.target))
                    case .type:
                        let type = store.type(pin.target)
                        SidebarRow(icon: type?.symbol ?? "Layers", glyph: type?.glyph, label: pin.label ?? type?.name ?? pin.target,
                                   active: session.route == .type(pin.target)) { session.open(.type(pin.target)) }
                            .routeMenu(.type(pin.target))
                    case .page:
                        let page = store.pages.entry(pin.target)
                        SidebarRow(icon: page?.symbol ?? "Layers", label: page?.name ?? ((pin.target as NSString).lastPathComponent as NSString).deletingPathExtension,
                                   active: session.route == .file(pin.target)) { session.open(.file(pin.target)) }
                            .routeMenu(.file(pin.target))
                    }
                }
                ForEach(pinnedNotes) { note in
                    SidebarRow(icon: "Note", label: note.displayTitle, active: session.route == .note(note.path)) { session.open(.note(note.path)) }
                        .routeMenu(.note(note.path))
                }
            }
        }
    }

    @ViewBuilder private var types: some View {
        Shelf(title: "Types", add: { session.editingType = .new }, addHelp: "New type") {
            if store.types.isEmpty {
                SidebarRow(icon: "Plus", label: "New type", active: false) { session.editingType = .new }
            }
            ForEach(store.types) { type in
                SidebarRow(icon: type.symbol ?? "Layers", glyph: type.glyph, label: type.name,
                           active: session.route == .type(type.key)) { session.open(.type(type.key)) }
                    .routeMenu(.type(type.key))
                    .accessibilityIdentifier("sidebar.type.\(type.key)")
            }
        }
    }

    /// The vault's folders, then the notes at its root (Tauri lists them
    /// under the folders, with no icon of their own).
    private var folders: some View {
        Shelf(title: "Folders", search: $folderQuery, searchLabel: "Filter folders") {
            if let found = MacFolderTree.filter(lists.folders, folderQuery) {
                MacFolderTree(parent: "", depth: 0, children: found.children, expand: found.expand)
                // While filtering only folders show (sidebar-folders.tsx).
                if found.expand.isEmpty && folderQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                    ForEach(lists.rootNotes) { note in
                        SidebarRow(icon: "", label: note.displayTitle, active: session.route == .note(note.path)) { session.open(.note(note.path)) }
                            .routeMenu(.note(note.path))
                    }
                }
            } else {
                Text("No folder matches")
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textMuted)
                    .padding(.leading, MacTokens.space2 + MacTokens.sidebarIcon + MacTokens.space2)
                    .padding(.top, MacTokens.space2)
            }
        }
    }

    /// Every tag that is not a type, nested on `/` as Tauri's Tags shelf: a
    /// type's sub-tags come up to the top by their full path.
    @ViewBuilder private var tagShelf: some View {
        let shown = TagNode.shelf(tags, types: Set(store.types.map { TagMembership.fold($0.tag) }))
        if !shown.isEmpty {
            Shelf(title: "Tags", search: $tagQuery, searchLabel: "Filter tags") {
                if let found = TagNode.filter(shown, tagQuery) {
                    ForEach(found.nodes) { TagBranch(node: $0, depth: 0, expand: found.expand) }
                } else {
                    Text("No tag matches")
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textMuted)
                        .padding(.leading, MacTokens.space2 + MacTokens.sidebarIcon + MacTokens.space2)
                        .padding(.top, MacTokens.space2)
                }
            }
        }
    }
}

/// One tag of the Tags shelf and, while open, the tags under it: as a
/// folder, a click opens its page and its branch.
private struct TagBranch: View {
    let node: TagNode
    let depth: Int
    var expand: Set<String> = []
    @Environment(MacSession.self) private var session
    @AppStorage private var stored: Bool

    init(node: TagNode, depth: Int, expand: Set<String> = []) {
        self.node = node
        self.depth = depth
        self.expand = expand
        _stored = AppStorage(wrappedValue: false, "kore.mac.tagOpen.\(node.key)")
    }

    private var open: Bool {
        get { stored || expand.contains(node.key) }
        nonmutating set { stored = newValue }
    }

    var body: some View {
        let hasChildren = !node.children.isEmpty
        SidebarRow(icon: "Hash", label: node.name, count: node.count, depth: depth, active: session.route == .tag(node.tag)) {
            session.open(.tag(node.tag))
            if hasChildren { withAnimation(MacTokens.snappy) { open = true } }
        }
        .contextMenu {
            Button("Open in New Tab") { session.newTab(.tag(node.tag)) }
            Button("Open to the Right") { session.openToTheRight(.tag(node.tag)) }
            if hasChildren { Button(open ? "Collapse" : "Expand") { open.toggle() } }
        }
        .accessibilityIdentifier("sidebar.tag.\(node.key)")
        if open && hasChildren {
            ForEach(node.children) { TagBranch(node: $0, depth: depth + 1, expand: expand) }
        }
    }
}

/// What the shelves list, derived from the notes once per change of the
/// list: the body runs on every route change and on every toggle of the
/// column, and walking thousands of notes there each time was the cost of
/// showing the sidebar.
struct SidebarLists {
    var version = -1
    var pinned: [NoteSummary] = []
    var folders: [String: [String]] = [:]
    var rootNotes: [NoteSummary] = []

    @MainActor private static var cached: (store: ObjectIdentifier, lists: SidebarLists)?
    @MainActor static var tags: [TagNode] = []

    @MainActor static func of(_ store: VaultStore) -> SidebarLists {
        let id = ObjectIdentifier(store)
        if let cached, cached.store == id, cached.lists.version == store.notesVersion { return cached.lists }
        let notes = store.notes
        let lists = SidebarLists(
            version: store.notesVersion,
            pinned: notes.filter(\.pinned),
            folders: MacFolderTree.index(notes),
            rootNotes: notes.filter { $0.folder.isEmpty }
                .sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending })
        if cached?.store != id { tags = [] }
        cached = (id, lists)
        return lists
    }
}

/// Daily notes, All notes, Tasks, Chat, Graph and Memory: Tauri's 32 pt
/// round buttons, the chosen one on surface-active in the accent.
private struct NavRow: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var memoryKit = false
    /// The selected button's disc glides to the one chosen.
    @Namespace private var selection

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            button("Pencil", "Daily notes  ⌘D", .today, active: session.route.isDaily)
            button("Note", "All notes  ⌘⇧A", .allNotes, active: session.route == .allNotes || isNote)
            button("Checklist", "Tasks  ⌘T", .tasks, active: session.route == .tasks)
            button("Chat", "Chat  ⌘J", .chat, active: session.route == .chat)
            button("Graph", "Graph", .graph, active: session.route == .graph)
            // Canvases in the row too (Mario 2026-12-20: "dovremmo aggiungere la pagina canvas").
            button("Layers", "Canvases", .canvases, active: isCanvas)
            if memoryKit { button("Notebook", "Memory", .memory, active: session.route == .memory) }
            Spacer()
        }
        .animation(MacTokens.snappy, value: session.route)
        // Memory shows only in a vault with a memory kit (Tauri's useMemoryKitActive).
        .task(id: store.vault.root) {
            let root = store.vault.root
            memoryKit = await Task.detached { MemoryWriter.load(root: root) != nil }.value
        }
    }

    private var isNote: Bool { if case .note = session.route { true } else { false } }
    private var isCanvas: Bool {
        switch session.route { case .canvases, .canvas: true; default: false }
    }

    private func button(_ icon: String, _ help: String, _ route: MacRoute, active: Bool) -> some View {
        Button { session.open(route) } label: {
            KoreIcon(name: icon)
                .foregroundStyle(active ? MacTokens.accent : MacTokens.textSecondary)
                .frame(width: 32, height: 32)
                .background {
                    if active { Circle().fill(MacTokens.surfaceActive).matchedGeometryEffect(id: "selection", in: selection) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.korePlain)
        .iconHelp(help)
        .routeMenu(route)
        .accessibilityIdentifier("sidebar.nav.\(icon)")
    }
}

/// A shelf: a muted label and its rows, folding on a click of the label.
struct Shelf<Content: View>: View {
    let title: String
    /// A `+` at the label's end, shown on hover (Types: New type).
    var add: (() -> Void)? = nil
    var addHelp = ""
    /// The shelf's filter (sidebar-disclosure.tsx): a magnifier on the
    /// header opens a field over the rows.
    var search: Binding<String>? = nil
    var searchLabel = ""
    @ViewBuilder var content: Content
    @AppStorage private var open: Bool
    @State private var hovering = false
    @State private var searching = false

    init(title: String, add: (() -> Void)? = nil, addHelp: String = "", search: Binding<String>? = nil, searchLabel: String = "", @ViewBuilder content: () -> Content) {
        self.title = title
        self.add = add
        self.addHelp = addHelp
        self.search = search
        self.searchLabel = searchLabel
        self.content = content()
        _open = AppStorage(wrappedValue: true, "kore.mac.shelf.\(title)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            // Tauri's shelf title (sidebar-disclosure.tsx): text-2xs medium,
            // tracking-wide, text-secondary, 16 pt above and nothing below.
            // The title folds the shelf; its buttons sit beside it, not
            // inside it, so each stays its own control (and its own AX element).
            HStack(spacing: MacTokens.space1) {
                Button { withAnimation(MacTokens.snappy) { open.toggle() } } label: {
                    HStack(spacing: MacTokens.space1) {
                        Text(title)
                            .font(MacTokens.font(MacTokens.text2xs, .medium))
                            .tracking(0.025 * MacTokens.text2xs)
                            .foregroundStyle(MacTokens.textSecondary)
                        KoreIcon(name: open ? "ChevronDown" : "ChevronRight", size: 12)
                            .foregroundStyle(MacTokens.textMuted)
                            .opacity(hovering || !open ? 1 : 0)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.korePlain)
                if search != nil, !searchShown {
                    Button {
                        withAnimation(MacTokens.snappy) { open = true; searching = true }
                    } label: {
                        KoreIcon(name: "Search", size: 14).foregroundStyle(MacTokens.textMuted)
                            .frame(width: 20, height: 20).contentShape(Rectangle())
                    }
                    .buttonStyle(.korePlain)
                    .iconHelp("Search \(title)")
                    .accessibilityLabel("Search \(title)")
                    .accessibilityIdentifier("shelf.search.\(title)")
                    // Faded, not removed: still reachable by keyboard and VoiceOver.
                    .opacity(hovering ? 1 : 0.001)
                }
                if let add {
                    Button(action: add) {
                        KoreIcon(name: "Plus", size: 14).foregroundStyle(MacTokens.textMuted)
                            .frame(width: 20, height: 20).contentShape(Rectangle())
                    }
                    .buttonStyle(.korePlain)
                    .iconHelp(addHelp)
                    .opacity(hovering ? 1 : 0.001)
                }
            }
            .padding(.horizontal, MacTokens.space2)
            .frame(height: 20)
            .padding(.top, MacTokens.space4)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            if open {
                if let search, searchShown { field(search) }
                content
            }
        }
    }

    private var searchShown: Bool { search != nil && (searching || !(search?.wrappedValue.isEmpty ?? true)) }

    /// Esc clears the field, then folds it; leaving it empty folds it.
    private func field(_ text: Binding<String>) -> some View {
        HStack(spacing: MacTokens.space1) {
            KoreIcon(name: "Search", size: 14).foregroundStyle(MacTokens.textMuted)
            KeyField(text: text, placeholder: searchLabel, size: MacTokens.textXs, weight: .regular, accessibilityLabel: searchLabel,
                     submit: {}, cancel: {
                         if text.wrappedValue.isEmpty { searching = false } else { text.wrappedValue = "" }
                     }, leave: { if text.wrappedValue.isEmpty { searching = false } })
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(height: 28)
        .background(Capsule().fill(MacTokens.surfaceHover))
        .padding(.horizontal, 2)
        .padding(.top, MacTokens.space2)
        .padding(.bottom, MacTokens.space1)
    }
}

/// One rounded sidebar row: icon, label, optional count.
struct SidebarRow: View {
    let icon: String
    var glyph: String? = nil
    let label: String
    var count: Int? = nil
    var depth: Int = 0
    var active = false
    let action: () -> Void
    @State private var hovering = false

    init(icon: String, glyph: String? = nil, label: String, count: Int? = nil, depth: Int = 0, active: Bool = false, action: @escaping () -> Void) {
        self.icon = icon
        self.glyph = glyph
        self.label = label
        self.count = count
        self.depth = depth
        self.active = active
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space2) {
                Group {
                    if let glyph { Text(glyph).font(.system(size: 13)) } else if !icon.isEmpty { KoreIcon(name: icon) } else { Color.clear }
                }
                .frame(width: MacTokens.sidebarIcon, height: MacTokens.sidebarIcon)
                .foregroundStyle(active ? MacTokens.text : MacTokens.textSecondary)
                Text(label)
                    .font(MacTokens.row)
                    .foregroundStyle(active ? MacTokens.text : MacTokens.text.opacity(0.85))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if let count {
                    Text("\(count)")
                        .font(MacTokens.font(MacTokens.text2xs))
                        .foregroundStyle(MacTokens.textMuted)
                        .monospacedDigit()
                }
            }
            .padding(.leading, MacTokens.space2 + CGFloat(depth) * MacTokens.space4)
            .padding(.trailing, MacTokens.space3)
            .frame(height: MacTokens.sidebarRow)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                .fill(active ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear)
                .toneFade(hovering).animation(MacTokens.snappy, value: active))
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
    }
}

/// The folder tree, built from the notes' folders (hidden and Kore folders out).
struct MacFolderTree: View {
    let parent: String
    let depth: Int
    let children: [String: [String]]
    /// Folders shown open whatever their stored state: a filter's matches' parents.
    var expand: Set<String> = []
    @Environment(MacSession.self) private var session

    var body: some View {
        ForEach(children[parent] ?? [], id: \.self) { folder in
            FolderBranch(folder: folder, depth: depth, children: children, expand: expand)
        }
    }

    /// filterFolderTree (folder-tree.ts): a folder whose name holds the query
    /// stays whole; a folder that only leads to matches keeps those branches
    /// and opens. Nil when nothing matches; an empty query keeps everything.
    static func filter(_ children: [String: [String]], _ query: String) -> (children: [String: [String]], expand: Set<String>)? {
        let needle = query.trimmingCharacters(in: .whitespaces)
        if needle.isEmpty { return (children, []) }
        var kept: [String: [String]] = [:]
        var expand = Set<String>()
        func keepWhole(_ folder: String) {
            guard let below = children[folder] else { return }
            kept[folder] = below
            below.forEach(keepWhole)
        }
        func prune(_ folder: String) -> Bool {
            let name = (folder as NSString).lastPathComponent
            if !folder.isEmpty, name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                keepWhole(folder)
                return true
            }
            let found = (children[folder] ?? []).filter(prune)
            guard !found.isEmpty else { return false }
            kept[folder] = found
            if !folder.isEmpty { expand.insert(folder) }
            return true
        }
        return prune("") ? (kept, expand) : nil
    }

    /// Every folder's direct subfolders, sorted, keyed by parent ("" = root).
    static func index(_ notes: [NoteSummary]) -> [String: [String]] {
        var all = Set<String>()
        for note in notes where !note.folder.isEmpty {
            var path = ""
            for part in note.folder.split(separator: "/") {
                if part.hasPrefix(".") { break }
                path = path.isEmpty ? String(part) : path + "/" + part
                all.insert(path)
            }
        }
        var map: [String: [String]] = [:]
        for folder in all {
            map[(folder as NSString).deletingLastPathComponent, default: []].append(folder)
        }
        for key in map.keys { map[key]?.sort { $0.localizedStandardCompare($1) == .orderedAscending } }
        return map
    }
}

private struct FolderBranch: View {
    let folder: String
    let depth: Int
    let children: [String: [String]]
    var expand: Set<String> = []
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @AppStorage private var stored: Bool

    init(folder: String, depth: Int, children: [String: [String]], expand: Set<String> = []) {
        self.folder = folder
        self.depth = depth
        self.children = children
        self.expand = expand
        _stored = AppStorage(wrappedValue: false, "kore.mac.folderOpen.\(folder)")
    }

    /// Open as the person left it, or because a filter's match is inside.
    private var open: Bool {
        get { stored || expand.contains(folder) }
        nonmutating set { stored = newValue }
    }

    var body: some View {
        let hasChildren = !(children[folder] ?? []).isEmpty
        SidebarRow(icon: open && hasChildren ? "FolderOpen" : "Folder", label: (folder as NSString).lastPathComponent,
                   depth: depth, active: session.route == .folder(folder)) {
            session.open(.folder(folder))
            if hasChildren { withAnimation(MacTokens.snappy) { open = true } }
        }
        .takesNotes(into: folder, radius: MacTokens.radiusMd)
        .accessibilityIdentifier("sidebar.folder.\(folder)")
        .contextMenu {
            Button("Open in New Tab") { session.newTab(.folder(folder)) }
            Button("Open to the Right") { session.openToTheRight(.folder(folder)) }
            if hasChildren { Button(open ? "Collapse" : "Expand") { open.toggle() } }
            Divider()
            Button("New Note") { if let note = store.newNote(in: folder) { session.go(.note(note.path)) } }
            Button("New Subfolder…") { FileActions.newSubfolder(in: folder, store: store, session: session) }
            let pin = VaultPin(kind: .folder, target: folder)
            Button(store.isPinned(folder: folder) ? "Unpin" : "Pin") { store.togglePin(pin) }
            if !FileActions.isProtected(folder, store: store) {
                Divider()
                Button("Rename…") { FileActions.renameFolder(folder, store: store, session: session) }
                MoveToMenu(current: (folder as NSString).deletingLastPathComponent, excluding: folder) { parent in
                    let name = (folder as NSString).lastPathComponent
                    FileActions.moveFolder(folder, to: parent.isEmpty ? name : parent + "/" + name, store: store, session: session)
                }
                Divider()
                Button("Move to Trash", role: .destructive) { FileActions.trashFolder(folder, store: store, session: session) }
            }
            RouteFileItems(route: .folder(folder))
        }
        if open && hasChildren {
            MacFolderTree(parent: folder, depth: depth + 1, children: children, expand: expand)
        }
    }
}

/// The Mac search pill (`ui/search-pill.tsx`): a round field that opens the
/// quick switcher, its shortcut on the right.
struct SearchPill: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: "Search", size: 14)
                Text("Search")
                    .font(MacTokens.row)
                    .lineLimit(1)
                    .fixedSize()
                // A narrow sidebar drops the shortcut before the word.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        Spacer(minLength: MacTokens.space2)
                        Text("⌘K")
                            .font(MacTokens.font(MacTokens.text2xs, .medium))
                            .foregroundStyle(MacTokens.textMuted)
                            .fixedSize()
                    }
                    Spacer(minLength: 0)
                }
            }
            .foregroundStyle(MacTokens.textSecondary)
            .padding(.horizontal, MacTokens.space3)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(Capsule().fill(MacGlass.on ? .clear : hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
            .koreGlass(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
        .help("Search  ⌘K")
    }
}

/// The vault at the sidebar's foot: the update card while a new version
/// waits or was just installed, then the vault's colour square and name (a
/// click switches vault) and Settings.
private struct VaultFooter: View {
    @Environment(MacSession.self) private var session
    @State private var hovering = false
    /// Bumped when the colour changes, so the square redraws.
    @State private var colorTick = 0

    var body: some View {
        VStack(spacing: MacTokens.space2) {
            UpdateCard()
            row
        }
        .animation(MacTokens.snappy, value: Updates.shared.phase)
    }

    private var row: some View {
        HStack(spacing: MacTokens.space2) {
            // graph-footer.tsx: the vault opens the switch menu.
            Menu {
                let current = session.store?.vault.root.standardizedFileURL.path
                ForEach(RecentVaults.all, id: \.path) { url in
                    Toggle(isOn: Binding(get: { url.path == current }, set: { _ in if url.path != current { session.open(url) } })) {
                        Label { Text(url.lastPathComponent) } icon: { Image(nsImage: VaultColor.of(url.path).menuImage) }
                    }
                }
                Divider()
                Button("Insights") { session.go(.insights) }
                Button("Activity") { session.go(.activity) }
                if let current {
                    Menu("Vault color") {
                        ForEach(VaultColor.allCases) { option in
                            Toggle(isOn: Binding(get: { VaultColor.of(current) == option }, set: { _ in
                                VaultColor.set(option, for: current)
                                colorTick += 1
                            })) {
                                Label { Text(option.label) } icon: { Image(nsImage: option.menuImage) }
                            }
                        }
                    }
                    Button("Reveal vault in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: current)])
                    }
                }
                Button("Open another vault…") { session.chooseVault() }
                Button("User settings") { session.showsSettings = true }
            } label: {
                HStack(spacing: MacTokens.space2) {
                    VaultSwatch(color: VaultColor.of(session.store?.vault.root.standardizedFileURL.path ?? ""))
                        .id(colorTick)
                    Text(session.vaultName)
                        .font(MacTokens.row)
                        .foregroundStyle(MacTokens.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, MacTokens.space2)
                .frame(height: MacTokens.rowSingle)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.korePlain)
            .menuIndicator(.hidden)
            .onHover { hovering = $0 }
            .help(session.store?.vault.root.path ?? "Switch vault")
            // Recently deleted sits beside Settings (Mario 2026-12-20: "mettiamo
            // come cestino lì in basso"), only with Kore Cloud on.
            SidebarTrashButton()
            StripButton(icon: "Settings", help: "Settings  ⌘,") { session.showsSettings = true }
        }
    }
}
