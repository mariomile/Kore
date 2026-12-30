import QuickLook
import SwiftUI

/// The Notes tab, vault v2 (bench/spec/vault-v2): a home of cards
/// (NotesHomeList), and All notes behind it. All notes has
/// three views, Notes | Folders | Types, and one sheet, View, for list or
/// cards, the sort and the filters. A folder opens its page; a folder that is a type's home
/// shows that type's notes, and its button makes a new one there. A type opens the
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
            _home = State(initialValue: false)
            _folder = State(initialValue: entry.folder)
            _typeKey = State(initialValue: entry.typeKey)
            _tags = State(initialValue: entry.tags)
            _pageTag = State(initialValue: entry.tags.count == 1 ? entry.tags.first : nil)
            _query = State(initialValue: entry.query)
        }
    }

    private var isRoot: Bool { entry == nil }
    private var zoomID: Namespace.ID { parentZoom ?? zoom }
    @AppStorage("kore.allNotes.layout") private var layout = Layout.list
    @AppStorage("kore.allNotes.sort") private var sort = Sort.updatedDesc
    @State private var query = ""
    @State private var shownOnce = Once<ShownKey, [NoteSummary]>()
    @State private var filesOnce = Once<FilesKey, [VaultFile]>()
    @State private var cardsOnce = Once<CardsKey, [CardItem]>()
    @State private var groupsOnce = Once<GroupsKey, [DayGroup<CardItem>]>()
    @State private var kindsOnce = Once<[VaultFile], [FileKind: Int]>()
    @State private var hintsOnce = Once<[NoteSummary], [String: String]>()
    @State private var peeksOnce = Once<PeeksKey, [FolderPeek]>()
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
    /// The type asked about before it is removed.
    @State private var removing: TypeRemoval?
    /// The type this page was on until it was removed.
    @State private var goneType: String?
    /// Settings, Notes: the tab opens on the folders instead of the home.
    @AppStorage(AppTab.foldersKey) private var openOnFolders = false
    @State private var placed = false
    /// Lower-cased tags the notes must all carry.
    @State private var tags: [String] = []
    /// The tag this page was opened for: its title, not one of its filters.
    @State private var pageTag: String?
    @State private var tagged: Set<String>?
    @State private var tagFacets: [TagCount] = []
    /// Notes and files, only notes, only files; nil is the screen's default.
    @State private var show: Show?
    /// The type the notes must be of; empty asks for the notes with none.
    @State private var ofType: String?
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
    /// What was asked of one of them, from its menu.
    @State private var fileChange: FileChange?
    @State private var preview: URL?
    @State private var picking: Picking?
    /// The View sheet: list or cards, the sort, the filters.
    @State private var viewing = false
    @State private var naming: NameAsk?
    @State private var folderActions = false
    @State private var folderAction: FolderAction?
    @State private var movingFolder = false
    @State private var trashing: TrashAsk?
    /// Folders open in the tree.
    @State private var expanded: Set<String> = []
    @State private var expandedTags: Set<String> = []
    /// Folders whose page also lists their subfolders' notes (Kore's
    /// `folderPagesWithSubfolders`). The old opt-out key is ignored.
    @AppStorage(SubfolderPages.key) private var withSubfolders = ""
    @State private var typeSearching = false
    @State private var typeQuery = ""
    /// The view of the type on screen: a new note takes what it asks for.
    @State private var shownView: SavedView?
    @FocusState private var typeSearchFocused: Bool
    /// The last answer to the search field; nil until the first one.
    @State private var found: FoundNotes?
    /// Notes close in meaning to the query that the words alone missed.
    @State private var related: [NoteSummary] = []
    @FocusState private var searchFocused: Bool
    @Namespace private var zoom

    enum Layout: String { case list, grid }
    enum Segment: String, CaseIterable { case notes, folders, types }
    /// What the list shows: a folder page its notes and files; All notes
    /// what its View sheet says, notes unless told otherwise.
    enum Show: Hashable {
        case both, notes, files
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
    /// The page's name in a note's back history: its folder, its type, or Notes.
    private var pageTitle: String {
        if let folder { return (folder as NSString).lastPathComponent }
        if let typeKey, let type = store.types.first(where: { $0.tag == typeKey }) { return type.name }
        return "Notes"
    }

    struct Place: Hashable {
        var folder: String?
        var typeKey: String?
        /// The type's view to open on; its first with nil.
        var typeView: String?
        var tags: [String] = []
        var query = ""
        /// Sets an opening asked for from elsewhere apart from the same page
        /// already there, which may stand on another view.
        var request: UUID?

        /// The timer its opening runs under (SpeedAction).
        var timer: String {
            if !tags.isEmpty { return "action.open.tag" }
            if typeKey != nil { return "action.open.type" }
            return folder != nil ? "action.open.folder" : "action.open.allNotes"
        }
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

        /// What the View sheet's row says.
        var summary: String {
            switch self {
            case .updatedDesc: "Last updated"
            case .updatedAsc: "Oldest first"
            case .openedDesc: "Last opened"
            case .titleAsc: "Title"
            case .titleDesc: "Title, Z to A"
            }
        }
    }
    enum Picking: String, Identifiable { case type, tags, property, linkedTo, linkedBy, updated; var id: String { rawValue } }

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
        PageScroll {
            VStack(alignment: .leading, spacing: 0) {
                if let typeKey {
                    typeScreen(typeKey)
                } else if home && folder == nil {
                    homeScreen
                } else if let folder {
                    folderScreen(folder, notes: notes, files: shownFiles)
                } else {
                    allNotesScreen(notes, files: shownFiles)
                }
            }
            .padding(.bottom, Tokens.space4)
            .animation(.koreSnappy, value: layout)
            .animation(.koreSnappy, value: folder)
            .animation(.koreSnappy, value: segment)
            .animation(.koreSnappy, value: home)
            .animation(.koreSnappy, value: typeKey)
        }
        .scrollDismissesKeyboard(.immediately)
        .contentMargins(.bottom, KoreTabBar.clearance, for: .scrollContent)
        .hidesTabBarOnScroll()
        .background(Color(token: Tokens.surfaceApp))
        .pullToSearch()
        .shows(place)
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
        .changesFiles($fileChange)
        // A new keystroke stops the query in flight inside SQLite, so queries
        // never queue up. Asked again once the first read ends: until then it
        // finds what is read so far.
        .task(id: Asked(words: searched, chips: chipFilters, isReading: !store.loaded)) {
            store.cancelSearch()
            let words = searched
            guard !words.isEmpty else { found = nil; return }
            Perf.shared.begin("search")
            await store.lookup(words, chips: chipFilters) { notes in
                found = FoundNotes(words: words, notes: notes)
                Perf.shared.end("search")
            }
        }
        .onAppear {
            guard !placed else { return }
            placed = true
            if isRoot, openOnFolders { home = false; segment = .folders }
        }
        .onChange(of: openOnFolders) { _, on in
            guard isRoot else { return }
            withAnimation(.koreSnappy) { goHome(); if on { home = false; segment = .folders } }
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
            withAnimation(.koreSnappy) { related = paths.compactMap { store.note(at: $0) } }
        }
        // "Search in Kore" from Siri or a Shortcut.
        .task(id: IntentInbox.shared.search) {
            guard isRoot, let words = IntentInbox.shared.search else { return }
            IntentInbox.shared.search = nil
            path = NavigationPath()
            go(Place(query: words))
        }
        // The Notes tab tapped while on its root: back to the home.
        .onReceive(NotificationCenter.default.publisher(for: .koreNotesHome)) { _ in
            guard isRoot else { return }
            withAnimation(.koreSnappy) { goHome() }
        }
        .onReceive(NotificationCenter.default.publisher(for: TouchProbe.ask)) { _ in if isRoot { create() } }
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
            tagFacets = await store.tags()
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
        .sheet(isPresented: $viewing) {
            NotesViewSheet(layout: $layout, sort: $sort, show: Binding(get: { show ?? defaultShow }, set: { show = $0 == defaultShow ? nil : $0 }),
                           choices: showChoices, value: filterValue, pick: { picking = $0 }, filtered: filterCount > 0,
                           reset: { withAnimation(.koreSnappy) { resetFilters() } })
                // Over the sheet, so a pick comes back to it.
                .sheet(item: $picking, content: picker)
        }
        .asksName($naming)
        .asksTrash($trashing)
        .removesType($removing)
        .onChange(of: store.types.map(\.key)) { _, types in withAnimation(.koreSnappy) { follow(types) } }
        .environment(\.writeFailed) { message in Operations.shared.fail(message) }
        .sheet(item: $editingType) { type in
            TypeSettingsSheet(tag: type.tag, saved: {
                Task { await store.reloadTypes() }
            }, showNotes: { tag in
                // Already on the type's page: its notes are what shows behind the sheet.
                if typeKey != tag { go(type: tag) }
            }, renamed: { to in
                // As Tauri's onRenamed: the renamed tag's page, here when this is a tag page.
                let key = NoteType.fold(to)
                if typeKey == nil, pageTag != nil {
                    pageTag = key
                    tags = [key]
                } else {
                    openTag(key)
                }
            })
        }
        .sheet(isPresented: $folderActions, onDismiss: runFolderAction) {
            FolderActionsSheet(folder: folder ?? "", fixed: folder.map { $0.isEmpty || store.isProtected(folder: $0) } ?? true, pinned: folder.map(store.isPinned(folder:)) ?? false, includeSubfolders: includeSubfolders) { folderAction = $0 }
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
    }

    @ViewBuilder private func picker(_ kind: Picking) -> some View {
        switch kind {
        case .type:
            FilterPicker(title: "Type", icon: "Sym-widget", items: typeItems, selected: ofType, allLabel: "Any type") { ofType = $0 }
        case .tags:
            TagPicker(selected: tags) { tag in
                if let at = tags.firstIndex(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { tags.remove(at: at) } else { tags.append(tag) }
            }
        case .property:
            FilterPicker(title: "Property", icon: "Sliders", items: propertyKeys.map { .init(value: $0) }, selected: property, allLabel: "Any property") { property = $0 }
        case .updated:
            UpdatedPicker(current: updated, count: { count(updatedIn: $0) }) { updated = $0 }
        case .linkedTo:
            NotePicker(title: "Linked to", clear: linkedTo.map { _ in { linkedTo = nil } }) { linkedTo = $0 }
        case .linkedBy:
            NotePicker(title: "Linked by", clear: linkedBy.map { _ in { linkedBy = nil } }) { linkedBy = $0 }
        }
    }

    // MARK: Places

    /// Opens a page of the tab as a pushed card, with Back and swipe back.
    private func go(_ place: Place) {
        PerfBench.untilNextFrame(place.timer)
        path.append(place)
    }

    private func go(folder toFolder: String? = nil, type toType: String? = nil) {
        go(Place(folder: toFolder, typeKey: toType))
    }

    private func go(_ route: FileRoute) {
        PerfBench.untilNextFrame("action.open.file")
        path.append(route)
    }

    private func back() {
        if isRoot {
            // The tab opened on the folders (Settings, Notes): Back is the home.
            withAnimation(.koreSnappy) { goHome() }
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
        go(Place(tags: [tag]))
    }

    // MARK: Home

    private var homeScreen: some View {
        NotesHomeList(zoom: zoomID, open: openPin, allNotes: { go() }, page: openPage, openNote: openRow, newNote: { create() }, removeType: askToRemove)
            .equatable()
    }

    private func openPage(_ page: NotesHomeList.Page) {
        switch page {
        case .canvases: go(FileRoute.canvases)
        case .livePages: go(FileRoute.livePages)
        case .memory: go(FileRoute.memory)
        case .activity: go(FileRoute.activity)
        case .recentlyDeleted: go(FileRoute.recentlyDeleted)
        case .settings:
            PerfBench.untilNextFrame("action.settingsOpen")
            path.append(SettingsRoute())
        }
    }

    /// A new note where this page is, opened over it.
    private func create(values: [String: FrontmatterValue] = [:]) {
        Haptics.impact(.light)
        TouchProbe.note("new note, open \(path.count)")
        let draft = store.newDraft(at: place, values: values)
        if TouchProbe.cure == 2 { Task { @MainActor in path.append(draft) } } else { path.append(draft) }
        TouchProbe.note("new note asked, open \(path.count)")
        TouchProbe.watch()
    }

    /// The folder or the type this page is of.
    private var place: TabFront.Shown? { folder.map(TabFront.Shown.folder) ?? typeKey.map(TabFront.Shown.type) }

    /// The page's own way to write, last in its bar.
    private func newNoteButton(in name: String, create: @escaping () -> Void) -> some View {
        KoreIconButton(icon: "NotePlus", label: "New note in \(name)", action: create)
    }

    private func openPin(_ pin: VaultPin) {
        switch pin.kind {
        case .folder: go(folder: pin.target)
        case .type: go(type: pin.target)
        case .page: go(FileRoute.page(pin.target))
        }
    }

    // MARK: All notes

    @ViewBuilder private func allNotesScreen(_ notes: [NoteSummary], files: [VaultFile]) -> some View {
        // Collection page: glass back, a left-aligned one-line title with its
        // count in meta, then the search, the views and the controls.
        HStack(spacing: Tokens.space3) {
            KoreIconButton(icon: "ChevronLeft", label: "Back") { back() }
            HStack(spacing: Tokens.space2) {
                // A tag page wears the tag, as Tauri's MobileTypePage: its
                // icon, its display name and the notes shown.
                if let tag = soleTag {
                    let type = store.type(NoteType.fold(tag))
                    if let glyph = type?.glyph {
                        Text(glyph).font(.kore(.control))
                    } else {
                        KoreIcon(name: type?.symbol ?? "Hash", size: 18).foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                }
                Text(soleTag.map(Self.tagDisplayName) ?? "All notes")
                    .font(.kore(.headline))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                    .accessibilityIdentifier("all-notes-title")
                Text((soleTag == nil && !narrowed ? store.notes.count : notes.count + files.count).formatted())
                    .font(.kore(.meta))
                    .monospacedDigit()
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .fixedSize()
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let tag = soleTag { tagSettingsButton(tag) }
        }
        .pushedBar()
        .padding(.bottom, Tokens.space3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(soleTag.map(Self.tagDisplayName) ?? "All notes")
        HStack(spacing: Tokens.space2) {
            SearchPill(placeholder: SearchPill.anything, text: $query, focused: $searchFocused)
            if segment == .notes {
                KoreIconButton(icon: "Sliders", label: "View and filters", lit: filterCount > 0) { viewing = true }
                    .accessibilityValue(filterCount == 0 ? "" : "\(filterCount) on")
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, Tokens.screenMargin)
        .padding(.bottom, Tokens.space3)
        SegmentedPicker(selection: $segment)
            .padding(.horizontal, Tokens.space4)
            .padding(.bottom, Tokens.space3)
        switch segment {
        case .notes:
            if filterCount > 0 { chosenFilters }
            if let pending = ParsedSearchQuery.pendingTag(in: query) {
                tagSuggestions(for: pending).padding(.bottom, Tokens.space3)
            }
            LivePageRows(pages: foundPages) { go(FileRoute.page($0)) }
            if !foundViews.isEmpty {
                ViewHitCard(hits: foundViews) { go(Place(typeKey: $0.type.key, typeView: $0.view.id)) }
                    .padding(.bottom, Tokens.space4)
            }
            items(notes, files)
        case .folders:
            FolderTreeView(expanded: $expanded) { go(folder: $0) }
        case .types:
            TypesListView(expandedTags: $expandedTags) { go(type: $0) } openTag: { go(Place(tags: [$0])) } remove: { askToRemove($0) }
        }
    }

    /// The tag a tag page is about, as long as it still lists that tag.
    private var soleTag: String? { pageTag.flatMap { tags.contains($0) ? $0 : nil } }

    /// core tagDisplayName: no `#`, the first letter capitalised.
    static func tagDisplayName(_ tag: String) -> String {
        let trimmed = TagRename.normalize(tag)
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    /// A tag page's gear, as Tauri's on every tag page: the tag's type
    /// settings, which for a tag with no definition yet create it on Save.
    private func tagSettingsButton(_ tag: String) -> some View {
        let key = NoteType.fold(tag)
        let type = store.type(key) ?? NoteType(tag: key, key: key, icon: nil, folder: nil, summary: nil, properties: [], path: "tags/" + key + ".md")
        return Button { editingType = type } label: { glassLabel("Settings") }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("#\(key) settings")
            .accessibilityIdentifier("tag-settings")
    }

    /// The filters on, said over the notes: a tap takes one off.
    private var chosenFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Tokens.space2) {
                if narrows, let showTitle { chosen(showTitle) { show = nil } }
                if let type = filterValue(.type) { chosen(type) { ofType = nil } }
                ForEach(tags.filter { $0 != soleTag }, id: \.self) { tag in chosen("#" + tag) { tags.removeAll { $0 == tag } } }
                if let property { chosen(property) { self.property = nil } }
                if let linkedTo { chosen("Linked to " + linkedTo.displayTitle) { self.linkedTo = nil } }
                if let linkedBy { chosen("Linked by " + linkedBy.displayTitle) { self.linkedBy = nil } }
                if let updated { chosen(updated.label) { self.updated = nil } }
            }
            .padding(.horizontal, Tokens.screenMargin)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .padding(.bottom, Tokens.space3)
    }

    private func chosen(_ title: String, remove: @escaping () -> Void) -> some View {
        KoreRemovableChip(title: title) { withAnimation(.koreSnappy, remove) }
    }

    /// What the View sheet can show: notes, files with them, files alone, or
    /// one kind of file the vault holds.
    private var showChoices: [NotesViewSheet.Choice] {
        let kinds = kindsOnce(files) { Dictionary(files.map { (FileKind($0), 1) }, uniquingKeysWith: +) }
        return [.init(value: .notes, title: "Notes"), .init(value: .both, title: "Notes and files"), .init(value: .files, title: "Files")]
            + FileKind.allCases.compactMap { kind in
                kinds[kind].map { .init(value: .kind(kind), title: kind.title, count: $0) }
            }
    }

    private var showTitle: String? { showChoices.first { $0.value == show }?.title }

    private var typeItems: [FilterPicker.Item] {
        store.types.map { .init(value: $0.key, count: store.noteCount(ofType: $0.key), title: $0.name, icon: $0.symbol, glyph: $0.glyph) }
            + [.init(value: "", count: store.noteCount(ofType: ""), title: "No type", icon: "Note")]
    }

    /// What a filter is set to, nil for any.
    private func filterValue(_ kind: Picking) -> String? {
        switch kind {
        case .type: ofType.map { $0.isEmpty ? "No type" : store.type($0)?.name ?? $0 }
        case .tags: tags.isEmpty ? nil : tags.map { "#" + $0 }.joined(separator: ", ")
        case .property: property
        case .linkedTo: linkedTo?.displayTitle
        case .linkedBy: linkedBy?.displayTitle
        case .updated: updated?.label
        }
    }

    // MARK: Folder page

    @ViewBuilder private func folderScreen(_ current: String, notes: [NoteSummary], files: [VaultFile]) -> some View {
        // Tauri's folder page (mobile/screens/folder.tsx): back, the path
        // and its count, list or grid, •••. No search, sort or filter row;
        // the subfolders lead, A to Z, then the folder's own notes.
        topBar(title: folderTitle(current, count: notes.count)) {
            pinMenu(VaultPin(kind: .folder, target: current))
            newNoteButton(in: store.folderLabel(current)) { create() }
        }
        .padding(.bottom, Tokens.space3)
        HStack {
            LayoutToggle(layout: $layout)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Tokens.screenMargin)
        .padding(.bottom, Tokens.space3)
        subfolders(of: current)
        items(notes, files)
    }

    /// The folder's place on one line, as Tauri's bar: the folders above it
    /// muted ("Active / "), its own name, then how many notes it holds.
    private func folderTitle(_ current: String, count: Int) -> some View {
        HStack(spacing: Tokens.space2) {
            (Text(current.contains("/") ? (current as NSString).deletingLastPathComponent.replacingOccurrences(of: "/", with: " / ") + " / " : "")
                .font(.kore(.headline, .regular))
                .foregroundStyle(Color(token: Tokens.textMuted))
             + Text(store.folderLabel(current)).font(.kore(.headline)).foregroundStyle(Color(token: Tokens.text)))
                .lineLimit(1)
                .truncationMode(.head)
            Text("\(count)")
                .font(.kore(.meta))
                .monospacedDigit()
                .foregroundStyle(Color(token: Tokens.textMuted))
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Type page

    @ViewBuilder private func typeScreen(_ key: String) -> some View {
        if let type = store.type(key) {
            typeHeader(type)
            typeSearchField(type)
                .padding(.top, typeSearching ? Tokens.space2 : 0)
            TypeCollection(type: type, zoom: zoomID, query: typeQuery, opening: entry?.typeView, open: openRow, openFolder: { go(folder: $0) }) { shownView = $0 }
        } else {
            topBar { EmptyView() }
            EmptyState(title: "No such type", icon: "Sym-widget", message: "Its definition note is gone.")
                .padding(.top, 80)
        }
    }

    /// The type page's bar, as Tauri's: Back, the type's icon, name and
    /// count, then Search and the type's settings.
    private func typeHeader(_ type: NoteType) -> some View {
        HStack(spacing: Tokens.space3) {
            KoreIconButton(icon: "ChevronLeft", label: "Back") { back() }
            HStack(spacing: Tokens.space2) {
                if let glyph = type.glyph {
                    Text(glyph).font(.kore(.control))
                } else {
                    KoreIcon(name: type.symbol ?? "Hash", size: 18).foregroundStyle(Color(token: Tokens.textSecondary))
                }
                Text(type.name)
                    .font(.kore(.headline))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                Text("\(store.notes(ofType: type.key).count)")
                    .font(.kore(.meta))
                    .monospacedDigit()
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            typeSearchButton(type)
            typeSettingsMenu(type)
            newNoteButton(in: type.name) { createTyped(type) }
        }
        .pushedBar()
    }

    /// The type's gear: its note, its home folder, a new note of the type,
    /// pin or unpin, its fields.
    private func typeSettingsMenu(_ type: NoteType) -> some View {
        let pin = VaultPin(kind: .type, target: type.key)
        let pinned = store.pins.contains { $0.id == pin.id }
        return Menu {
            Button {
                if let definition = store.note(at: type.path) ?? store.vault.summary(of: type.path) {
                    Perf.shared.begin("note_open")
                    path.append(definition)
                }
            } label: { MenuLabel("Open its note", icon: "Note") }
            if let home = type.homeFolder {
                Button { go(folder: home) } label: { MenuLabel("Open \((home as NSString).lastPathComponent)", icon: "Folder") }
            }
            Button { createTyped(type) } label: { MenuLabel("New \(type.name)", icon: "Plus") }
            PinMenuButton(pinned: pinned) {
                Haptics.impact(.light)
                store.togglePin(pin)
            }
            Button {
                editingType = type
            } label: { MenuLabel("Edit \(type.name) type", icon: "Sliders") }
            RemoveTypeButton { askToRemove(type) }
        } label: {
            glassLabel("MoreHorizontal")
        }
        .accessibilityLabel("\(type.name) settings")
    }

    /// A new note of the type, with what the view on screen asks for.
    private func createTyped(_ type: NoteType) {
        create(values: shownView.map { TypeLens.starting($0, type.properties) } ?? [:])
    }

    private func askToRemove(_ type: NoteType) { removing = store.removal(of: type) }

    /// The page of a type that is gone becomes its tag's, however it went;
    /// once the type is back (Undo) so is its page.
    private func follow(_ types: [String]) {
        if let key = typeKey, !types.contains(key) {
            typeSearching = false
            typeQuery = ""
            typeKey = nil
            goneType = key
            tags = [key]
            pageTag = key
            // Known already: the page never shows every note while it reads.
            tagged = Set(store.notes(ofType: key, ownOnly: true).map(\.path))
        } else if let key = goneType, types.contains(key) {
            goneType = nil
            guard pageTag == key else { return }
            tags = []
            pageTag = nil
            typeKey = key
        }
    }

    /// The type page's search, first in the toolbar: it opens a field under
    /// the title that narrows the rows as you type (TypeSearch). On the type
    /// page it sits bare beside the gear, as Tauri's bar draws it.
    private func typeSearchButton(_ type: NoteType) -> some View {
        Button {
            withAnimation(.koreSnappy) {
                typeSearching.toggle()
                if !typeSearching { typeQuery = "" }
            }
            typeSearchFocused = typeSearching
        } label: {
            KoreIcon(name: "Search", size: 20)
                .foregroundStyle(Color(token: typeSearching ? Tokens.accentSoftText : Tokens.text))
                .frame(width: KoreLayout.target, height: KoreLayout.target)
                .glassEffect(typeSearching ? .regular.tint(Color(token: Tokens.accentSoft)).interactive() : .regular.interactive(), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Search \(type.name)")
    }

    @ViewBuilder private func typeSearchField(_ type: NoteType) -> some View {
        if typeSearching {
            SearchPill(placeholder: "Search \(type.name.lowercased())", text: $typeQuery, focused: $typeSearchFocused)
                .padding(.horizontal, Tokens.space4)
                .padding(.bottom, Tokens.space4)
                .transition(ReduceMotion.isOn ? .opacity : .opacity.combined(with: .move(edge: .top)))
        }
    }

    /// The page's ••• menu: pin or unpin, and the folder's own actions.
    private func pinMenu(_ pin: VaultPin) -> some View {
        let pinned = store.pins.contains { $0.id == pin.id }
        return Menu {
            PinMenuButton(pinned: pinned) {
                Haptics.impact(.light)
                store.togglePin(pin)
            }
            Button { folderActions = true } label: { MenuLabel("Folder actions…", icon: "Folder") }
        } label: {
            glassLabel("MoreHorizontal")
        }
        .accessibilityLabel("More")
    }

    // MARK: Chrome

    /// A round glass button's face, for a Menu label (the header's floating layer).
    private func glassLabel(_ icon: String) -> some View {
        KoreIcon(name: icon, size: 20)
            .foregroundStyle(Color(token: Tokens.text))
            .frame(width: KoreLayout.target, height: KoreLayout.target)
            .glassEffect(.regular.interactive(), in: Circle())
            .contentShape(Circle())
    }

    /// Glass back on the left, the title, the page's round buttons on the right.
    private func topBar<Trailing: View>(title: (some View)? = Optional<EmptyView>.none, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: Tokens.space3) {
            KoreIconButton(icon: "ChevronLeft", label: "Back") { back() }
            if let title { title }
            Spacer(minLength: 0)
            trailing()
        }
        .pushedBar()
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
            create()
        case .newFolder:
            naming = NameAsk(title: current.isEmpty ? "New folder" : "New subfolder", save: createFolder)
        case .pin:
            Haptics.selection()
            store.togglePin(VaultPin(kind: .folder, target: current))
        case .rename:
            naming = NameAsk(title: "Rename folder", name: (current as NSString).lastPathComponent) { rename(current, to: $0) }
        case .move:
            movingFolder = true
        case .trash:
            trashing = TrashAsk(name: (current as NSString).lastPathComponent, isFolder: true, confirm: trashFolder)
        }
    }

    private func relocate(_ current: String, to destination: String) {
        Task {
            do {
                try await store.moveFolder(current, to: destination)
                withAnimation(.koreSnappy) { folder = destination }
            } catch {
                Operations.shared.fail("Moving folder", error.localizedDescription)
            }
        }
    }

    private func rename(_ current: String, to typed: String) {
        let name = typed.replacingOccurrences(of: "/", with: "-")
        let parent = (current as NSString).deletingLastPathComponent
        relocate(current, to: parent.isEmpty ? name : parent + "/" + name)
    }

    private func trashFolder() {
        guard let current = folder else { return }
        Task {
            do {
                try await store.trashFolder(current)
                back()
            } catch {
                Operations.shared.fail("Moving to Trash", error.localizedDescription)
            }
        }
    }

    /// Whether the folder page also lists the notes of its subfolders. Off,
    /// a folder shows its subfolders as cards and its own notes, and a
    /// subfolder's notes appear once it is opened.
    private var includeSubfolders: Binding<Bool> {
        Binding(
            get: { folder.map { SubfolderPages.folders(in: withSubfolders).contains($0) } ?? false },
            set: { include in
                var included = SubfolderPages.folders(in: withSubfolders)
                if let folder { if include { included.insert(folder) } else { included.remove(folder) } }
                withSubfolders = SubfolderPages.stored(included)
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
                        .font(.kore(.secondary))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .frame(minHeight: KoreLayout.target)
                } else {
                    ForEach(matching) { facet in
                        KorePill(title: "#" + facet.tag, count: facet.count) {
                            withAnimation(.koreSnappy) {
                                if !tags.contains(where: { $0.caseInsensitiveCompare(facet.tag) == .orderedSame }) { tags.append(facet.tag) }
                                query = pending.rest
                                if home { home = false; segment = .notes }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Tokens.space4)
        }
        .accessibilityLabel("Matching tags")
    }

    // MARK: Sections

    /// The page's notes and files, one stream, as rows or as cards.
    @ViewBuilder private func items(_ notes: [NoteSummary], _ files: [VaultFile]) -> some View {
        let items = cards(notes, files)
        if layout == .grid {
            CardColumns(items: items, content: { $0 }) { item in
                Group {
                    switch item {
                    case .note(let note):
                        NoteRowButton(note: note, zoom: zoomID, open: openRow) { NoteCard(note: note, type: store.types(of: note.path).first) }
                    case .file(let file):
                        FileCard(file: file, open: { open(file) }, ask: { fileChange = $0 })
                    }
                }
                .edgeFade()
            }
            .padding(.horizontal, Tokens.screenMargin)
            .padding(.top, Tokens.space1)
        } else {
            rows(items, notes: notes)
        }
        if !(show ?? defaultShow).onlyFiles, !relatedShown.isEmpty { relatedList }
    }

    /// Notes and files in the page's order. A search ranks the notes, so the
    /// files follow them; so they do when sorted by what was opened last.
    private func cards(_ notes: [NoteSummary], _ files: [VaultFile]) -> [CardItem] {
        let order: CardItem.Order? = switch sort.field {
        case .updated: sort.ascending ? .oldest : .newest
        case .title: sort.ascending ? .title : .titleDescending
        case .opened: nil
        }
        let merges = answer == nil ? order : nil
        return cardsOnce(CardsKey(notes: notes, files: files, order: merges)) {
            guard let merges else { return notes.map(CardItem.note) + files.map(CardItem.file) }
            return CardItem.merged(notes, files, by: merges, pinnedOnTop: true)
        }
    }

    /// A row opens its note, and a daily note's row its day.
    private func openRow(_ note: NoteSummary) {
        if let day = store.dailyDate(of: note.path) { NotificationCenter.default.post(name: .koreOpenDay, object: day) } else { path.append(note) }
    }

    /// The rows in groups of days while the newest or the oldest lead; one
    /// run under a search or any other sort.
    private func rows(_ items: [CardItem], notes: [NoteSummary]) -> some View {
        // Two notes with one name read the same: their folder tells them apart.
        let hints = hintsOnce(notes) { NoteNaming.folderHints(notes.map { ($0.path, $0.displayTitle) }) }, words = SearchHelp.words(answer?.words ?? "")
        return LazyVStack(alignment: .leading, spacing: 0) {
            if answer != nil || sort.field != .updated {
                ForEach(items) { row($0, hints: hints, words: words) }
            } else {
                let groups = groupsOnce(GroupsKey(items: items, day: Calendar.current.startOfDay(for: .now))) {
                    DayGroups.of(items, date: \.modified) { if case .note(let note) = $0 { note.pinned } else { false } }
                }
                ForEach(groups, id: \.label) { group in
                    SectionLabel(text: group.label)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.horizontal, Tokens.cardPadding)
                        .padding(.top, group.label == groups.first?.label ? Tokens.space1 : Tokens.space4)
                        // A row brings its own air above its title.
                        .padding(.bottom, -Tokens.space1)
                    ForEach(group.items) { row($0, hints: hints, words: words, group: group.label) }
                }
            }
        }
        .padding(.horizontal, Tokens.screenMargin)
    }

    @ViewBuilder private func row(_ item: CardItem, hints: [String: String], words: [String], group: String? = nil) -> some View {
        switch item {
        case .note(let note):
            NoteRowButton(note: note, zoom: zoomID, open: openRow, swipe: true) {
                NoteRow(note: note, words: words, type: store.types(of: note.path).first, folderHint: hints[note.path], group: group)
            }
            .edgeFade()
        case .file(let file):
            Button { open(file) } label: { FileRow(file: file, group: group) }
                .buttonStyle(KorePressStyle())
                .contextMenu { FileMenu(file: file, open: { open(file) }, ask: { fileChange = $0 }) }
                .edgeFade()
        }
    }

    /// A board, a base or a live page has its own screen; the rest opens in Quick Look.
    private func open(_ file: VaultFile) {
        if file.kind == .canvas || file.kind == .base {
            go(FileRoute.of(file.path))
        } else if let page = FileRoute.page(at: file.path, in: store) {
            go(page)
        } else {
            preview = store.vault.url(for: file.path)
        }
    }

    /// The live pages named by the words searched in the whole vault.
    private var foundPages: [LivePageEntry] { searchesAll ? store.pages.named(searchText(query)) : [] }

    /// The types' saved views the same words name.
    private var foundViews: [ViewHit] { searchesAll ? store.types.views(named: searchText(query)) : [] }

    private var searchesAll: Bool { folder == nil && filterCount == 0 && searching }

    /// Close in meaning and not already among the matches; they join the
    /// matches, never the rows still waiting for them.
    private var relatedShown: [NoteSummary] {
        guard !related.isEmpty, let answer else { return [] }
        let found = Set(answer.notes.map(\.path))
        return Array(related.filter { !found.contains($0.path) }.prefix(6))
    }

    /// "Related by meaning": what search by meaning adds under the matches.
    private var relatedList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Tokens.space1) {
                KoreIcon(name: "Sparkles", size: 14)
                Text("Related by meaning")
            }
            .font(.kore(.secondary))
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .padding(.horizontal, Tokens.sectionInset)
            .padding(.top, Tokens.space5)
            .padding(.bottom, Tokens.space2)
            LazyVStack(spacing: 0) {
                ForEach(relatedShown) { note in
                    NoteRowButton(note: note, zoom: zoomID, open: openRow, swipe: true) { NoteRow(note: note) }
                        .edgeFade()
                }
            }
            .padding(.horizontal, Tokens.screenMargin)
        }
        .transition(.opacity)
    }

    /// The folder page's subfolders, A to Z: in the grid, folder cards
    /// with their newest notes peeking out (Tauri #938); in the list, rows
    /// in a card: the glyph, the name over what it holds, a chevron.
    @ViewBuilder private func subfolders(of current: String) -> some View {
        let children = peeksOnce(PeeksKey(notes: store.notesVersion, files: files, folder: current)) {
            FolderPeek.children(of: current, notes: Array(store.filed), fileFolders: files.map(\.folder))
        }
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
            Card {
                ForEach(children, id: \.path) { child in
                    Button { go(folder: child.path) } label: {
                        KoreRow(glyph: store.folderIcon(child.path), title: (child.path as NSString).lastPathComponent, subtitle: child.countLabel, accessory: .chevron)
                            .padding(.horizontal, Tokens.rowPadding)
                    }
                    .buttonStyle(KorePressStyle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\((child.path as NSString).lastPathComponent), \(child.countLabel)")
                    .accessibilityAddTraits(.isButton)
                    .contextMenu { FolderPinMenu(path: child.path) }
                }
            }
            .padding(.bottom, Tokens.space3)
        }
    }

    // MARK: Data

    /// The words the index is asked for.
    private var searched: String { searchText(query).trimmingCharacters(in: .whitespaces) }
    private var searching: Bool { !searched.isEmpty }
    /// The answer the list shows; nil while it lists everything: no search,
    /// or the first letter still waiting for its answer.
    private var answer: FoundNotes? { searching ? found : nil }

    /// A folder page lists its files with its notes; All notes, only notes.
    private var defaultShow: Show { folder == nil ? .notes : .both }

    /// The View sheet names the kinds of file there are, so it reads them too.
    private var wantsFiles: Bool { viewing || folder != nil || (!home && typeKey == nil && segment == .notes && (show ?? defaultShow).withFiles) }

    /// Files alone, or one kind of them: said over the list, as a filter is.
    private var narrows: Bool { (show ?? defaultShow).onlyFiles }

    /// A filter only a note can pass: with one on, no file is listed.
    private var filtersNotes: Bool {
        ofType != nil || !tags.isEmpty || property != nil || linkedTo != nil || linkedBy != nil
    }

    /// How many filters are on, the page's own tag aside.
    private var filterCount: Int {
        [narrows, ofType != nil, tags.contains { $0 != soleTag }, property != nil, linkedTo != nil, linkedBy != nil, updated != nil].count { $0 }
    }

    /// The count over the list is of what it lists, not of the whole vault.
    private var narrowed: Bool { filterCount > 0 || show == .both }

    private func resetFilters() {
        // Notes and files is a choice, not a filter: it stays.
        if narrows { show = nil }
        ofType = nil
        tags = soleTag.map { [$0] } ?? []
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

    /// What `subfolders` reads.
    private struct PeeksKey: Equatable { let notes: Int, files: [VaultFile], folder: String }
    /// What `cards` and `filesShown` read.
    private struct CardsKey: Equatable { let notes: [NoteSummary], files: [VaultFile], order: CardItem.Order? }
    /// "Today" is another day tomorrow.
    private struct GroupsKey: Equatable { let items: [CardItem], day: Date }
    private struct FilesKey: Equatable {
        let files: [VaultFile], folder: String?, show: Show, typed: String
        let updated: UpdatedRange?, sort: Sort, opens: [String: Date]?
    }

    /// What `listed` reads.
    private struct ShownKey: Equatable {
        let notes: Int, answer: FoundNotes?
        let folder: String?, below: Bool, show: Show, ofType: String?
        let types: [String: [String]]?, known: [NoteType]?
        let tagged, withProperty, linked, linkedFrom: Set<String>?
        let updated: UpdatedRange?, sort: Sort, opens: [String: Date]?
    }

    private var shown: [NoteSummary] {
        let key = ShownKey(
            notes: store.notesVersion, answer: answer,
            folder: folder, below: includeSubfolders.wrappedValue, show: show ?? defaultShow, ofType: ofType,
            types: ofType == nil ? nil : store.noteTags, known: ofType == nil ? nil : store.types,
            tagged: tagged, withProperty: withProperty, linked: linked, linkedFrom: linkedFrom,
            updated: updated, sort: sort, opens: sort.field == .opened ? store.opens : nil)
        return shownOnce(key) { listed }
    }

    private var listed: [NoteSummary] {
        guard !(show ?? defaultShow).onlyFiles else { return [] }
        var notes = answer?.notes ?? (folder == nil ? store.notes : Array(store.filed))
        // A folder page lists its own notes, and its subfolders' only when
        // its settings say so; search looks through the folder and below.
        if let folder {
            let below = answer != nil || (!folder.isEmpty && includeSubfolders.wrappedValue)
            notes = notes.filter { below ? folder.isEmpty || $0.folder == folder || $0.folder.hasPrefix(folder + "/") : $0.folder == folder }
        }
        if let ofType { notes = ofType.isEmpty ? notes.filter { store.types(of: $0.path).isEmpty } : store.notes(notes, ofType: ofType) }
        if let tagged { notes = notes.filter { tagged.contains($0.path) } }
        if let withProperty { notes = notes.filter { withProperty.contains($0.path) } }
        if let linked { notes = notes.filter { linked.contains($0.path) } }
        if let linkedFrom { notes = notes.filter { linkedFrom.contains($0.path) } }
        if let updated { notes = notes.filter { updated.contains($0.modified) } }
        // Search keeps the index's ranking; the list follows the sort, pinned notes on top.
        if answer == nil {
            switch sort.field {
            case .updated:
                // The notes come newest first; a folder's days follow its notes.
                if sort.ascending { notes.sort { $0.modified < $1.modified } } else if folder != nil { notes.sort { $0.modified > $1.modified } }
            case .opened:
                notes = sort.ordered(notes, opened: store.opens)
            case .title:
                notes = notes.sortedByTitle(ascending: sort.ascending)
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

    /// Files for the Show filter, or the folder page's own files.
    private var filesShown: [VaultFile] {
        guard !home || folder != nil, typeKey == nil, !filtersNotes, (show ?? defaultShow).withFiles else { return [] }
        // The files narrow with the notes, as each answer lands.
        let typed = searching ? answer?.words ?? "" : query.trimmingCharacters(in: .whitespaces)
        let key = FilesKey(files: files, folder: folder, show: show ?? defaultShow, typed: typed, updated: updated, sort: sort,
                           opens: sort.field == .opened ? store.opens : nil)
        return filesOnce(key) { listedFiles(typed) }
    }

    private func listedFiles(_ typed: String) -> [VaultFile] {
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
            case .title: sort.ascending ? first.title.localizedStandardCompare(second.title) == .orderedAscending : second.title.localizedStandardCompare(first.title) == .orderedAscending
            }
        }
    }

    private func count(updatedIn range: UpdatedRange) -> Int {
        store.notes.filter { range.contains($0.modified) }.count
    }

    /// Whether `current` has folders under it, by its notes or its attachments.
    private func hasSubfolders(_ current: String) -> Bool {
        let prefix = current.isEmpty ? "" : current + "/"
        let isBelow = { (folder: String) in folder != current && folder.hasPrefix(prefix) }
        return store.filed.contains { isBelow($0.folder) } || files.contains { isBelow($0.folder) }
    }

    private func loadLinked() async {
        guard let linkedTo else { linked = nil; return }
        linked = Set(await store.linkSources(of: linkedTo))
    }

    private func createFolder(_ name: String) {
        do { go(folder: try store.vault.createFolder(name, in: folder ?? "")) } catch { Operations.shared.fail("Creating folder", error.localizedDescription) }
    }

    private func emptyState(_ notes: [NoteSummary], files: [VaultFile]) -> EmptyState? {
        if store.loadFailed {
            return EmptyState(title: "Couldn’t load your notes", icon: "AlertTriangle", message: "Check that the vault folder is still there.",
                              action: ("Try again", { Task { await store.load() } }))
        }
        let typed = query.trimmingCharacters(in: .whitespaces)
        // While a first read runs, a miss only means "not read yet" (Tauri #975).
        let reading = store.firstReadShown
        guard store.loaded || (reading != nil && answer != nil), typeKey == nil, !(home && folder == nil && !searching), segment == .notes || folder != nil else { return nil }
        if let folder, store.type(homedIn: folder) != nil { return nil }
        guard notes.isEmpty, files.isEmpty else { return nil }
        if answer != nil {
            // No word matches, but notes close in meaning: those show instead.
            guard relatedShown.isEmpty, foundPages.isEmpty, foundViews.isEmpty else { return nil }
            return EmptyState(title: reading == nil ? "No matches" : "No matches yet", icon: "SearchOff",
                              message: "Nothing in your vault matches “\(typed)”" + (reading == nil ? "." : " yet.")
                                  + (reading.map { keyboard.visible ? "\n" + $0.label : "" } ?? ""))
        }
        if narrows, filterCount == 1 {
            return EmptyState(title: "No files", icon: "Paperclip", message: "Files you add to the vault show here.")
        }
        if let folder {
            guard !hasSubfolders(folder) else { return nil }
            return EmptyState(title: "Empty folder", icon: "Folder", message: "The button at the top right writes a note here.")
        }
        if filterCount > 0 {
            return EmptyState(title: "No matches", icon: "SearchOff", message: "No note fits these filters.")
        }
        return EmptyState(title: "No notes yet", icon: "Notes", message: "Write your first one from Notes.")
    }
}

private struct SearchKey: Equatable { let query: String; let chips: SearchFilters }
private struct Asked: Equatable { let words: String; let chips: SearchFilters; let isReading: Bool }
private struct FileReload: Equatable { let revision: Int; let wanted: Bool }

/// Kore's list/cards switch (mobile/layout-toggle.tsx): an icon-only
/// segmented control on a surfaceHover track, the chosen one raised.
struct LayoutToggle: View {
    @Binding var layout: NoteListScreen.Layout

    var body: some View {
        KoreSegmented(options: [
            .init(value: .list, icon: "List", label: "List"),
            .init(value: .grid, icon: "LayoutGrid", label: "Cards"),
        ], selection: $layout)
        .koreFeedback(.selection, trigger: layout)
    }
}

/// A filter pill under the search field. Active is the accent's soft tone.
struct FilterChip: View {
    let title: String
    let icon: String
    let active: Bool
    let menu: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            FilterChipLabel(title: title, icon: icon, active: active, menu: menu)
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

    var body: some View {
        KorePillLabel(title: title, icon: icon, kind: .chip(active: active), menu: menu)
    }
}

/// Picks one value to filter by (a folder), with how many notes each holds.
struct FilterPicker: View {
    struct Item: Identifiable, Hashable {
        let value: String
        var count: Int?
        /// Its name and icon, when they are not the value's and the sheet's.
        var title: String?
        var icon: String?
        var glyph: String?
        var id: String { value }
        var name: String { title ?? value }
    }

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
            let shown = items.filter { filter.isEmpty || $0.name.localizedStandardContains(filter) }
            List {
                if selected != nil, several == nil {
                    row(label: allLabel, icon: "Notes", count: nil, chosen: false) { choose(nil) }
                }
                ForEach(shown) { item in
                    row(label: item.name, icon: item.icon ?? icon, glyph: item.glyph, count: item.count, chosen: several.map { $0.contains { $0.caseInsensitiveCompare(item.value) == .orderedSame } } ?? (item.value == selected)) { choose(item.value) }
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
        .presentationDragIndicator(.visible)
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

    private func row(label: String, icon: String, glyph: String? = nil, count: Int?, chosen: Bool, accent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.space2) {
                PlaceGlyph(symbol: icon, glyph: glyph, tint: accent ? Tokens.accent : Tokens.textSecondary)
                    .padding(.trailing, Tokens.space1)
                Text(label)
                    .font(.kore(.row))
                    .foregroundStyle(Color(token: accent ? Tokens.accent : Tokens.text))
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: Tokens.space2)
                if let count {
                    Text("\(count)")
                        .font(.kore(.control))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .monospacedDigit()
                }
                if chosen {
                    KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent))
                }
            }
            .frame(minHeight: KoreLayout.rowSingle)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowSeparator(.hidden)
        .listRowBackground(Color(token: Tokens.surface))
        .accessibilityAddTraits(chosen ? .isSelected : [])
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
            .task { tags = await store.tags() }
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
        .task { tags = await store.tags() }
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
        SectionLabel(text: text)
    }
}

/// The one pressed style (surfaceActive and a little give): the DS KorePressStyle.
typealias RowPressStyle = KorePressStyle

extension Date {
    /// How Kore's lists show a day: the time today ("10:49am"), "Yesterday",
    /// the weekday this week ("Sat"), then the date ("12 Nov", with the year
    /// when it is not this one).
    var koreShort: String {
        DatePrefs.recency(self)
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
                        .pageSurface()
                        // iOS 18+ zoom: the row grows into the page and shrinks back on swipe.
                        .modifier(ProbeZoom(id: note.id, zoom: zoom))
                }
                .navigationDestination(for: NoteListScreen.Place.self) { place in
                    NoteListScreen(path: $path, entry: place, zoom: zoom).id(place).pageSurface()
                }
                .navigationDestination(for: SettingsRoute.self) { _ in SettingsScreen().pageSurface() }
                // Back from Settings: the pages repaint with any theme change.
                .onAppear { AppearanceSignal.shared.commit() }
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
        // One glass container, so its buttons sample the page behind as one.
        GlassEffectContainer(spacing: 0) {
            self.frame(height: KoreLayout.target)
        }
        .padding(.horizontal, Tokens.space4)
    }
}

private struct ProbeZoom: ViewModifier {
    let id: String
    let zoom: Namespace.ID
    func body(content: Content) -> some View {
        if TouchProbe.still { content } else { content.navigationTransition(.zoom(sourceID: id, in: zoom)) }
    }
}
