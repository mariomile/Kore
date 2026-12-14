import QuickLook
import SwiftUI

/// The Notes tab, vault v2 (bench/spec/vault-v2): a home with search, the
/// pinned folders, types and notes, and one row "All notes". All notes has
/// three views, Notes | Folders | Types, and one control row (list or cards,
/// sort, Filter). A folder opens its page; a folder that is a type's home
/// shows that type's notes, and "+" makes a new one there. A type opens the
/// list of its notes.
struct NoteListScreen: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Binding var path: NavigationPath
    /// The page this card was pushed for; nil for the tab's first screen.
    let entry: Place?

    /// The first screen's zoom namespace, so a row on a pushed card grows
    /// into its note as on the first screen.
    private let parentZoom: Namespace.ID?

    init(path: Binding<NavigationPath>, entry: Place? = nil, zoom: Namespace.ID? = nil) {
        _path = path
        self.entry = entry
        parentZoom = zoom
        if let entry {
            _home = State(initialValue: entry.home)
            _segment = State(initialValue: entry.segment)
            _folder = State(initialValue: entry.folder)
            _typeKey = State(initialValue: entry.typeKey)
            _tags = State(initialValue: entry.tags)
            _query = State(initialValue: entry.query)
        }
    }

    private var isRoot: Bool { entry == nil }
    private var zoomID: Namespace.ID { parentZoom ?? zoom }
    @AppStorage("kore.allNotes.layout") private var layout = Layout.list
    @AppStorage("kore.allNotes.sort") private var sort = Sort.updatedDesc
    @State private var query = ""
    /// The first read's count shows under a miss only while the keyboard hides its pill.
    @State private var keyboard = KeyboardWatch()
    /// The home is on screen (search, Pinned, All notes).
    @State private var home = true
    @State private var segment = Segment.notes
    /// The folder page on screen ("" is the vault's top); nil for none.
    @State private var folder: String?
    /// The type page on screen: a folded type key.
    @State private var typeKey: String?
    /// The type whose settings sheet is open.
    @State private var editingType: NoteType?
    /// A write from the page that failed, said at the bottom.
    @State private var writeFailure: String?
    /// Settings, Notes: the tab opens on the folders instead of the home.
    @AppStorage(AppTab.foldersKey) private var openOnFolders = false
    @State private var placed = false
    /// Lower-cased tags the notes must all carry.
    @State private var tags: [String] = []
    @State private var tagged: Set<String>?
    @State private var tagFacets: [TagCount] = []
    /// Notes and files, only notes, only files; nil is the screen's default.
    @State private var show: Show?
    /// A frontmatter key the notes must hold a value for.
    @State private var property: String?
    @State private var withProperty: Set<String>?
    @State private var updated: UpdatedRange?
    @State private var linkedTo: NoteSummary?
    @State private var linked: Set<String>?
    /// Linked by: the notes this one links to.
    @State private var linkedBy: NoteSummary?
    @State private var linkedFrom: Set<String>?
    @State private var files: [VaultFile] = []
    @State private var preview: URL?
    @State private var picking: Picking?
    @State private var filtering = false
    @State private var naming = false
    @State private var newFolder = ""
    @State private var sorting = false
    @State private var folderActions = false
    @State private var folderAction: FolderAction?
    @State private var renaming = false
    @State private var renamed = ""
    @State private var movingFolder = false
    @State private var trashing = false
    @State private var folderError: String?
    /// Folders open in the tree.
    @State private var expanded: Set<String> = []
    /// Folders whose subfolders' notes stay off their page, one per line
    /// (the default lists them, as Kore's folder page does).
    /// Folders whose page also lists their subfolders' notes (Kore's
    /// `folderPagesWithSubfolders`). The old opt-out key is ignored.
    @AppStorage("kore.folder.withSubfolders") private var withSubfolders = ""
    @State private var typeSearching = false
    @State private var typeQuery = ""
    @FocusState private var typeSearchFocused: Bool
    /// Notes close in meaning to the query that the words alone missed.
    @State private var related: [NoteSummary] = []
    @FocusState private var searchFocused: Bool
    @Namespace private var zoom

    enum Layout: String { case list, grid }
    enum Segment: String, CaseIterable { case notes, folders, types }
    /// What the list shows. A folder page picks notes, files or both; All
    /// notes has one Show pill (Kore #888): notes and files, notes, the notes
    /// with no type, one type's notes, or files.
    enum Show: Hashable {
        case both, notes, files, noType
        case type(String)
        /// Only files of one kind, no notes.
        case kind(FileKind)

        var withFiles: Bool {
            switch self {
            case .both, .files, .kind: true
            default: false
            }
        }
        /// Files only: the notes stay out of the list.
        var onlyFiles: Bool {
            switch self {
            case .files, .kind: true
            default: false
            }
        }
    }

    /// Core's file filters (FILE_KIND_FILTERS), over the vault's loose files.
    enum FileKind: String, CaseIterable, Hashable {
        case pdf, image, html, media, views, other

        var title: String {
            switch self {
            case .pdf: "PDFs"
            case .image: "Images"
            case .html: "HTML pages"
            case .media: "Audio and video"
            case .views: "Bases and canvases"
            case .other: "Other files"
            }
        }

        static let mediaExtensions: Set<String> = ["mp3", "m4a", "wav", "aac", "aiff", "flac", "ogg", "oga", "opus", "mp4", "mov", "m4v", "webm", "mkv"]

        init(_ file: VaultFile) {
            switch file.kind {
            case .pdf: self = .pdf
            case .image: self = .image
            case .web: self = .html
            case .canvas, .base: self = .views
            case .other: self = Self.mediaExtensions.contains((file.path as NSString).pathExtension.lowercased()) ? .media : .other
            }
        }
    }
    /// A page of the tab, pushed as its own card: All notes (with its
    /// search focused, or filtered by tags), a folder, a type.
    /// The page's name in a note's back history: its folder, its type, or Notes.
    private var pageTitle: String {
        if let folder { return (folder as NSString).lastPathComponent }
        if let typeKey, let type = store.types.first(where: { $0.tag == typeKey }) { return type.name }
        return "Notes"
    }

    struct Place: Hashable {
        var home = false
        var segment = Segment.notes
        var folder: String?
        var typeKey: String?
        var tags: [String] = []
        var query = ""
        var focusSearch = false
    }

    /// The sort sheet's field and direction, stored as Kore stores them.
    enum Sort: String {
        case updatedDesc = "updated-desc", updatedAsc = "updated-asc", openedDesc = "opened-desc", titleAsc = "title-asc", titleDesc = "title-desc"

        /// Last opened reads one way only: the notes opened least recently
        /// are what Last updated, oldest first, already finds.
        enum Field { case updated, opened, title }
        var field: Field {
            switch self {
            case .updatedDesc, .updatedAsc: .updated
            case .openedDesc: .opened
            case .titleAsc, .titleDesc: .title
            }
        }
        var ascending: Bool { self == .updatedAsc || self == .titleAsc }

        init(_ field: Field, ascending: Bool) {
            switch (field, ascending) {
            case (.updated, false): self = .updatedDesc
            case (.updated, true): self = .updatedAsc
            case (.opened, _): self = .openedDesc
            case (.title, true): self = .titleAsc
            case (.title, false): self = .titleDesc
            }
        }

        /// Spoken summary for the sort button.
        var summary: String {
            switch self {
            case .updatedDesc: "Last updated, newest first"
            case .updatedAsc: "Last updated, oldest first"
            case .openedDesc: "Last opened"
            case .titleAsc: "Title, A to Z"
            case .titleDesc: "Title, Z to A"
            }
        }
    }
    enum Picking: String, Identifiable { case tags, property, linkedTo, linkedBy, updated; var id: String { rawValue } }

    /// The Updated filter's range: a preset or a custom from and to, the last
    /// day counting whole.
    struct UpdatedRange: Equatable {
        let label: String
        let after: Date?
        let before: Date?

        static var presets: [UpdatedRange] {
            let calendar = Calendar.current, today = calendar.startOfDay(for: .now)
            func since(_ days: Int) -> Date { calendar.date(byAdding: .day, value: -days, to: today) ?? today }
            return [UpdatedRange(label: "Today", after: today, before: nil),
                    UpdatedRange(label: "Last 7 days", after: since(6), before: nil),
                    UpdatedRange(label: "Last 30 days", after: since(29), before: nil)]
        }

        init(label: String, after: Date?, before: Date?) {
            self.label = label
            self.after = after
            self.before = before
        }

        init?(from: Date?, to: Date?) {
            let calendar = Calendar.current
            func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }
            switch (from, to) {
            case let (from?, to?): label = "\(day(from)) – \(day(to))"
            case let (from?, nil): label = "Since \(day(from))"
            case let (nil, to?): label = "Until \(day(to))"
            default: return nil
            }
            after = from.map { calendar.startOfDay(for: $0) }
            before = to.flatMap { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0)) }
        }

        func contains(_ date: Date) -> Bool {
            (after.map { date >= $0 } ?? true) && (before.map { date < $0 } ?? true)
        }
    }

    var body: some View {
        let notes = shown
        let shownFiles = filesShown
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let typeKey {
                    typeScreen(typeKey)
                } else if home && folder == nil {
                    homeScreen(notes)
                } else if let folder {
                    folderScreen(folder, notes: notes, files: shownFiles)
                } else {
                    allNotesScreen(notes, files: shownFiles)
                }
            }
            .padding(.bottom, Tokens.space4)
            .animation(.snappy, value: layout)
            .animation(.snappy, value: folder)
            .animation(.snappy, value: segment)
            .animation(.snappy, value: home)
            .animation(.snappy, value: typeKey)
        }
        .scrollDismissesKeyboard(.immediately)
        .contentMargins(.bottom, KoreTabBar.clearance, for: .scrollContent)
        .hidesTabBarOnScroll()
        .background(Color(token: Tokens.surfaceApp))
        .pullToSearch()
        .overlay {
            if let empty = emptyState(notes, files: shownFiles) {
                empty.padding(.top, 120)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        // Unseen (the bar is hidden): names this page in a note's back history.
        .navigationTitle(pageTitle)
        .modifier(NotesDestinations(active: isRoot, path: $path, zoom: zoom))
        .quickLookPreview($preview)
        .onChange(of: SearchKey(query: query, chips: chipFilters)) { _, key in store.search(searchText(key.query), chips: key.chips) }
        .onAppear {
            guard !placed else { return }
            placed = true
            if isRoot, openOnFolders { home = false; segment = .folders }
            // All notes from the home's search field arrives with its search focused.
            if entry?.focusSearch == true {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { searchFocused = true }
            }
        }
        .onChange(of: openOnFolders) { _, on in
            guard isRoot else { return }
            withAnimation(.snappy) { goHome(); if on { home = false; segment = .folders } }
        }
        .task(id: SearchKey(query: query, chips: chipFilters)) {
            // Meaning is searched for plain words only: a query with operators,
            // exclusions or filters on asks for exact matches, and related
            // notes would bring back what it filtered out.
            let parsed = ParsedSearchQuery.parse(searchText(query))
            let q = parsed.text
            guard q.count >= 3, !parsed.filtered, chipFilters == SearchFilters() else { related = []; return }
            // Alongside the word search, not after it: the matches land first
            // and these join under them, without repeating one.
            let start = DispatchTime.now().uptimeNanoseconds
            let paths = await SemanticIndex.shared.search(q, limit: 12)
            Perf.shared.record("semantic_query", ms: Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            guard !Task.isCancelled else { return }
            let byPath = Dictionary(store.notes.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
            withAnimation(.snappy) { related = paths.compactMap { byPath[$0] } }
        }
        // "Search in Kore" from Siri or a Shortcut.
        .task(id: IntentInbox.shared.search) {
            guard isRoot, let words = IntentInbox.shared.search else { return }
            IntentInbox.shared.search = nil
            path = NavigationPath()
            path.append(Place(query: words))
        }
        .onReceive(NotificationCenter.default.publisher(for: .koreOpenTag)) { note in
            guard isRoot, let opened = note.object as? String else { return }
            openTag(opened)
        }
        // "Open all" on a note's type pill: that type's page.
        .onReceive(NotificationCenter.default.publisher(for: .koreOpenType)) { note in
            guard isRoot, let key = note.object as? String else { return }
            path = NavigationPath()
            path.append(Place(typeKey: key))
        }
        // The Notes tab tapped while on its root: back to the home.
        .onReceive(NotificationCenter.default.publisher(for: .koreNotesHome)) { _ in
            guard isRoot else { return }
            withAnimation(.snappy) { goHome() }
        }
        // A #tag tapped in a note: every note carrying it.
        .task(id: IntentInbox.shared.tag) {
            guard isRoot, let tapped = IntentInbox.shared.tag else { return }
            IntentInbox.shared.tag = nil
            query = ""
            openTag(tapped)
        }
        .task(id: tags) {
            guard !tags.isEmpty else { tagged = nil; return }
            var carrying: Set<String>?
            for tag in tags {
                let paths = Set(await store.notes(tagged: tag).map(\.path))
                carrying = carrying.map { $0.intersection(paths) } ?? paths
            }
            tagged = carrying
        }
        .task(id: property) {
            guard let property else { withProperty = nil; return }
            let vault = store.vault, paths = store.notes.map(\.path)
            withProperty = await Task.detached(priority: .userInitiated) { vault.paths(holding: property, among: paths) }.value
        }
        // Typing `#` offers the vault's tags, so they are read when it starts.
        .task(id: ParsedSearchQuery.pendingTag(in: query) != nil) {
            guard ParsedSearchQuery.pendingTag(in: query) != nil else { return }
            tagFacets = await store.tags() ?? []
        }
        .task(id: linkedTo?.path) { await loadLinked() }
        .task(id: linkedBy?.path) {
            guard let path = linkedBy?.path else { linkedFrom = nil; return }
            let vault = store.vault
            linkedFrom = await Task.detached(priority: .userInitiated) { vault.outgoingLinks(of: path) }.value
        }
        .task(id: FileReload(revision: store.revision, wanted: wantsFiles)) {
            guard wantsFiles else { return }
            let vault = store.vault
            files = await Task.detached(priority: .userInitiated) { vault.files() }.value
        }
        // Kore Cloud brought or removed attachments: the files list follows.
        .onReceive(NotificationCenter.default.publisher(for: .koreFilesChangedOnDisk)) { _ in
            guard wantsFiles else { return }
            let vault = store.vault
            Task { files = await Task.detached(priority: .userInitiated) { vault.files() }.value }
        }
        .sheet(item: $picking) { kind in
            switch kind {
            case .tags:
                TagPicker(selected: tags) { tag in
                    if let at = tags.firstIndex(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { tags.remove(at: at) } else { tags.append(tag) }
                }
            case .property:
                FilterPicker(title: "Property", icon: "Sliders", items: propertyKeys.map { .init(value: $0, count: 0) }, selected: property, allLabel: "Any property") { property = $0 }
            case .updated:
                UpdatedPicker(current: updated, count: { count(updatedIn: $0) }) { updated = $0 }
            case .linkedTo:
                NotePicker(title: "Linked to") { linkedTo = $0 }
            case .linkedBy:
                NotePicker(title: "Linked by") { linkedBy = $0 }
            }
        }
        .sheet(isPresented: $filtering) {
            NotesFilterSheet(show: Binding(get: { show ?? defaultShow }, set: { show = $0 == defaultShow ? nil : $0 }),
                             choices: showChoices,
                             tags: tags, property: property, linkedTo: linkedTo?.displayTitle, linkedBy: linkedBy?.displayTitle, updated: updated?.label,
                             pick: { kind in
                                 filtering = false
                                 DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { picking = kind }
                             },
                             clear: { kind in
                                 switch kind {
                                 case .tags: tags = []
                                 case .property: property = nil
                                 case .linkedTo: linkedTo = nil
                                 case .linkedBy: linkedBy = nil
                                 case .updated: updated = nil
                                 }
                             },
                             reset: { withAnimation(.snappy) { resetFilters() } })
        }
        .alert("New folder", isPresented: $naming) {
            TextField("Name", text: $newFolder)
            Button("Cancel", role: .cancel) {}
            Button("Create") { createFolder() }
        }
        .sheet(isPresented: $sorting) { SortSheet(sort: $sort) }
        .environment(\.writeFailed) { message in writeFailure = message }
        .overlay(alignment: .bottom) {
            if let writeFailure {
                GlassToast(text: writeFailure, icon: "AlertTriangle")
                    .padding(.bottom, 96)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: writeFailure) { try? await Task.sleep(for: .seconds(3)); self.writeFailure = nil }
            }
        }
        .animation(.snappy, value: writeFailure)
        .sheet(item: $editingType) { type in
            TypeEditorSheet(type: type, definition: store.vault.typeDefinition(type.tag)) {
                Task { await store.reloadTypes() }
            }
        }
        .sheet(isPresented: $folderActions, onDismiss: runFolderAction) {
            FolderActionsSheet(folder: folder ?? "", fixed: folder.map { $0.isEmpty || isProtected($0) } ?? true, pinned: folder.map(store.isPinned(folder:)) ?? false, includeSubfolders: includeSubfolders) { folderAction = $0 }
        }
        .sheet(isPresented: $movingFolder) {
            if let current = folder {
                FolderPicker(current: (current as NSString).deletingLastPathComponent, excluding: current) { parent in
                    let name = (current as NSString).lastPathComponent
                    relocate(current, to: parent.isEmpty ? name : parent + "/" + name)
                }
                .environment(store)
            }
        }
        .alert("Rename folder", isPresented: $renaming) {
            TextField("Name", text: $renamed)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                guard let current = folder else { return }
                let name = renamed.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
                let parent = (current as NSString).deletingLastPathComponent
                relocate(current, to: parent.isEmpty ? name : parent + "/" + name)
            }
        }
        .confirmationDialog("Move \((folder.map { ($0 as NSString).lastPathComponent }) ?? "folder") to Trash?", isPresented: $trashing, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) { trashFolder() }
        } message: {
            Text("The folder and its notes move to the vault's trash, where you can still find them.")
        }
        .alert("Couldn't change the folder", isPresented: Binding(get: { folderError != nil }, set: { if !$0 { folderError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(folderError ?? "")
        }
    }

    // MARK: Places

    /// Opens a page of the tab as a pushed card, with Back and swipe back.
    private func go(segment toSegment: Segment = .notes, folder toFolder: String? = nil, type toType: String? = nil) {
        path.append(Place(segment: toSegment, folder: toFolder, typeKey: toType))
    }

    private func back() {
        if isRoot {
            // The tab opened on the folders (Settings, Notes): Back is the home.
            withAnimation(.snappy) { goHome() }
        } else {
            dismiss()
        }
    }

    private func goHome() {
        home = true
        folder = nil
        typeKey = nil
        query = ""
    }

    private func openTag(_ tag: String) {
        path = NavigationPath()
        path.append(Place(tags: [tag]))
    }

    // MARK: Home

    @ViewBuilder private func homeScreen(_ notes: [NoteSummary]) -> some View {
        // As Tauri's: the search field leads, no large title above it. The
        // home has no results of its own: the field hands off to All notes,
        // which arrives with its search focused. One search, one list.
        Button { path.append(Place(focusSearch: true)) } label: {
            SearchPill(placeholder: "Search anything…", text: .constant(""), focused: $searchFocused)
                .allowsHitTesting(false)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .contentShape(Capsule())
        .accessibilityLabel("Search notes")
        .padding(.horizontal, Tokens.space4)
        .padding(.top, Tokens.space1)
        .padding(.bottom, Tokens.space4)
        NotesHomeList(open: openPin, allNotes: { go() }, canvases: { path.append(FileRoute.canvases) }, recentlyDeleted: { path.append(FileRoute.recentlyDeleted) }, openNote: { path.append($0) })
            .equatable()
    }

    private func openPin(_ pin: VaultPin) {
        switch pin.kind {
        case .folder: go(folder: pin.target)
        case .type: go(type: pin.target)
        }
    }

    // MARK: All notes

    @ViewBuilder private func allNotesScreen(_ notes: [NoteSummary], files: [VaultFile]) -> some View {
        // As Tauri's: back and the search share the top row, no large
        // title (VoiceOver still hears "All notes").
        HStack(spacing: Tokens.space2) {
            Button { back() } label: {
                KoreIcon(name: "ChevronLeft", size: 20)
                    .foregroundStyle(Color(token: Tokens.text))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color(token: Tokens.surfaceActive)))
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Back")
            SearchPill(placeholder: "Search anything…", text: $query, focused: $searchFocused)
        }
        .pushedBar()
        .padding(.bottom, Tokens.space3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("All notes")
        SegmentedPicker(selection: $segment)
            .padding(.horizontal, Tokens.space4)
            .padding(.bottom, Tokens.space3)
        switch segment {
        case .notes:
            controlRow
                .padding(.bottom, Tokens.space4)
            if let pending = ParsedSearchQuery.pendingTag(in: query) {
                tagSuggestions(for: pending).padding(.bottom, Tokens.space3)
            }
            if !(show ?? defaultShow).onlyFiles {
                noteList(notes)
                if !relatedShown.isEmpty { relatedList }
            }
            if !files.isEmpty { fileList(files) }
        case .folders:
            FolderTreeView(expanded: $expanded) { go(folder: $0) }
        case .types:
            TypesListView { go(type: $0) }
        }
    }

    /// List or cards, sort, and Filter (with how many filters are on).
    private var controlRow: some View {
        HStack(spacing: Tokens.space2) {
            layoutAndSort
            Spacer(minLength: 0)
            do {
                // No Show pill (Tauri has none): what the list shows is the
                // Filter sheet's first section.
                FilterChip(title: filterCount == 0 ? "Filter" : "Filter · \(filterCount)", icon: "Sym-filter", active: filterCount > 0, menu: false) {
                    filtering = true
                }
                .accessibilityLabel(filterCount == 0 ? "Filter" : "Filter, \(filterCount) on")
            }
        }
        .padding(.horizontal, Tokens.space4)
    }

    /// List or cards, then the sort (accented when not newest first).
    @ViewBuilder private var layoutAndSort: some View {
        LayoutToggle(layout: $layout)
        Button { sorting = true } label: {
            KoreIcon(name: "SortVertical", size: 20)
                .foregroundStyle(Color(token: sort == .updatedDesc ? Tokens.text : Tokens.accentSoftText))
                .frame(width: 48, height: 48)
                .background(Circle().fill(Color(token: sort == .updatedDesc ? Tokens.surfaceActive : Tokens.accentSoft)))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Sort")
        .accessibilityValue(sort.summary)
    }

    /// The Filter sheet's Show choices: a folder's notes, files or both;
    /// All notes adds No type and each type, with their counts.
    private var showChoices: [NotesFilterSheet.Choice] {
        if folder != nil {
            return [.init(value: .both, title: "Show notes and files"), .init(value: .notes, title: "Only notes"), .init(value: .files, title: "Only files")]
        }
        return [.init(value: .notes, title: "Notes"), .init(value: .both, title: "Notes and files"),
                .init(value: .noType, title: "No type", count: store.notes.filter { store.types(of: $0.path).isEmpty }.count)]
            + store.types.map { .init(value: .type($0.key), title: $0.name, count: store.notes(ofType: $0.key).count) }
            + [.init(value: .files, title: "Files")]
            + FileKind.allCases.compactMap { kind in
                let count = files.filter { FileKind($0) == kind }.count
                return count == 0 ? nil : .init(value: .kind(kind), title: kind.title, count: count)
            }
    }

    // MARK: Folder page

    @ViewBuilder private func folderScreen(_ current: String, notes: [NoteSummary], files: [VaultFile]) -> some View {
        // Tauri's folder page (mobile/screens/folder.tsx): back, the path
        // and its count, list or grid, •••. No search, sort or filter row;
        // the subfolders lead, A to Z, then the folder's own notes.
        topBar(back: true, title: folderTitle(current, count: notes.count)) {
            LayoutToggle(layout: $layout)
            pinMenu(VaultPin(kind: .folder, target: current), extra: true)
        }
        .padding(.bottom, Tokens.space3)
        subfolders(of: current)
        if !(show ?? defaultShow).onlyFiles {
            noteList(notes)
            if !relatedShown.isEmpty { relatedList }
        }
        if !files.isEmpty { fileList(files) }
    }

    /// The folder's place on one line, as Tauri's bar: the folders above it
    /// muted ("Active / "), its own name, then how many notes it holds.
    private func folderTitle(_ current: String, count: Int) -> some View {
        HStack(spacing: 6) {
            (Text(current.contains("/") ? (current as NSString).deletingLastPathComponent.replacingOccurrences(of: "/", with: " / ") + " / " : "")
                .foregroundStyle(Color(token: Tokens.textMuted))
             + Text(store.folderLabel(current)).foregroundStyle(Color(token: Tokens.text)).fontWeight(.semibold))
                .font(.inter(18))
                .lineLimit(1)
                .truncationMode(.head)
            Text("\(count)")
                .font(.inter(14))
                .monospacedDigit()
                .foregroundStyle(Color(token: Tokens.textMuted))
                .fixedSize()
        }
        .padding(.leading, Tokens.space1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Type page

    @ViewBuilder private func typeScreen(_ key: String) -> some View {
        if let type = store.type(key) {
            typeHeader(type)
            typeSearchField(type)
                .padding(.top, typeSearching ? Tokens.space2 : 0)
            TypeCollection(type: type, zoom: zoomID, query: typeQuery, open: { path.append($0) }, openFolder: { go(folder: $0) })
        } else {
            topBar(back: true) { EmptyView() }
            EmptyState(title: "No such type", icon: "Sym-widget", message: "Its definition note is gone.")
                .padding(.top, 80)
        }
    }

    /// The type page's bar, as Tauri's: Back, the type's icon, name and
    /// count, then Search and the type's settings.
    private func typeHeader(_ type: NoteType) -> some View {
        HStack(spacing: 0) {
            Button { back() } label: {
                KoreIcon(name: "ChevronLeft", size: 20)
                    .foregroundStyle(Color(token: Tokens.text))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color(token: Tokens.surfaceActive)))
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Back")
            HStack(spacing: 6) {
                if let glyph = type.glyph {
                    Text(glyph).font(.system(size: 16))
                } else {
                    KoreIcon(name: type.symbol ?? "Hash", size: 18).foregroundStyle(Color(token: Tokens.textMuted))
                }
                Text(type.name)
                    .font(.inter(18, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                Text("\(store.notes(ofType: type.key).count)")
                    .font(.inter(14))
                    .monospacedDigit()
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.leading, Tokens.space3)
            .padding(.trailing, Tokens.space1)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            typeSearchButton(type, ghost: true)
            typeSettingsMenu(type)
        }
        .pushedBar()
    }

    /// The type's gear: a new note of the type, its fields, its home folder,
    /// pin or unpin.
    private func typeSettingsMenu(_ type: NoteType) -> some View {
        let pin = VaultPin(kind: .type, target: type.key)
        let pinned = store.pins.contains { $0.id == pin.id }
        return Menu {
            Button {
                if let note = store.newNote(of: type, in: nil) {
                    Haptics.impact(.light)
                    path.append(note)
                }
            } label: { Label("New \(type.name)", image: "Plus") }
            Button {
                editingType = type
            } label: { Label("Edit \(type.name) type", image: "Sliders") }
            Button {
                if let definition = store.notes.first(where: { $0.path == type.path }) ?? store.vault.summary(of: type.path) { path.append(definition) }
            } label: { Label("Open its note", image: "Note") }
            if let home = type.homeFolder {
                Button { go(folder: home) } label: { Label("Open \((home as NSString).lastPathComponent)", image: "Folder") }
            }
            Button {
                Haptics.impact(.light)
                if pinned { store.unpin(pin.id) } else { store.pin(pin) }
            } label: { Label(pinned ? "Unpin" : "Pin to Notes", image: pinned ? "PinOff" : "Pin") }
        } label: {
            KoreIcon(name: "Settings", size: 22)
                .foregroundStyle(Color(token: Tokens.text))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .accessibilityLabel("\(type.name) settings")
    }

    /// The type page's search, first in the toolbar: it opens a field under
    /// the title that narrows the rows as you type (TypeSearch). On the type
    /// page it sits bare beside the gear, as Tauri's bar draws it.
    private func typeSearchButton(_ type: NoteType, ghost: Bool = false) -> some View {
        Button {
            withAnimation(.snappy) {
                typeSearching.toggle()
                if !typeSearching { typeQuery = "" }
            }
            typeSearchFocused = typeSearching
        } label: {
            KoreIcon(name: "Search", size: ghost ? 22 : 20)
                .foregroundStyle(Color(token: typeSearching ? Tokens.accentSoftText : Tokens.text))
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color(token: typeSearching ? Tokens.accentSoft : ghost ? .clear : Tokens.surfaceActive)))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Search \(type.name)")
    }

    @ViewBuilder private func typeSearchField(_ type: NoteType) -> some View {
        if typeSearching {
            SearchPill(placeholder: "Search \(type.name.lowercased())", text: $typeQuery, focused: $typeSearchFocused)
                .padding(.horizontal, Tokens.space4)
                .padding(.bottom, Tokens.space4)
                .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    /// The page's ••• menu: pin or unpin, and the folder's own actions.
    private func pinMenu(_ pin: VaultPin, extra: Bool) -> some View {
        let pinned = store.pins.contains { $0.id == pin.id }
        return Menu {
            Button {
                Haptics.impact(.light)
                if pinned { store.unpin(pin.id) } else { store.pin(pin) }
            } label: { Label(pinned ? "Unpin" : "Pin to Notes", image: pinned ? "PinOff" : "Pin") }
            if extra {
                Button { folderActions = true } label: { Label("Folder actions", image: "Folder") }
            }
        } label: {
            KoreIcon(name: "MoreHorizontal", size: 20)
                .foregroundStyle(Color(token: Tokens.text))
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color(token: Tokens.surfaceActive)))
        }
        .accessibilityLabel("More")
    }

    // MARK: Chrome

    /// Back on the left, the page's round buttons on the right.
    private func topBar<Trailing: View>(back showsBack: Bool, title: (some View)? = Optional<EmptyView>.none, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: Tokens.space2) {
            if showsBack {
                Button { back() } label: {
                    KoreIcon(name: "ChevronLeft", size: 20)
                        .foregroundStyle(Color(token: Tokens.text))
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Color(token: Tokens.surfaceActive)))
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Back")
            }
            if let title { title }
            Spacer(minLength: 0)
            trailing()
        }
        .pushedBar()
    }

    private func largeTitle(_ text: String) -> some View {
        Text(text)
            .font(.inter(32, .bold))
            .foregroundStyle(Color(token: Tokens.text))
            .padding(.horizontal, Tokens.space4)
            .padding(.top, Tokens.space2)
            .padding(.bottom, Tokens.space4)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Folder actions

    enum FolderAction { case newNote, newFolder, pin, rename, move, trash }

    /// The ••• sheet closed on a choice: act on it once the sheet is gone, so
    /// the alert or picker it opens is not lost under the dismissal.
    private func runFolderAction() {
        guard let action = folderAction, let current = folder else { return }
        folderAction = nil
        switch action {
        case .newNote:
            if let type = store.type(homedIn: current), let note = store.newNote(of: type, in: nil) { path.append(note) }
            else if let note = store.newNote(in: current) { path.append(note) }
        case .newFolder:
            newFolder = ""
            naming = true
        case .pin:
            Haptics.selection()
            store.togglePin(VaultPin(kind: .folder, target: current))
        case .rename:
            renamed = (current as NSString).lastPathComponent
            renaming = true
        case .move:
            movingFolder = true
        case .trash:
            trashing = true
        }
    }

    /// Kore's own folders (daily, templates, and since Tauri #984 the
    /// `assets` and `audio-memos` Kore files into) can't be renamed, moved or
    /// trashed.
    private func isProtected(_ folder: String) -> Bool {
        let structural = [store.daily.folder, "weekly", "notes", "tags", "templates", "assets", "audio-memos"].filter { !$0.isEmpty }.map { $0.lowercased() }
        let name = folder.lowercased()
        return structural.contains { $0 == name || $0.hasPrefix(name + "/") }
    }

    private func relocate(_ current: String, to destination: String) {
        Task {
            do {
                try await store.moveFolder(current, to: destination)
                // The folder keeps its subfolders setting under its new name.
                let included = includeSubfolders.wrappedValue
                includeSubfolders.wrappedValue = true
                withAnimation(.snappy) { folder = destination }
                includeSubfolders.wrappedValue = included
            } catch {
                folderError = error.localizedDescription
            }
        }
    }

    private func trashFolder() {
        guard let current = folder else { return }
        Task {
            do {
                try await store.trashFolder(current)
                back()
            } catch {
                folderError = error.localizedDescription
            }
        }
    }

    /// Whether the folder page also lists the notes of its subfolders. Off
    /// unless turned on for that folder: a folder shows its subfolders as
    /// cards and its own notes, and a subfolder's notes appear once it is
    /// opened. Remembered per folder.
    private var includeSubfolders: Binding<Bool> {
        Binding(
            get: { withSubfolders.split(separator: "\n").contains { String($0) == folder } },
            set: { include in
                var included = Set(withSubfolders.split(separator: "\n").map(String.init))
                if let folder { if include { included.insert(folder) } else { included.remove(folder) } }
                withSubfolders = included.sorted().joined(separator: "\n")
            }
        )
    }

    private func tagSuggestions(for pending: ParsedSearchQuery.PendingTag) -> some View {
        let needle = pending.partial.lowercased()
        let matching = tagFacets.filter { needle.isEmpty || $0.tag.lowercased().contains(needle) }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Tokens.space2) {
                if matching.isEmpty {
                    Text("No matching tags")
                        .font(.inter(14))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(minHeight: 44)
                } else {
                    ForEach(matching) { facet in
                        Button {
                            withAnimation(.snappy) {
                                if !tags.contains(where: { $0.caseInsensitiveCompare(facet.tag) == .orderedSame }) { tags.append(facet.tag) }
                                query = pending.rest
                                if home { home = false; segment = .notes }
                            }
                        } label: {
                            HStack(spacing: Tokens.space1) {
                                Text("#" + facet.tag).font(.inter(15, .medium))
                                Text("\(facet.count)").font(.inter(13)).opacity(0.6).monospacedDigit()
                            }
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                            .padding(.horizontal, Tokens.space4)
                            .frame(height: 44)
                            .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
            }
            .padding(.horizontal, Tokens.space4)
        }
        .accessibilityLabel("Matching tags")
    }

    // MARK: Sections

    @ViewBuilder private func noteList(_ notes: [NoteSummary]) -> some View {
        if layout == .grid {
            // Two columns of cards, each as tall as its note (Kore's masonry),
            // dealt row by row so the order still reads left to right.
            HStack(alignment: .top, spacing: Tokens.space3) {
                ForEach(0..<2, id: \.self) { column in
                    LazyVStack(spacing: Tokens.space3) {
                        ForEach(Array(notes.enumerated()).filter { $0.offset % 2 == column }.map(\.element)) { note in
                            NoteRowButton(note: note, zoom: zoomID, open: { path.append($0) }) { NoteCard(note: note, type: store.types(of: note.path).first) }
                                .edgeFade()
                        }
                    }
                }
            }
            .padding(.horizontal, Tokens.screenMargin)
        } else {
            // Two notes with one name read the same: their folder tells them apart.
            let hints = NoteNaming.folderHints(notes.map { ($0.path, $0.displayTitle) })
            LazyVStack(spacing: 0) {
                ForEach(notes) { note in
                    NoteRowButton(note: note, zoom: zoomID, open: { path.append($0) }, swipe: true) { NoteRow(note: note, highlight: query, type: store.types(of: note.path).first, folderHint: hints[note.path]) }
                        .edgeFade()
                }
            }
            .padding(.horizontal, Tokens.screenMargin)
        }
    }

    /// Close in meaning and not already among the matches, whichever of the
    /// two searches answered first.
    private var relatedShown: [NoteSummary] {
        guard !related.isEmpty else { return [] }
        let found = Set((store.searchResults ?? []).map(\.path))
        return Array(related.filter { !found.contains($0.path) }.prefix(6))
    }

    /// "Related by meaning": what search by meaning adds under the matches.
    private var relatedList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Tokens.space1) {
                KoreIcon(name: "Sparkles", size: 14)
                Text("Related by meaning")
            }
            .font(.inter(13, .semibold))
            .foregroundStyle(Color(token: Tokens.textMuted))
            .padding(.horizontal, Tokens.sectionInset)
            .padding(.top, Tokens.space5)
            .padding(.bottom, Tokens.space2)
            LazyVStack(spacing: 0) {
                ForEach(relatedShown) { note in
                    NoteRowButton(note: note, zoom: zoomID, open: { path.append($0) }) { NoteRow(note: note, highlight: "") }
                        .edgeFade()
                }
            }
            .padding(.horizontal, Tokens.screenMargin)
        }
        .transition(.opacity)
    }

    /// The folder page's subfolders, A to Z: in the grid, folder cards
    /// with their newest notes peeking out (Tauri #938); in the list, rows
    /// as the Files app's (mobile/folder-row.tsx): a tile, the name over
    /// what it holds, a chevron.
    @ViewBuilder private func subfolders(of current: String) -> some View {
        let children = FolderPeek.children(of: current, notes: store.notes, fileFolders: files.map(\.folder))
        if layout == .grid, !children.isEmpty {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Tokens.space3), GridItem(.flexible(), spacing: Tokens.space3)], spacing: Tokens.space3) {
                ForEach(children, id: \.path) { card in
                    FolderCard(folder: card) { go(folder: card.path) }
                        .contextMenu { FolderPinMenu(path: card.path) }
                }
            }
            .padding(.horizontal, Tokens.screenMargin)
            .padding(.bottom, Tokens.space3)
        } else if !children.isEmpty {
            VStack(spacing: 0) {
                ForEach(children, id: \.path) { child in
                    Button { go(folder: child.path) } label: {
                        HStack(spacing: Tokens.space3) {
                            KoreIcon(name: store.folderIcon(child.path), size: 18)
                                .foregroundStyle(Color(token: Tokens.textMuted))
                                .frame(width: 36, height: 36)
                                .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                            VStack(alignment: .leading, spacing: 0) {
                                Text((child.path as NSString).lastPathComponent)
                                    .font(.inter(16))
                                    .foregroundStyle(Color(token: Tokens.text))
                                    .lineLimit(1)
                                Text(child.countLabel)
                                    .font(.inter(13))
                                    .foregroundStyle(Color(token: Tokens.textMuted))
                                    .monospacedDigit()
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                        .padding(.horizontal, Tokens.space2)
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\((child.path as NSString).lastPathComponent), \(child.countLabel)")
                    .accessibilityAddTraits(.isButton)
                    .contextMenu { FolderPinMenu(path: child.path) }
                }
            }
            .padding(.horizontal, Tokens.space2)
            .padding(.bottom, Tokens.space3)
        }
    }

    /// Files that are not notes, opened in Quick Look.
    private func fileList(_ shown: [VaultFile]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: shown.count == 1 ? "1 file" : "\(shown.count) files")
                .padding(.horizontal, Tokens.sectionInset)
                .padding(.top, Tokens.space5)
                .padding(.bottom, Tokens.space2)
            LazyVStack(spacing: 0) {
                ForEach(shown) { file in
                    Button {
                        if file.kind == .canvas || file.kind == .base { path.append(FileRoute.of(file.path)) } else { preview = store.vault.url(for: file.path) }
                    } label: {
                        HStack(spacing: Tokens.iconGap) {
                            KoreIcon(name: file.kind.icon, size: 20)
                                .foregroundStyle(Color(token: Tokens.textSecondary))
                                .frame(width: Tokens.iconColumn, height: Tokens.iconColumn)
                                .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.name).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                                Text([file.folder.isEmpty ? nil : file.folder, file.bytes.formatted(.byteCount(style: .file))].compactMap { $0 }.joined(separator: " · "))
                                    .font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                            }
                            Spacer(minLength: Tokens.space2)
                            Text(file.modified.koreShort).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)).monospacedDigit()
                        }
                        .padding(.horizontal, Tokens.cardPadding)
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .padding(.horizontal, Tokens.screenMargin)
        }
    }

    // MARK: Data

    private var searching: Bool { !searchText(query).trimmingCharacters(in: .whitespaces).isEmpty }

    /// A folder page lists its files with its notes; All notes, only notes.
    private var defaultShow: Show { folder == nil ? .notes : .both }

    private var wantsFiles: Bool { folder != nil || (!home && typeKey == nil && segment == .notes && (show ?? defaultShow).withFiles) }

    /// The Filter chip's count. On All notes the Show pill is its own control.
    private var filterCount: Int {
        [show != nil, !tags.isEmpty, property != nil, linkedTo != nil, linkedBy != nil, updated != nil].filter { $0 }.count
    }

    private func resetFilters() {
        show = nil
        tags = []
        property = nil
        updated = nil
        linkedTo = nil
        linkedBy = nil
    }

    /// Every field a type declares, then any other key the notes use, for the Property filter.
    private var propertyKeys: [String] {
        var keys: [String] = []
        for property in store.types.flatMap(\.properties) where !keys.contains(property.key) { keys.append(property.key) }
        return keys
    }

    /// The query the index sees: a `#tag` still being typed is held out.
    private func searchText(_ query: String) -> String {
        ParsedSearchQuery.pendingTag(in: query)?.rest ?? query
    }

    private var shown: [NoteSummary] {
        var notes = searching ? (store.searchResults ?? []) : store.notes
        // A folder page lists its own notes, and its subfolders' only when
        // its settings say so; search looks through the folder and below.
        if let folder {
            let below = searching || (!folder.isEmpty && includeSubfolders.wrappedValue)
            notes = notes.filter { below ? folder.isEmpty || $0.folder == folder || $0.folder.hasPrefix(folder + "/") : $0.folder == folder }
        }
        switch show {
        case .noType: notes = notes.filter { store.types(of: $0.path).isEmpty }
        case .type(let key): notes = notes.filter { store.noteTags[$0.path]?.contains(key) == true }
        default: break
        }
        if let tagged { notes = notes.filter { tagged.contains($0.path) } }
        if let withProperty { notes = notes.filter { withProperty.contains($0.path) } }
        if let linked { notes = notes.filter { linked.contains($0.path) } }
        if let linkedFrom { notes = notes.filter { linkedFrom.contains($0.path) } }
        if let updated { notes = notes.filter { updated.contains($0.modified) } }
        // Search keeps the index's ranking; the list follows the sort, pinned notes on top.
        if !searching {
            switch sort.field {
            case .updated:
                if sort.ascending { notes.sort { $0.modified < $1.modified } }
            case .opened:
                notes = sort.ordered(notes, opened: store.opens)
            case .title:
                notes.sort { sort.ascending ? titleOrder($0, $1) : titleOrder($1, $0) }
            }
            notes = notes.filter(\.pinned) + notes.filter { !$0.pinned }
        }
        return notes
    }

    /// The filters that have an index counterpart, folded into the typed query
    /// so a search never filters only the first hundred hits. "Linked to"
    /// stays in memory: it names a note, not a title the index can resolve.
    private var chipFilters: SearchFilters {
        SearchFilters(tags: tags, updatedAfter: updated?.after, updatedBefore: updated?.before)
    }

    private func titleOrder(_ a: NoteSummary, _ b: NoteSummary) -> Bool {
        a.displayTitle.localizedStandardCompare(b.displayTitle) == .orderedAscending
    }

    /// Files for the Show filter, or the folder page's own files.
    private var filesShown: [VaultFile] {
        guard !home || folder != nil, typeKey == nil, (show ?? defaultShow).withFiles else { return [] }
        let typed = query.trimmingCharacters(in: .whitespaces)
        let kind: FileKind? = if case .kind(let picked) = show ?? defaultShow { picked } else { nil }
        return files.filter { file in
            (folder.map { file.folder == $0 } ?? true)
                && (kind.map { FileKind(file) == $0 } ?? true)
                && (typed.isEmpty || file.name.localizedStandardContains(typed))
                && (updated.map { $0.contains(file.modified) } ?? true)
        }
        .sorted { first, second in
            switch sort.field {
            case .updated: sort.ascending ? first.modified < second.modified : first.modified > second.modified
            case .opened: (store.opens[first.path] ?? .distantPast, first.modified) > (store.opens[second.path] ?? .distantPast, second.modified)
            case .title: sort.ascending ? first.name.localizedStandardCompare(second.name) == .orderedAscending : second.name.localizedStandardCompare(first.name) == .orderedAscending
            }
        }
    }

    private func count(updatedIn range: UpdatedRange) -> Int {
        store.notes.filter { range.contains($0.modified) }.count
    }

    /// The folders right under `current`, each with its notes below it
    /// counted; one holding only attachments shows at zero (Tauri #984).
    private func childFolders(of current: String) -> [(path: String, count: Int)] {
        var counts: [String: Int] = [:]
        let prefix = current.isEmpty ? "" : current + "/"
        let child = { (folder: String) -> String in
            let rest = folder.dropFirst(prefix.count)
            return prefix + (rest.split(separator: "/").first.map(String.init) ?? String(rest))
        }
        for note in store.notes where !note.folder.isEmpty && note.folder.hasPrefix(prefix) && note.folder != current {
            counts[child(note.folder), default: 0] += 1
        }
        for file in files where !file.folder.isEmpty && file.folder.hasPrefix(prefix) && file.folder != current {
            let folder = child(file.folder)
            if counts[folder] == nil { counts[folder] = 0 }
        }
        return counts.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { ($0, counts[$0] ?? 0) }
    }

    private func loadLinked() async {
        guard let linkedTo else { linked = nil; return }
        linked = Set(await store.backlinks(to: linkedTo).map(\.note.path))
    }

    private func createFolder() {
        guard let parent = folder ?? Optional(""), let made = try? store.vault.createFolder(newFolder, in: parent) else { return }
        go(folder: made)
    }

    private func emptyState(_ notes: [NoteSummary], files: [VaultFile]) -> EmptyState? {
        if store.loadFailed {
            return EmptyState(title: "Couldn't load your notes", icon: "SearchOff", message: "Check that the vault folder is still there.",
                              action: ("Try again", { Task { await store.load() } }))
        }
        let typed = query.trimmingCharacters(in: .whitespaces)
        // While a first read runs, a miss only means "not read yet" (Tauri #975).
        let reading = store.firstReadShown
        guard store.loaded || (reading != nil && !typed.isEmpty), typeKey == nil, !(home && folder == nil && !searching), segment == .notes || folder != nil else { return nil }
        if let folder, store.type(homedIn: folder) != nil { return nil }
        guard notes.isEmpty || (show ?? defaultShow).onlyFiles, files.isEmpty else { return nil }
        if !typed.isEmpty {
            // No word matches, but notes close in meaning: those show instead.
            guard store.searchResults != nil, relatedShown.isEmpty else { return nil }
            return EmptyState(title: reading == nil ? "No matches" : "No matches yet", icon: "SearchOff",
                              message: "Nothing in your vault matches “\(typed)”" + (reading == nil ? "." : " yet.")
                                  + (reading.map { keyboard.visible ? "\n" + $0.label : "" } ?? ""))
        }
        if (show ?? defaultShow).onlyFiles {
            return EmptyState(title: "No files", icon: "Paperclip", message: "Files you add to the vault show here.")
        }
        if let folder {
            guard childFolders(of: folder).isEmpty else { return nil }
            return EmptyState(title: "Empty folder", icon: "Folder", message: "Tap ••• to write a note here.")
        }
        if filterCount > 0 {
            return EmptyState(title: "No notes here", icon: "Notes", message: "No note matches these filters.")
        }
        return EmptyState(title: "No notes yet", icon: "Notes", message: "Tap + to write your first one.")
    }
}

private struct SearchKey: Equatable { let query: String; let chips: SearchFilters }
private struct FileReload: Equatable { let revision: Int; let wanted: Bool }

/// Kore's search field (mobile/search-input.tsx): a white pill with the
/// search glyph and a clear button once there is text.
struct SearchPill: View {
    let placeholder: String
    @Binding var text: String
    var focused: FocusState<Bool>.Binding? = nil
    @FocusState private var ownFocus: Bool

    var body: some View {
        HStack(spacing: Tokens.space2) {
            KoreIcon(name: "Search", size: 18)
                .foregroundStyle(Color(token: Tokens.textMuted))
            TextField(placeholder, text: $text)
                .font(.inter(16))
                .foregroundStyle(Color(token: Tokens.text))
                .focused(focused ?? $ownFocus)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    KoreIcon(name: "Close", size: 16)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(width: 32, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, Tokens.space4)
        .padding(.trailing, Tokens.space2)
        .frame(height: 48)
        .background(Capsule().fill(Color(token: Tokens.surface)))
        .contentShape(Capsule())
        .onTapGesture { if let focused { focused.wrappedValue = true } else { ownFocus = true } }
    }
}

/// Kore's list/cards switch (mobile/layout-toggle.tsx): two round buttons on
/// a tone track, the chosen one on the page surface.
struct LayoutToggle: View {
    @Binding var layout: NoteListScreen.Layout
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            option(.list, icon: "List", label: "List")
            option(.grid, icon: "LayoutGrid", label: "Cards")
        }
        .padding(2)
        .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
        .koreFeedback(.selection, trigger: layout)
    }

    private func option(_ value: NoteListScreen.Layout, icon: String, label: String) -> some View {
        Button {
            withAnimation(.snappy) { layout = value }
        } label: {
            KoreIcon(name: icon, size: 20)
                .foregroundStyle(Color(token: layout == value ? Tokens.text : Tokens.textSecondary))
                .frame(width: 44, height: 44)
                .background {
                    if layout == value {
                        Circle()
                            .fill(Color(token: Tokens.surface))
                            .matchedGeometryEffect(id: "thumb", in: thumb)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(layout == value ? .isSelected : [])
    }
}

/// A filter pill under the search field. Active is the accent's soft tone.
struct FilterChip: View {
    let title: String
    let icon: String
    let active: Bool
    let menu: Bool
    /// How many items the chip stands for, shown after the title.
    var count: Int? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            FilterChipLabel(title: title, icon: icon, active: active, menu: menu, count: count)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// The pill itself, for a chip that opens a Menu instead of acting.
struct FilterChipLabel: View {
    let title: String
    let icon: String
    let active: Bool
    let menu: Bool
    var count: Int? = nil

    var body: some View {
        HStack(spacing: Tokens.space1 + 2) {
            KoreIcon(name: icon, size: 18)
            Text(title)
                .font(.inter(15, .medium))
                .lineLimit(1)
            if let count {
                Text("\(count)")
                    .font(.inter(13))
                    .monospacedDigit()
                    .foregroundStyle(Color(token: Tokens.textMuted))
            }
            if menu {
                KoreIcon(name: "ChevronDown", size: 14)
                    .opacity(0.7)
            }
        }
        .foregroundStyle(Color(token: active ? Tokens.accentSoftText : Tokens.textSecondary))
        .padding(.horizontal, Tokens.space4)
        .frame(height: 44)
        .background {
            Capsule().fill(Color(token: active ? Tokens.accentSoft : Tokens.surfaceApp))
            Capsule().strokeBorder(Color(token: active ? .clear : Tokens.rule), lineWidth: 1)
        }
        .contentShape(Capsule())
    }
}

/// A Kore list row: the title with the day on the right, one line of the note
/// under it (mobile/note-row-list.tsx).
struct NoteRow: View {
    let note: NoteSummary
    /// The search query: its words are marked in the title and the preview,
    /// as Kore's search results mark them.
    var highlight = ""
    /// The note's type, shown as its pill.
    var type: NoteType? = nil
    /// The note's folder, shown only when another row shares its name (#872).
    var folderHint: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                Text(marked(note.displayTitle))
                    .font(.inter(16, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                if let folderHint {
                    // Never squeezed out by a long title, never longer than ~112 pt (Kore's max-w-28).
                    Text(folderHint.count > 18 ? folderHint.prefix(17) + "…" : folderHint)
                        .font(.inter(12))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityLabel("in \(folderHint)")
                }
                if note.pinned {
                    KoreIcon(name: "Pin", size: 14)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                }
                Spacer(minLength: Tokens.space2)
                if let type { TypePill(type: type, compact: true) }
                Text(note.modified.koreShort)
                    .font(.inter(13))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .monospacedDigit()
            }
            if !note.preview.isEmpty {
                if highlight.isEmpty {
                    MetaLine(line: note.preview)
                        .lineLimit(1)
                } else {
                    Text(marked(note.preview))
                        .font(.inter(14))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Tokens.rowMinHeight, alignment: .leading)
        .padding(.horizontal, Tokens.cardPadding)
        .padding(.vertical, Tokens.space3)
        .contentShape(Rectangle())
    }

    private func marked(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        for word in highlight.split(separator: " ") where word.count > 1 {
            var from = out.startIndex
            while from < out.endIndex,
                  let range = out[from...].range(of: String(word), options: [.caseInsensitive, .diacriticInsensitive]) {
                out[range].backgroundColor = Color(token: Tokens.accentSoft)
                out[range].foregroundColor = Color(token: Tokens.text)
                from = range.upperBound
            }
        }
        return out
    }
}

/// A Kore card (mobile/note-card-grid.tsx): the title, the note's opening
/// lines, the day at the foot, on a rounded page.
/// Picks one value to filter by (a folder), with how many notes each holds.
struct FilterPicker: View {
    struct Item: Identifiable, Hashable { let value: String; let count: Int; var id: String { value } }

    let title: String
    let icon: String
    let items: [Item]
    let selected: String?
    /// With several values chosen at once: they are all checked, a tap
    /// toggles one and the sheet stays open.
    var several: [String]? = nil
    /// The row that clears the filter.
    var allLabel = "All notes"
    /// Offers "Create #query" when nothing matches it exactly (Add tag).
    var create: ((String) -> Void)? = nil
    let pick: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""
    @FocusState private var searching: Bool

    var body: some View {
        NavigationStack {
            let shown = items.filter { filter.isEmpty || $0.value.localizedStandardContains(filter) }
            List {
                if selected != nil, several == nil {
                    row(label: allLabel, icon: "Notes", count: nil, chosen: false) { choose(nil) }
                }
                ForEach(shown) { item in
                    row(label: item.value, icon: icon, count: item.count, chosen: several.map { $0.contains { $0.caseInsensitiveCompare(item.value) == .orderedSame } } ?? (item.value == selected)) { choose(item.value) }
                }
                if let create, let fresh = freshValue {
                    row(label: "Create #\(fresh)", icon: "Plus", count: nil, chosen: false, accent: true) {
                        create(fresh)
                        dismiss()
                    }
                }
            }
            .koreList()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .always), prompt: create == nil ? "Find" : "Search or create tag")
            .searchFocused($searching)
            // Add tag is for typing: the field takes the keyboard at once.
            .onAppear { if create != nil { searching = true } }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// The typed value as a new tag, when no item is it already.
    private var freshValue: String? {
        let value = filter.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).replacingOccurrences(of: " ", with: "-")
        guard !value.isEmpty, !items.contains(where: { $0.value.caseInsensitiveCompare(value) == .orderedSame }) else { return nil }
        return value
    }

    private func choose(_ value: String?) {
        pick(value)
        if several == nil { dismiss() }
    }

    private func row(label: String, icon: String, count: Int?, chosen: Bool, accent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: icon, size: 20)
                    .foregroundStyle(Color(token: chosen || accent ? Tokens.accent : Tokens.textSecondary))
                Text(label)
                    .font(.inter(16, .medium))
                    .foregroundStyle(Color(token: accent ? Tokens.accent : Tokens.text))
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: Tokens.space2)
                if let count {
                    Text("\(count)")
                        .font(.inter(14, .medium))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .monospacedDigit()
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowSeparator(.hidden)
        .listRowBackground(Color(token: chosen ? Tokens.accentSoft : Tokens.surface))
    }
}

/// The Tags chip's picker: every tag, most used first.
struct TagPicker: View {
    /// The tags chosen so far; a tap toggles one.
    let selected: [String]
    let toggle: (String) -> Void
    @Environment(VaultStore.self) private var store
    @State private var tags: [TagCount]?

    var body: some View {
        FilterPicker(title: "Tags", icon: "Hash", items: (tags ?? []).map { .init(value: $0.tag, count: $0.count) }, selected: nil, several: selected) { if let tag = $0 { toggle(tag) } }
            .overlay {
                if tags == nil { ProgressView() }
                else if tags?.isEmpty == true { EmptyState(title: "No tags yet", icon: "Hash", message: "Add #tags to your notes to filter by them.") }
            }
            .task { tags = await store.tags() ?? [] }
    }
}

/// The note's "Add tag": every tag it does not carry yet, or a new one.
/// The tag goes to the note's frontmatter `tags:`, as Tauri's tag drawer.
struct AddTagSheet: View {
    let carried: [String]
    let choose: (String) -> Void
    @Environment(VaultStore.self) private var store
    @State private var tags: [TagCount]?

    var body: some View {
        let offered = (tags ?? []).filter { tag in !carried.contains { $0.caseInsensitiveCompare(tag.tag) == .orderedSame } }
        FilterPicker(title: "Add tag", icon: "Hash", items: offered.map { .init(value: $0.tag, count: $0.count) }, selected: nil, create: add) { value in
            if let value { add(value) }
        }
        .task { tags = await store.tags() ?? [] }
    }

    private func add(_ tag: String) {
        store.rememberTag(tag)
        choose(tag)
    }
}

/// A list section's title: Kore's small semibold muted label, not the
/// system's uppercase caption.
struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.inter(13, .semibold))
            .foregroundStyle(Color(token: Tokens.textMuted))
            .textCase(nil)
            .contentTransition(.opacity)
    }
}

/// Pressed is a step in the surface ramp (house rule: state as tone), in a
/// rounded row shape, not the system's grey slab.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous)
                    .fill(Color(token: configuration.isPressed ? Tokens.surfaceActive : .clear))
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension Date {
    /// How Kore's lists show a day: the time today ("10:49am"), "Yesterday",
    /// the weekday this week ("Sat"), then the date ("12 Nov", with the year
    /// when it is not this one).
    var koreShort: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) {
            return formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute()).lowercased().replacingOccurrences(of: " ", with: "")
        }
        if calendar.isDateInYesterday(self) { return "Yesterday" }
        if let days = calendar.dateComponents([.day], from: self, to: .now).day, days < 7 {
            return formatted(.dateTime.weekday(.abbreviated))
        }
        if calendar.isDate(self, equalTo: .now, toGranularity: .year) {
            return formatted(.dateTime.day().month(.abbreviated))
        }
        return formatted(.dateTime.day().month(.abbreviated).year())
    }
}

