import QuickLook
import SwiftUI

/// All notes, laid out like Kore's iPhone All notes (mobile/screens/all-notes.tsx):
/// a search pill with the sort button and the list/cards toggle, filter chips
/// under it (Folders, File type, Pinned, Tags, Linked to, Linked by, Updated,
/// Daily notes, and Reset once any is on), then the notes as rows or as a
/// two-column grid of cards. Folders opens the folder page right here, as
/// Kore's does: the folder's subfolders, its notes, then its files.
struct NoteListScreen: View {
    @Environment(VaultStore.self) private var store
    @Binding var path: [NoteSummary]
    @AppStorage("kore.allNotes.layout") private var layout = Layout.list
    @AppStorage("kore.allNotes.sort") private var sort = Sort.modified
    @State private var query = ""
    /// The folder page on screen ("" is the vault's top); nil for all notes.
    @State private var folder: String?
    /// Settings, Notes: the tab opens on the folders instead of every note.
    @AppStorage(AppTab.foldersKey) private var openOnFolders = false
    @State private var placed = false
    @State private var pinnedOnly = false
    @State private var dailyOnly = false
    @State private var tag: String?
    @State private var tagged: Set<String>?
    @State private var fileKind: VaultFile.Kind?
    @State private var updated: Updated?
    @State private var linkedTo: NoteSummary?
    @State private var linkedBy: NoteSummary?
    @State private var linked: Set<String>?
    @State private var files: [VaultFile] = []
    @State private var preview: URL?
    @State private var picking: Picking?
    @State private var naming = false
    @State private var newFolder = ""
    /// Notes close in meaning to the query that the words alone missed.
    @State private var related: [NoteSummary] = []
    @FocusState private var searchFocused: Bool
    @Namespace private var zoom

    enum Layout: String { case list, grid }
    enum Sort: String { case modified, title }
    enum Picking: String, Identifiable { case fileKind, tags, linkedTo, linkedBy, updated; var id: String { rawValue } }

    /// The Updated chip's ranges.
    enum Updated: Int, CaseIterable, Identifiable {
        case today = 1, week = 7, month = 30
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .today: "Today"
            case .week: "Last 7 days"
            case .month: "Last 30 days"
            }
        }
    }

    var body: some View {
        let notes = shown
        let shownFiles = filesShown
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if let folder { folderBar(folder) }
                chips
                    .padding(.top, Tokens.space3)
                    .padding(.bottom, Tokens.space4)
                if let folder, fileKind == nil {
                    subfolders(of: folder)
                }
                if fileKind == nil {
                    noteList(notes)
                    if !related.isEmpty { relatedList }
                }
                if !shownFiles.isEmpty {
                    fileList(shownFiles)
                }
            }
            .padding(.bottom, Tokens.space4)
            .animation(.snappy, value: layout)
            .animation(.snappy, value: folder)
        }
        .scrollDismissesKeyboard(.immediately)
        .contentMargins(.bottom, KoreTabBar.clearance, for: .scrollContent)
        .background(Color(token: Tokens.surfaceApp))
        .overlay {
            if let empty = emptyState(notes, files: shownFiles) {
                empty.padding(.top, 120)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: NoteSummary.self) { note in
            // iOS 18+ zoom: the row grows into the page and shrinks back on swipe.
            NoteEditorScreen(note: note)
                // A new note replacing the open one (New Note shortcut) must get a
                // fresh editor, not the old one's text under a new path.
                .id(note.path)
                .navigationTransition(.zoom(sourceID: note.id, in: zoom))
        }
        .quickLookPreview($preview)
        .onChange(of: query) { _, q in store.search(q) }
        .onAppear {
            guard !placed else { return }
            placed = true
            if openOnFolders { folder = "" }
        }
        .onChange(of: openOnFolders) { _, on in
            withAnimation(.snappy) { folder = on ? "" : nil }
        }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 3 else { related = []; return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let start = DispatchTime.now().uptimeNanoseconds
            let paths = await SemanticIndex.shared.search(q, limit: 12)
            Perf.shared.record("semantic_query", ms: Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            guard !Task.isCancelled else { return }
            let found = Set((store.searchResults ?? []).map(\.path))
            let byPath = Dictionary(store.notes.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
            withAnimation(.snappy) {
                related = paths.filter { !found.contains($0) }.compactMap { byPath[$0] }.prefix(6).map { $0 }
            }
        }
        // "Search in Kore" from Siri or a Shortcut.
        .task(id: IntentInbox.shared.search) {
            guard let words = IntentInbox.shared.search else { return }
            IntentInbox.shared.search = nil
            query = words
        }
        .onReceive(NotificationCenter.default.publisher(for: .koreOpenTag)) { note in
            guard let opened = note.object as? String else { return }
            reset()
            folder = nil
            tag = opened
        }
        .task(id: tag) {
            guard let tag else { tagged = nil; return }
            tagged = Set(await store.notes(tagged: tag).map(\.path))
        }
        .task(id: LinkFilter(to: linkedTo?.path, by: linkedBy?.path)) { await loadLinked() }
        .task(id: FileReload(revision: store.revision, wanted: folder != nil || fileKind != nil)) {
            guard folder != nil || fileKind != nil else { return }
            let vault = store.vault
            files = await Task.detached(priority: .userInitiated) { vault.files() }.value
        }
        .sheet(item: $picking) { kind in
            switch kind {
            case .tags:
                TagPicker(selected: tag) { tag = $0 }
            case .fileKind:
                FilterPicker(title: "File type", icon: "Paperclip", items: VaultFile.Kind.allCases.map { .init(value: $0.title, count: fileCount($0)) },
                             selected: fileKind?.title, allLabel: "Notes") { title in
                    fileKind = VaultFile.Kind.allCases.first { $0.title == title }
                }
            case .updated:
                FilterPicker(title: "Updated", icon: "History", items: Updated.allCases.map { .init(value: $0.title, count: count(updatedIn: $0)) },
                             selected: updated?.title) { title in
                    updated = Updated.allCases.first { $0.title == title }
                }
            case .linkedTo:
                NotePicker(title: "Linked to") { linkedTo = $0 }
            case .linkedBy:
                NotePicker(title: "Linked by") { linkedBy = $0 }
            }
        }
        .alert("New folder", isPresented: $naming) {
            TextField("Name", text: $newFolder)
            Button("Cancel", role: .cancel) {}
            Button("Create") { createFolder() }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Tokens.space2) {
            SearchPill(placeholder: "Search anything…", text: $query, focused: $searchFocused)

            Menu {
                Picker("Sort", selection: $sort) {
                    Label("Last edited", image: "SortVertical").tag(Sort.modified)
                    Label("Title", image: "List").tag(Sort.title)
                }
            } label: {
                KoreIcon(name: "SortVertical", size: 20)
                    .foregroundStyle(Color(token: Tokens.text))
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(Color(token: Tokens.surfaceActive)))
            }
            .accessibilityLabel("Sort")

            LayoutToggle(layout: $layout)
        }
        .padding(.horizontal, Tokens.space4)
        .padding(.top, Tokens.space2)
    }

    /// The folder page's title row: back up one level, the folder's name,
    /// and its actions.
    private func folderBar(_ current: String) -> some View {
        HStack(spacing: Tokens.space2) {
            Button {
                withAnimation(.snappy) { folder = current.isEmpty ? nil : (current as NSString).deletingLastPathComponent }
            } label: {
                KoreIcon(name: "ChevronLeft", size: 20)
                    .foregroundStyle(Color(token: Tokens.text))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color(token: Tokens.surfaceActive)))
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel(current.isEmpty ? "All notes" : "Up one folder")
            VStack(alignment: .leading, spacing: 0) {
                Text(current.isEmpty ? "Folders" : (current as NSString).lastPathComponent)
                    .font(.inter(20, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                if current.contains("/") {
                    Text((current as NSString).deletingLastPathComponent.replacingOccurrences(of: "/", with: " / "))
                        .font(.inter(13))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            Spacer(minLength: 0)
            Menu {
                Button {
                    guard let note = store.newNote(in: current) else { return }
                    path.append(note)
                } label: { Label("New note here", image: "NotePlus") }
                Button {
                    newFolder = ""
                    naming = true
                } label: { Label("New folder", image: "FolderPlus") }
            } label: {
                KoreIcon(name: "MoreHorizontal", size: 20)
                    .foregroundStyle(Color(token: Tokens.text))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color(token: Tokens.surfaceActive)))
            }
            .accessibilityLabel("Folder actions")
        }
        .padding(.horizontal, Tokens.space4)
        .padding(.top, Tokens.space4)
        .transition(.opacity)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Tokens.space2) {
                if anyFilter {
                    FilterChip(title: "Reset", icon: "Close", active: false, menu: false) { withAnimation(.snappy) { reset() } }
                }
                if folder == nil {
                    FilterChip(title: "Folders", icon: "Folder", active: false, menu: false) {
                        withAnimation(.snappy) { folder = "" }
                    }
                }
                FilterChip(title: fileKind?.title ?? "File type", icon: fileKind?.icon ?? "Paperclip", active: fileKind != nil, menu: true) {
                    picking = .fileKind
                }
                FilterChip(title: "Pinned", icon: "Pin", active: pinnedOnly, menu: false) {
                    withAnimation(.snappy) { pinnedOnly.toggle() }
                }
                FilterChip(title: tag.map { "#" + $0 } ?? "Tags", icon: "Hash", active: tag != nil, menu: true) {
                    picking = .tags
                }
                FilterChip(title: linkedTo.map { "Linked to \($0.displayTitle)" } ?? "Linked to", icon: "WikiLink", active: linkedTo != nil, menu: true) {
                    if linkedTo != nil { linkedTo = nil } else { picking = .linkedTo }
                }
                FilterChip(title: linkedBy.map { "Linked by \($0.displayTitle)" } ?? "Linked by", icon: "Link", active: linkedBy != nil, menu: true) {
                    if linkedBy != nil { linkedBy = nil } else { picking = .linkedBy }
                }
                FilterChip(title: updated?.title ?? "Updated", icon: "History", active: updated != nil, menu: true) {
                    picking = .updated
                }
                FilterChip(title: "Daily notes", icon: "Calendar", active: dailyOnly, menu: false) {
                    withAnimation(.snappy) { dailyOnly.toggle() }
                }
            }
            .padding(.horizontal, Tokens.space4)
        }
        .koreFeedback(.selection, trigger: pinnedOnly)
        .koreFeedback(.selection, trigger: dailyOnly)
    }

    // MARK: Sections

    @ViewBuilder private func noteList(_ notes: [NoteSummary]) -> some View {
        if layout == .grid {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Tokens.space3), GridItem(.flexible(), spacing: Tokens.space3)], spacing: Tokens.space3) {
                ForEach(notes) { note in
                    NoteRowButton(note: note, zoom: zoom, open: { path.append($0) }) { NoteCard(note: note) }
                        .edgeFade()
                }
            }
            .padding(.horizontal, Tokens.space4)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(notes) { note in
                    NoteRowButton(note: note, zoom: zoom, open: { path.append($0) }, swipe: true) { NoteRow(note: note, highlight: query) }
                        .edgeFade()
                }
            }
            .padding(.horizontal, Tokens.space2)
        }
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
            .padding(.horizontal, Tokens.space5)
            .padding(.top, Tokens.space5)
            .padding(.bottom, Tokens.space2)
            LazyVStack(spacing: 0) {
                ForEach(related) { note in
                    NoteRowButton(note: note, zoom: zoom, open: { path.append($0) }) { NoteRow(note: note, highlight: "") }
                        .edgeFade()
                }
            }
            .padding(.horizontal, Tokens.space2)
        }
        .transition(.opacity)
    }

    /// The folder page's subfolders, each with how many notes it holds.
    @ViewBuilder private func subfolders(of current: String) -> some View {
        let children = childFolders(of: current)
        if !children.isEmpty {
            VStack(spacing: 0) {
                ForEach(children, id: \.path) { child in
                    Button {
                        withAnimation(.snappy) { folder = child.path }
                    } label: {
                        HStack(spacing: Tokens.space3) {
                            KoreIcon(name: "Folder", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                            Text((child.path as NSString).lastPathComponent)
                                .font(.inter(16, .medium))
                                .foregroundStyle(Color(token: Tokens.text))
                                .lineLimit(1)
                            Spacer()
                            Text("\(child.count)")
                                .font(.inter(13))
                                .foregroundStyle(Color(token: Tokens.textMuted))
                                .monospacedDigit()
                            KoreIcon(name: "ChevronRight", size: 14).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                        .padding(.horizontal, Tokens.space3)
                        .frame(minHeight: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .padding(.horizontal, Tokens.space2)
            .padding(.bottom, Tokens.space3)
        }
    }

    /// Files that are not notes, opened in Quick Look.
    private func fileList(_ shown: [VaultFile]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if fileKind == nil {
                SectionTitle(text: shown.count == 1 ? "1 file" : "\(shown.count) files")
                    .padding(.horizontal, Tokens.space5)
                    .padding(.top, Tokens.space5)
                    .padding(.bottom, Tokens.space2)
            }
            LazyVStack(spacing: 0) {
                ForEach(shown) { file in
                    Button { preview = store.vault.url(for: file.path) } label: {
                        HStack(spacing: Tokens.space3) {
                            KoreIcon(name: file.kind.icon, size: 20)
                                .foregroundStyle(Color(token: Tokens.textSecondary))
                                .frame(width: 36, height: 36)
                                .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.name).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                                Text([file.folder.isEmpty ? nil : file.folder, file.bytes.formatted(.byteCount(style: .file))].compactMap { $0 }.joined(separator: " · "))
                                    .font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                            }
                            Spacer(minLength: Tokens.space2)
                            Text(file.modified.koreShort).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)).monospacedDigit()
                        }
                        .padding(.horizontal, Tokens.space3)
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .padding(.horizontal, Tokens.space2)
        }
    }

    // MARK: Data

    private var anyFilter: Bool {
        folder != nil || pinnedOnly || dailyOnly || tag != nil || fileKind != nil || updated != nil || linkedTo != nil || linkedBy != nil
    }

    private func reset() {
        folder = openOnFolders ? "" : nil
        pinnedOnly = false
        dailyOnly = false
        tag = nil
        fileKind = nil
        updated = nil
        linkedTo = nil
        linkedBy = nil
    }

    private var shown: [NoteSummary] {
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        var notes = searching ? (store.searchResults ?? []) : store.notes
        // A folder page lists its own notes; search looks through the folder and below.
        if let folder {
            notes = notes.filter { searching ? folder.isEmpty || $0.folder == folder || $0.folder.hasPrefix(folder + "/") : $0.folder == folder }
        }
        if pinnedOnly { notes = notes.filter(\.pinned) }
        if dailyOnly { notes = notes.filter { TaskDates.daily($0.path, layout: store.daily) != nil } }
        if let tagged { notes = notes.filter { tagged.contains($0.path) } }
        if let linked { notes = notes.filter { linked.contains($0.path) } }
        if let updated {
            let since = Calendar.current.date(byAdding: .day, value: -(updated.rawValue - 1), to: Calendar.current.startOfDay(for: .now)) ?? .now
            notes = notes.filter { $0.modified >= since }
        }
        // Search keeps the index's ranking; the list follows the sort.
        if !searching, sort == .title {
            notes.sort { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
        }
        return notes
    }

    /// Files for the File type filter, or the folder page's own files.
    private var filesShown: [VaultFile] {
        guard fileKind != nil || folder != nil else { return [] }
        let typed = query.trimmingCharacters(in: .whitespaces)
        return files.filter { file in
            (fileKind == nil || file.kind == fileKind)
                && (folder.map { file.folder == $0 } ?? true)
                && (typed.isEmpty || file.name.localizedStandardContains(typed))
        }
    }

    private func fileCount(_ kind: VaultFile.Kind) -> Int { files.filter { $0.kind == kind }.count }

    private func count(updatedIn range: Updated) -> Int {
        let since = Calendar.current.date(byAdding: .day, value: -(range.rawValue - 1), to: Calendar.current.startOfDay(for: .now)) ?? .now
        return store.notes.filter { $0.modified >= since }.count
    }

    /// The folders right under `current`, each with its notes below it counted.
    private func childFolders(of current: String) -> [(path: String, count: Int)] {
        var counts: [String: Int] = [:]
        let prefix = current.isEmpty ? "" : current + "/"
        for note in store.notes where !note.folder.isEmpty && note.folder.hasPrefix(prefix) && note.folder != current {
            let rest = note.folder.dropFirst(prefix.count)
            let child = prefix + (rest.split(separator: "/").first.map(String.init) ?? String(rest))
            counts[child, default: 0] += 1
        }
        return counts.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { ($0, counts[$0] ?? 0) }
    }

    private func loadLinked() async {
        let vault = store.vault
        var sets: [Set<String>] = []
        if let linkedTo {
            sets.append(Set(await store.backlinks(to: linkedTo).map(\.note.path)))
        }
        if let linkedBy {
            let path = linkedBy.path
            sets.append(await Task.detached(priority: .userInitiated) { vault.outgoingLinks(of: path) }.value)
        }
        linked = sets.isEmpty ? nil : sets.dropFirst().reduce(sets[0]) { $0.intersection($1) }
    }

    private func createFolder() {
        guard let parent = folder ?? Optional(""), let made = try? store.vault.createFolder(newFolder, in: parent) else { return }
        withAnimation(.snappy) { folder = made }
    }

    private func emptyState(_ notes: [NoteSummary], files: [VaultFile]) -> EmptyState? {
        guard store.loaded, notes.isEmpty || fileKind != nil, files.isEmpty else { return nil }
        let typed = query.trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty {
            // No word matches, but notes close in meaning: those show instead.
            guard store.searchResults != nil, related.isEmpty else { return nil }
            return EmptyState(title: "No results", icon: "SearchOff", message: "Nothing in your vault matches “\(typed)”.")
        }
        if let fileKind {
            return EmptyState(title: "No \(fileKind.title.lowercased())", icon: fileKind.icon, message: "Files you add to the vault show here.")
        }
        if let folder {
            guard childFolders(of: folder).isEmpty else { return nil }
            return EmptyState(title: "Empty folder", icon: "Folder", message: "Tap ••• to write a note here.")
        }
        if anyFilter {
            return EmptyState(title: "No notes here", icon: "Notes", message: "No note matches these filters.")
        }
        return EmptyState(title: "No notes yet", icon: "Notes", message: "Tap + to write your first one.")
    }
}

private struct LinkFilter: Equatable { let to: String?; let by: String? }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                Text(marked(note.displayTitle))
                    .font(.inter(16, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                if note.pinned {
                    KoreIcon(name: "Pin", size: 14)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                }
                Spacer(minLength: Tokens.space2)
                Text(note.modified.koreShort)
                    .font(.inter(13))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .monospacedDigit()
            }
            if !note.preview.isEmpty {
                Text(marked(note.preview))
                    .font(.inter(14))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, Tokens.space3)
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
struct NoteCard: View {
    let note: NoteSummary

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.space1) {
                Text(note.displayTitle)
                    .font(.inter(15, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if note.pinned {
                    Spacer(minLength: 0)
                    KoreIcon(name: "Pin", size: 14)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                }
            }
            Text(note.preview)
                .font(.inter(14))
                .lineSpacing(4)
                .foregroundStyle(Color(token: Tokens.text))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                // The last lines fade out instead of cutting off on a word.
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            Text(note.modified.koreShort)
                .font(.inter(12))
                .foregroundStyle(Color(token: Tokens.textMuted))
        }
        .padding(Tokens.space4)
        .frame(maxWidth: .infinity, minHeight: 216, maxHeight: 216, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl * 1.25, style: .continuous).fill(Color(token: Tokens.surface)))
        .contentShape(RoundedRectangle(cornerRadius: Tokens.radius2xl * 1.25, style: .continuous))
    }
}

/// Picks one value to filter by (a folder), with how many notes each holds.
struct FilterPicker: View {
    struct Item: Identifiable, Hashable { let value: String; let count: Int; var id: String { value } }

    let title: String
    let icon: String
    let items: [Item]
    let selected: String?
    /// The row that clears the filter.
    var allLabel = "All notes"
    /// Offers "Create #query" when nothing matches it exactly (Add tag).
    var create: ((String) -> Void)? = nil
    let pick: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""

    var body: some View {
        NavigationStack {
            let shown = items.filter { filter.isEmpty || $0.value.localizedStandardContains(filter) }
            List {
                if selected != nil {
                    row(label: allLabel, icon: "Notes", count: nil, chosen: false) { choose(nil) }
                }
                ForEach(shown) { item in
                    row(label: item.value, icon: icon, count: item.count, chosen: item.value == selected) { choose(item.value) }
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
        dismiss()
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
    let selected: String?
    let pick: (String?) -> Void
    @Environment(VaultStore.self) private var store
    @State private var tags: [TagCount]?

    var body: some View {
        FilterPicker(title: "Tags", icon: "Hash", items: (tags ?? []).map { .init(value: $0.tag, count: $0.count) }, selected: selected, pick: pick)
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