/// The Notes tab's pushed cards: a note, and All notes, a folder or a type,
/// each its own card with Back and swipe back. Declared once, on the tab's
/// first screen.
private struct NotesDestinations: ViewModifier {
    let active: Bool
    @Binding var path: NavigationPath
    let zoom: Namespace.ID

    func body(content: Content) -> some View {
        if active {
            content
                .navigationDestination(for: NoteSummary.self) { note in
                    // A new note replacing the open one (New Note shortcut) must get a
                    // fresh editor, not the old one's text under a new path.
                    NoteDestination(note: note)
                        .id(note.path)
                        // iOS 18+ zoom: the row grows into the page and shrinks back on swipe.
                        .navigationTransition(.zoom(sourceID: note.id, in: zoom))
                }
                .navigationDestination(for: NoteListScreen.Place.self) { place in
                    NoteListScreen(path: $path, entry: place, zoom: zoom)
                }
        } else {
            content
        }
    }
}

extension View {
    /// The bar of a pushed list page (All notes, a folder, a type): Back and
    /// the trailing round buttons on the same line and gutter as the system
    /// bar of a note or Settings, so they never move between them (Tauri #976).
    func pushedBar() -> some View {
        // A taller neighbour (the 48 pt search pill) centres on the same line.
        frame(height: 44)
            .padding(.horizontal, Tokens.space4)
    }
}
