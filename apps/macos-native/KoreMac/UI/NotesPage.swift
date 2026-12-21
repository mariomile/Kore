import AppKit
import ImageIO
import SwiftUI

/// All notes, a folder, a type or a tag: Tauri's notes table
/// (all-notes/all-notes-table.tsx). A toolbar, then Subject, Snippet, Types
/// and Updated as columns under a hairline, newest first; a click on a row
/// opens it. Cards are the other layout.
struct NotesPage: View {
    enum Scope: Hashable {
        case all
        case folder(String)
        case type(String)
        case tag(String)
    }

    let scope: Scope
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @AppStorage("kore.mac.notesLayout") private var layout = "list"
    @AppStorage("kore.mac.notesSort") private var sort = "updated"
    @State private var tagged: [NoteSummary]
    @State private var filter = ""
    /// All notes' Show pill (show-menu.tsx): everything, notes, no type, a
    /// type, or one kind of loose file.
    @AppStorage("kore.mac.notesShow") private var show = ShowMenu.everything
    /// Folders whose page also lists their subfolders' notes, one per line
    /// (the iPhone's key; folder-settings-menu.tsx "Include subfolders").
    @AppStorage("kore.folder.withSubfolders") private var withSubfolders = ""
    @State private var files: [VaultFile]

    init(scope: Scope) {
        self.scope = scope
        // A page opened again starts from what it showed last time (its
        // files, its tag's notes, its lists), so the first draw does no work.
        let kept = Self.kept[scope]
        _tagged = State(initialValue: kept?.tagged ?? [])
        _files = State(initialValue: kept?.allFiles ?? [])
    }

    /// Only unfiltered results are shared. Two panes can search the same
    /// folder independently without re-sorting one another's results.
    @State private var filtered = Listing()
    @MainActor private static var kept: [Scope: Listing] = [:]

    /// The page's lists, worked out once per change of what they read: on a
    /// 5,000-note vault the filter and sort ran several times in every draw.
    private final class Listing {
        struct Key: Equatable {
            let scope: Scope, show: String, filter: String, sort: String
            let store: ObjectIdentifier, notes: Int, revision: Int, tags: Int
            let files: [VaultFile], tagged: Int, below: Bool
        }
        var key: Key?
        var tagged: [NoteSummary] = []
        var allFiles: [VaultFile] = []
        var notes: [NoteSummary] = []
        var files: [VaultFile] = []
        var subfolders: [String] = []
    }

    private var current: Listing {
        let key = Listing.Key(scope: scope, show: show, filter: filter, sort: sort,
                              store: ObjectIdentifier(store), notes: store.notesVersion, revision: store.revision, tags: store.revision,
                              files: files, tagged: tagged.count, below: { if case .folder(let f) = scope { includes(f) } else { false } }())
        let listing = filter.isEmpty ? (Self.kept[scope] ?? Listing()) : filtered
        if listing.key != key {
            if filter.isEmpty { Self.kept[scope] = listing }
            listing.tagged = tagged
            listing.allFiles = files
            listing.key = key
            listing.notes = listedNotes
            listing.files = listedFiles
            listing.subfolders = listedSubfolders
        }
        return listing
    }
    private var notes: [NoteSummary] { current.notes }
    private var folderFiles: [VaultFile] { current.files }
    private var subfolderList: [String] { current.subfolders }

    var body: some View {
        VStack(spacing: 0) {
            AdaptiveToolbar(title: title) { toolbar }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, MacTokens.space6)
                .frame(height: 56)
            if notes.isEmpty && subfolderList.isEmpty && folderFiles.isEmpty && store.loaded {
                EmptyState(icon: "Notes", title: "No notes here yet", detail: "Notes you write in this place show up here.")
                Spacer()
            } else if layout == "cards" {
                // Tauri's grid: cards one step above the sunken ground, dealt
                // into columns so each is as tall as what it shows.
                ScrollView {
                    VStack(alignment: .leading, spacing: MacTokens.space4) {
                        if case .folder(let folder) = scope { subfolders(of: folder) }
                        CardColumns(items: FolderCardItem.all(notes, folderFiles)) { $0.card }
                    }
                    .padding(.leading, NotesTable.inset)
                    .padding(.trailing, MacTokens.space6)
                    .padding(.top, MacTokens.space2)
                    .padding(.bottom, MacTokens.space10)
                }
            } else {
                NotesTable(notes: notes, folders: subfolderList)
            }
        }
        // Cards sit one step above a sunken ground, the toolbar on it too,
        // so the page reads as one surface (Tauri's grid).
        .background(layout == "cards" ? MacTokens.surfaceApp : .clear)
        .task(id: scope) {
            if case .tag(let tag) = scope {
                let found = await store.notes(tagged: tag)
                guard !Task.isCancelled else { return }
                tagged = found
            }
            if scope == .all || { if case .folder = scope { true } else { false } }() {
                let vault = store.vault
                let found = await Task.detached(priority: .userInitiated) { vault.files() }.value
                guard !Task.isCancelled else { return }
                files = found
            }
        }
    }

    @ViewBuilder private var toolbar: some View {
        HStack(spacing: MacTokens.space2) {
            if case .folder = scope {
                FilterField(text: $filter)
            } else {
                PageTitle(title, count: "\(notes.count) note\(notes.count == 1 ? "" : "s")")
                    .padding(.trailing, MacTokens.space2)
            }
            SortMenu(sort: $sort)
            Spacer(minLength: MacTokens.space2)
            if scope == .all { ShowMenu(show: $show, files: files) }
            LayoutToggle(layout: $layout)
            if case .folder(let folder) = scope, !folder.isEmpty {
                Menu {
                    Toggle(isOn: Binding(get: { includes(folder) }, set: { setIncludes(folder, $0) })) {
                        Text("Include subfolders")
                        Text("Also list the notes inside them")
                    }
                } label: {
                    KoreIcon(name: "Settings", size: 16).foregroundStyle(MacTokens.textSecondary).frame(width: 28, height: 28)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .iconHelp("Folder settings")
            }
            if case .tag(let tag) = scope {
                // Tauri's tag settings: give the tag properties and it becomes a type.
                StripButton(icon: "Settings", help: "Make #\(tag) a type") { session.editingType = EditingType(tag: tag) }
                StripButton(icon: "Pencil", help: "Rename #\(tag)") { session.renamingTag = RenamingTag(tag: tag) }
            }
            StripButton(icon: "Plus", help: "New note  ⌘N") {
                if case .folder(let folder) = scope, let note = store.newNote(in: folder) { session.go(.note(note.path)) } else { session.newNote() }
            }
        }
    }

    private func includes(_ folder: String) -> Bool {
        withSubfolders.split(separator: "\n").contains { String($0) == folder }
    }

    private func setIncludes(_ folder: String, _ on: Bool) {
        var included = Set(withSubfolders.split(separator: "\n").map(String.init))
        if on { included.insert(folder) } else { included.remove(folder) }
        withSubfolders = included.sorted().joined(separator: "\n")
    }

    private var title: String {
        switch scope {
        case .all: "Notes"
        case .folder(let f): (f as NSString).lastPathComponent
        case .type(let key): store.type(key)?.name ?? key
        case .tag(let tag): "#" + tag
        }
    }

    private var scoped: [NoteSummary] {
        switch scope {
        // Tauri's All notes is every non-daily note, and the vault's files.
        case .all: shown
        case .folder(let folder):
            includes(folder) ? store.notes.filter { $0.folder == folder || $0.folder.hasPrefix(folder + "/") } : store.notes.filter { $0.folder == folder }
        case .type(let key): store.notes(ofType: key)
        case .tag: tagged
        }
    }

    /// All notes through the Show pill.
    private var shown: [NoteSummary] {
        let notes = store.notes
        let asRows = { (files: [VaultFile]) in
            files.map { NoteSummary(path: $0.path, title: $0.name, preview: "", modified: $0.modified, folder: $0.folder) }
        }
        switch show {
        case ShowMenu.notes: return notes
        case ShowMenu.noType: return notes.filter { store.types(of: $0.path).isEmpty }
        case let value where value.hasPrefix(ShowMenu.typePrefix):
            let key = String(value.dropFirst(ShowMenu.typePrefix.count))
            return notes.filter { store.noteTags[$0.path]?.contains(key) == true }
        case let value where value.hasPrefix(ShowMenu.filePrefix):
            let kind = String(value.dropFirst(ShowMenu.filePrefix.count))
            return asRows(files.filter { $0.kind.rawValue == kind })
        default: return notes + asRows(files)
        }
    }

    private var listedNotes: [NoteSummary] {
        let q = filter.trimmingCharacters(in: .whitespaces)
        let list = q.isEmpty ? scoped : scoped.filter { $0.matches(q) }
        if sort == "title" { return list.sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending } }
        return list.sorted { $0.modified > $1.modified }
    }

    /// A folder's own files (a base, a PDF, a page), as cards after its notes.
    private var listedFiles: [VaultFile] {
        guard case .folder(let folder) = scope else { return [] }
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return files.filter { $0.folder == folder && (q.isEmpty || $0.name.lowercased().contains(q)) }
    }

    private var listedSubfolders: [String] {
        if case .folder(let folder) = scope { return SidebarLists.of(store).folders[folder] ?? [] }
        return []
    }

    @ViewBuilder private func subfolders(of folder: String) -> some View {
        let children = subfolderList
        if !children.isEmpty {
            let tree = SidebarLists.of(store).folders, summaries = FolderSummaries.of(store)
            // Tauri's card section: folders as folders, 13rem and up.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 208), spacing: MacTokens.space4)], alignment: .leading, spacing: MacTokens.space4) {
                ForEach(children, id: \.self) { child in
                    FolderCard(folder: child, summary: summaries[child] ?? FolderSummary(), subfolders: tree[child]?.count ?? 0)
                        .takesNotes(into: child, radius: MacTokens.radiusXl)
                }
            }
        }
    }
}

/// The notes as Tauri's table: a sticky header over hairline-free rows.
struct NotesTable: View {
    let notes: [NoteSummary]
    var folders: [String] = []
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    /// The table's gutter (`pl-12`), where a row's select dot sits.
    /// Page content sits 32 from both page edges (design system §11).
    static let inset: CGFloat = MacTokens.pageGutter
    static let trailing: CGFloat = MacTokens.pageGutter

    var body: some View {
        // Resizing changes column widths, not the table's backing data.
        let summaries = FolderSummaries.of(store)
        let entries = folders.map { NotesRowTable.Entry.folder($0, count: summaries[$0]?.count ?? 0) } + notes.map { NotesRowTable.Entry.note($0, tags: store.noteTags[$0.path] ?? []) }
        return GeometryReader { geo in
            table(NotesGrid(width: geo.size.width), entries: entries)
        }
    }

    private func table(_ grid: NotesGrid, entries: [NotesRowTable.Entry]) -> some View {
        VStack(spacing: 0) {
            NotesTable.columns(subject: Text("Subject"), snippet: Text("Snippet"), types: Text("Type"), updated: Text("Updated"))
                .font(MacTokens.meta)
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.vertical, MacTokens.space2)
            NotesRowTable(entries: entries, grid: grid, bottomInset: MacTokens.space6,
                          open: { [session] in session.openPath($0) },
                          openFolder: { [session] in session.go(.folder($0)) },
                          menu: { [session, store, openWindow] note in
                              NSMenu(NoteMenu.actions(note, store: store, session: session, openWindow: { openWindow(id: "note", value: $0) }))
                          })
        }
        .environment(\.notesGrid, grid)
    }

    /// The grid every row follows (`ALL_NOTES_GRID`).
    static func columns<A: View, B: View, C: View, D: View>(subject: A, snippet: B, types: C, updated: D) -> some View {
        GridRow(subject: subject, snippet: snippet, types: types, updated: updated)
    }
}

/// Tauri's `grid-cols-[minmax(0,15rem)_minmax(0,1fr)_minmax(0,11rem)_6rem]`
/// with `gap-4`: subject and types grow to their caps (240 and 176), and the
/// snippet takes what is left, so a narrow page keeps titles readable and
/// drops the snippet first.
struct NotesGrid: Equatable {
    var subject: CGFloat = 240
    var snippet: CGFloat = 0
    var types: CGFloat = 128
    var updated: CGFloat = 96
    static let gap: CGFloat = 16

    init() {}
    init(width: CGFloat) {
        let available = max(0, width - NotesTable.inset - NotesTable.trailing)
        // A readable subject first, then the date, the type chips and the
        // snippet. The snippet takes what is left once the subject has its
        // 200–240 and the chips their 128: at a 1000 pt window it reads a
        // sentence, not 18 characters (UX audit A12).
        subject = available
        types = 0
        guard available >= 144 + NotesGrid.gap + updated else { updated = 0; return }
        subject -= updated + NotesGrid.gap
        guard subject >= 180 + NotesGrid.gap + 88 else { return }
        types = min((subject - NotesGrid.gap) / 4, 128)
        subject -= types + NotesGrid.gap
        guard subject >= 200 + NotesGrid.gap + 120 else { return }
        let kept = max(200, min(240, subject * 0.4))
        snippet = subject - kept - NotesGrid.gap
        subject = kept
    }
}

private struct NotesGridKey: EnvironmentKey { static let defaultValue = NotesGrid() }
extension EnvironmentValues {
    var notesGrid: NotesGrid {
        get { self[NotesGridKey.self] }
        set { self[NotesGridKey.self] = newValue }
    }
}

private struct GridRow<A: View, B: View, C: View, D: View>: View {
    let subject: A, snippet: B, types: C, updated: D
    @Environment(\.notesGrid) private var grid

    var body: some View {
        HStack(spacing: NotesGrid.gap) {
            // Subject and snippet may give way (a legacy scroller narrows
            // the rows a little), so rows stay on the header's left edge.
            subject.frame(minWidth: 0, maxWidth: grid.subject, alignment: .leading).layoutPriority(1)
            if grid.snippet > 0 { snippet.frame(width: grid.snippet, alignment: .leading).clipped() }
            if grid.types > 0 { types.frame(width: grid.types, alignment: .trailing) }
            if grid.updated > 0 { updated.frame(width: grid.updated, alignment: .trailing) }
        }
        .lineLimit(1)
        .padding(.leading, NotesTable.inset)
        .padding(.trailing, NotesTable.trailing)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One note in the table (all-notes-row.tsx).
/// A note's tags as Kore's option chips (tags/tag-chips.tsx): two at most,
/// the rest folded into a count, each in its hashed colour.
struct TagChips: View {
    let tags: [String]
    var max = 2
    /// A type column's chips: neutral tone, never a colour (§11 type chips).
    var neutral = false

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            ForEach(Array(tags.prefix(max)), id: \.self) { tag in
                let color = OptionColor.hashed(tag)
                Text(tag.split(separator: "/").last.map(String.init) ?? tag)
                    .font(MacTokens.meta)
                    .foregroundStyle(neutral ? MacTokens.textSecondary : MacTokens.optionInk(color))
                    .lineLimit(1)
                    .padding(.horizontal, MacTokens.space2)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(neutral ? MacTokens.surfaceHover : MacTokens.optionWash(color)))
            }
            if tags.count > max {
                Text("+\(tags.count - max)").font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted)
            }
        }
    }
}

/// The table's sort (Last updated, Title), as a quiet pill menu.
struct SortMenu: View {
    @Binding var sort: String

    var body: some View {
        Menu {
            Picker("Sort", selection: $sort) {
                Text("Last updated").tag("updated")
                Text("Title").tag("title")
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: MacTokens.space1) {
                Text(sort == "title" ? "Title" : "Last updated")
                KoreIcon(name: "ChevronDown", size: 12)
            }
            .font(MacTokens.font(MacTokens.textXs, .medium))
            .foregroundStyle(MacTokens.textSecondary)
            .padding(.horizontal, MacTokens.space3)
            .frame(height: 28)
            .background(Capsule().fill(MacTokens.surfaceHover))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// All notes' one Show pill (show-menu.tsx): one choice, one list.
struct ShowMenu: View {
    static let everything = "everything", notes = "notes", noType = "no-type"
    static let typePrefix = "type:", filePrefix = "file:"
    @Binding var show: String
    let files: [VaultFile]
    @Environment(VaultStore.self) private var store

    var body: some View {
        let kinds = VaultFile.Kind.allCases.filter { kind in files.contains { $0.kind == kind } }
        Menu {
            Picker("Show", selection: $show) {
                Label("Everything", image: KoreIcon.asset("Layers", size: 16)).tag(Self.everything)
                Label("Notes", image: KoreIcon.asset("Note", size: 16)).tag(Self.notes)
                Label("No type", image: KoreIcon.asset("Circle", size: 16)).tag(Self.noType)
            }
            .pickerStyle(.inline)
            if !store.types.isEmpty {
                Picker("Types", selection: $show) {
                    ForEach(store.types, id: \.key) { type in
                        Text(type.name).badge(store.noteCount(ofType: type.key)).tag(Self.typePrefix + type.key)
                    }
                }
                .pickerStyle(.inline)
            }
            if !kinds.isEmpty {
                Picker("Files", selection: $show) {
                    ForEach(kinds) { kind in
                        Label(kind.title, image: KoreIcon.asset(kind.icon, size: 16)).tag(Self.filePrefix + kind.rawValue)
                    }
                }
                .pickerStyle(.inline)
            }
        } label: {
            HStack(spacing: MacTokens.space1) {
                Text(label)
                KoreIcon(name: "ChevronDown", size: 12)
            }
            .font(MacTokens.font(MacTokens.textXs, .medium))
            .foregroundStyle(show == Self.everything ? MacTokens.textSecondary : MacTokens.text)
            .padding(.horizontal, MacTokens.space3)
            .frame(height: 28)
            .background(Capsule().fill(MacTokens.surfaceHover))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Show")
    }

    private var label: String {
        switch show {
        case Self.notes: return "Notes"
        case Self.noType: return "No type"
        case let value where value.hasPrefix(Self.typePrefix):
            return store.type(String(value.dropFirst(Self.typePrefix.count)))?.name ?? "Show"
        case let value where value.hasPrefix(Self.filePrefix):
            return VaultFile.Kind(rawValue: String(value.dropFirst(Self.filePrefix.count)))?.title ?? "Show"
        default: return "Show"
        }
    }
}

/// A note as a card: title and a few lines of its text, on the surface ramp.
/// A typed note's card carries its property chips under the title
/// (all-notes-grid.tsx `CardPropertyChips`).
struct NoteCard<Chips: View>: View {
    let note: NoteSummary
    @ViewBuilder var chips: Chips
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var hovering = false

    var body: some View {
        Button { session.openPath(note.path) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: MacTokens.space2) {
                    Text(note.displayTitle)
                        .font(MacTokens.font(MacTokens.textSm, .semibold))
                        .foregroundStyle(MacTokens.text)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if note.pinned {
                        KoreIcon(name: "Pin", size: 12).foregroundStyle(MacTokens.textMuted).padding(.top, 2)
                    }
                }
                chips
                if !note.preview.isEmpty {
                    Text(note.preview)
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                        .lineSpacing(2)
                        .lineLimit(8)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 10)
                }
                HStack(spacing: 6) {
                    TagChips(tags: store.noteTags[note.path] ?? [])
                    Spacer(minLength: 0)
                    Text(RelativeDay.recency(note.modified))
                        .font(MacTokens.font(MacTokens.text2xs))
                        .monospacedDigit()
                        .foregroundStyle(MacTokens.textMuted)
                }
                .padding(.top, 14)
            }
            .padding(MacTokens.space4)
            .modifier(GridCardSurface(hovering: hovering))
        }
        .buttonStyle(KorePress(scale: 0.99))
        .onHover { hovering = $0 }
        .contextMenu { NoteMenu(note: note) }
        // Onto a folder card, a folder tile or a sidebar folder: moves it there.
        .draggable(NoteDrag(path: note.path)) { Text(note.displayTitle).font(MacTokens.row).padding(MacTokens.space2) }
        .accessibilityIdentifier("note.card")
    }
}

extension NoteCard where Chips == EmptyView {
    init(note: NoteSummary) { self.init(note: note) { EmptyView() } }
}

/// Chips that wrap onto the next line instead of widening the card
/// (Tauri's `flex flex-wrap gap-1.5`).
struct ChipFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = Self.rows(subviews, width: width, spacing: spacing)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in Self.rows(subviews, width: bounds.width, spacing: spacing) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += min(size.width, bounds.width) + spacing
            }
            y += row.height + spacing
        }
    }

    /// Subviews in rows no wider than `width`; one wider than the row gets
    /// a row of its own and is offered the row's width (a text truncates).
    static func rows(_ subviews: Subviews, width: CGFloat, spacing: CGFloat) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let w = min(size.width, width)
            if let last = rows.last, !last.items.isEmpty, last.width + spacing + w <= width {
                rows[rows.count - 1] = (last.items + [index], last.width + spacing + w, max(last.height, size.height))
            } else {
                rows.append(([index], w, size.height))
            }
        }
        return rows
    }
}

/// A grid card's surface (grid-card-classes.ts): the page's surface one
/// step above the sunken ground, no border, a soft shadow that lifts a tier
/// on hover.
struct GridCardSurface: ViewModifier {
    let hovering: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        // minWidth 0: a card is its column's width whatever it holds; what
        // won't fit is clipped by the card, never widens it past the column.
        content
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
            // The card's content is clipped to it, its shadow is not: clipped
            // after the background, the lift never showed outside the card.
            .clipShape(shape)
            // The resting shadow stays put and the lifted one fades in over
            // it: only an opacity moves, never a blur radius redrawn per frame.
            .background {
                ZStack {
                    shape.fill(MacTokens.surface)
                        .shadow(color: .black.opacity(0.1), radius: 8, y: 4)
                        .opacity(hovering ? 1 : 0)
                    shape.fill(MacTokens.surface)
                        .shadow(color: .black.opacity(0.05), radius: 1.5, y: 1)
                }
                .animation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.15), value: hovering)
            }
            .contentShape(shape)
    }
}

/// A file in a folder's grid (folder-files.tsx FileCard): its picture or its
/// kind's glyph on a 16:10 cover, the name, then its kind and size.
struct FileCard: View {
    let file: VaultFile
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var hovering = false
    @State private var picture: NSImage?

    private var name: String {
        switch file.kind {
        case .base: BaseFile.displayName(file.path)
        case .canvas: CanvasDocument.displayName(file.path)
        default: file.name
        }
    }

    private var kindLabel: String {
        switch file.kind {
        case .base: "Base"
        case .canvas: "Canvas"
        default: (file.path as NSString).pathExtension.isEmpty ? "File" : (file.path as NSString).pathExtension.uppercased()
        }
    }

    var body: some View {
        Button { session.openPath(file.path) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Rectangle()
                    .fill(picture == nil ? Color.clear : MacTokens.surfaceHover)
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .overlay {
                        if let picture {
                            Image(nsImage: picture).resizable().scaledToFill()
                        } else {
                            KoreIcon(name: file.kind.icon, size: 40).foregroundStyle(MacTokens.textMuted)
                        }
                    }
                    .clipped()
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(MacTokens.font(MacTokens.textSm, .semibold)).foregroundStyle(MacTokens.text).lineLimit(1)
                    Text("\(kindLabel) · \(ByteCountFormatter.string(fromByteCount: Int64(file.bytes), countStyle: .file))")
                        .font(MacTokens.font(MacTokens.text2xs)).monospacedDigit().foregroundStyle(MacTokens.textSecondary)
                }
                .padding(.horizontal, MacTokens.space4)
                .padding(.vertical, MacTokens.space3)
            }
            .modifier(GridCardSurface(hovering: hovering))
        }
        .buttonStyle(KorePress(scale: 0.99))
        .onHover { hovering = $0 }
        .task(id: file) {
            picture = nil
            guard file.kind == .image else { return }
            let url = store.vault.url(for: file.path)
            let thumb = await CardThumbnails.shared.image(url, file: file)
            guard !Task.isCancelled else { return }
            picture = thumb.map { NSImage(cgImage: $0, size: .zero) }
        }
    }
}

/// One decode at a time across panes. A card scrolled out of view while
/// queued drops its request before opening the file.
private actor CardThumbnails {
    static let shared = CardThumbnails()
    private let cache = NSCache<NSString, CGImage>()

    private init() { cache.totalCostLimit = 32 * 1024 * 1024 }

    func image(_ url: URL, file: VaultFile) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let key = "\(file.modified.timeIntervalSinceReferenceDate):\(file.bytes):\(url.path)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 640]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }
}

/// Cards dealt left to right into as many columns as fit at 240 pt and up,
/// each column as tall as what its cards show (all-notes-grid.tsx dealIntoColumns).
struct CardColumns<Item: Identifiable, Card: View>: View {
    let items: [Item]
    @ViewBuilder let card: (Item) -> Card
    @State private var count = 3

    var body: some View {
        HStack(alignment: .top, spacing: MacTokens.space4) {
            ForEach(0..<count, id: \.self) { column in
                LazyVStack(spacing: MacTokens.space4) {
                    ForEach(stride(from: column, to: items.count, by: count).map { items[$0] }) { card($0) }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .top)
            }
        }
        .onGeometryChange(for: Int.self) {
            max(1, Int(($0.size.width + MacTokens.space4) / (240 + MacTokens.space4)))
        } action: { count = $0 }
    }
}

/// A folder's grid: its notes, then its files.
enum FolderCardItem: Identifiable {
    case note(NoteSummary), file(VaultFile)
    var id: String { switch self { case .note(let n): "n" + n.path; case .file(let f): "f" + f.path } }

    static func all(_ notes: [NoteSummary], _ files: [VaultFile]) -> [FolderCardItem] { notes.map(note) + files.map(file) }

    @ViewBuilder var card: some View {
        switch self {
        case .note(let note): NoteCard(note: note)
        case .file(let file): FileCard(file: file)
        }
    }
}

/// A subfolder on its parent's page.
struct FolderTile: View {
    let folder: String
    let count: Int
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        Button { session.go(.folder(folder)) } label: {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: "Folder", size: 20).foregroundStyle(MacTokens.textSecondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text((folder as NSString).lastPathComponent)
                        .font(MacTokens.font(MacTokens.textSm, .medium))
                        .foregroundStyle(MacTokens.text)
                        .lineLimit(1)
                    Text(count == 1 ? "1 note" : "\(count) notes")
                        .font(MacTokens.font(MacTokens.text2xs))
                        .foregroundStyle(MacTokens.textMuted)
                }
                Spacer(minLength: 0)
            }
            .padding(MacTokens.space3)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
    }
}

/// A note's right-click menu.
struct NoteMenu: View {
    let note: NoteSummary
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MenuItems(items: Self.actions(note, store: store, session: session, openWindow: { openWindow(id: "note", value: $0) }))
    }

    /// The note's context menu (note-context-menu), for SwiftUI and AppKit rows alike.
    static func actions(_ note: NoteSummary, store: VaultStore, session: MacSession, openWindow: @escaping (String) -> Void) -> [MenuAction] {
        let locked = FileActions.isPrivate(note, store: store)
        return [
            .button("Open") { session.openPath(note.path) },
            .button("Open in New Tab") { session.newTab(.note(note.path)) },
            .button("Open to the Right") { session.openToTheRight(.note(note.path)) },
            .button("Open in New Window") { openWindow(note.path) },
            .button(note.pinned ? "Unpin" : "Pin") { Task { await store.setPinned(!note.pinned, note: note) } },
            .divider,
            .button("Rename…") { FileActions.rename(note, store: store, session: session) },
            .moveTo(current: note.folder, store: store) { FileActions.move(note, to: $0, store: store, session: session) },
            .divider,
            .button(locked ? "Make not private" : "Make private") { FileActions.setPrivate(!locked, note, store: store, session: session) },
            .button("Attach file…") { FileActions.attach(to: note, store: store, session: session) },
            .divider,
            .button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.vault.url(for: note.path)]) },
            .button("Copy link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("[[\(note.displayTitle)]]", forType: .string)
            },
            .button("Copy deep link") { FileActions.copyDeepLink(note) },
            .button("Copy note path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(store.vault.url(for: note.path).path, forType: .string)
            },
            .button("Export as HTML…") { FileActions.exportHTML(note, store: store) },
            .divider,
            .button("Move to Trash", destructive: true) { Task { _ = try? await store.trash(note) } },
        ]
    }
}

/// The page's own filter: a small search pill.
struct FilterField: View {
    @Binding var text: String
    var placeholder = "Filter notes"
    var width: CGFloat = 176

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            KoreIcon(name: "Search", size: 14).foregroundStyle(MacTokens.textMuted)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(MacTokens.font(MacTokens.textXs))
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(width: width, height: 28)
        .background(Capsule().fill(MacTokens.surfaceHover))
    }
}

/// List or cards (`mobile/layout-toggle.tsx`'s Mac twin): two round icons in a pill.
struct LayoutToggle: View {
    @Binding var layout: String
    var icons: (String, String) = ("List", "LayoutGrid")
    var values: (String, String) = ("list", "cards")

    var body: some View {
        HStack(spacing: 2) {
            option(values.0, icon: icons.0, help: values.0.capitalized)
            option(values.1, icon: icons.1, help: values.1.capitalized)
        }
        .padding(2)
        .background(Capsule().fill(MacTokens.surfaceHover))
    }

    private func option(_ value: String, icon: String, help: String) -> some View {
        Button { withAnimation(MacTokens.snappy) { layout = value } } label: {
            KoreIcon(name: icon, size: 14)
                .foregroundStyle(layout == value ? MacTokens.text : MacTokens.textMuted)
                .frame(width: 26, height: 24)
                .background(Capsule().fill(layout == value ? MacTokens.surface : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .iconHelp(help)
    }
}

/// A quiet empty page: one icon, a line, a hint.
struct EmptyState: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: MacTokens.space3) {
            KoreIcon(name: icon, size: 40).foregroundStyle(MacTokens.textMuted)
            Text(title).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.textSecondary)
            Text(detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, MacTokens.space12)
    }
}

/// "Today", "Yesterday", a weekday this week, else a short date.
enum RelativeDay {
    /// Kore's recency label (`formatRecencyLabel`): `6:21pm` today,
    /// Yesterday, `Dec 9` this year, `Dec 9, 2025` before.
    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mma"
        return f
    }()

    static func recency(_ date: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return DateDisplay.time(date) }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        if cal.component(.year, from: date) == cal.component(.year, from: now) { return date.formatted(.dateTime.month(.abbreviated).day()) }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    static func label(_ date: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        if let days = cal.dateComponents([.day], from: date, to: now).day, days < 7 { return date.formatted(.dateTime.weekday(.wide)) }
        if cal.component(.year, from: date) == cal.component(.year, from: now) { return date.formatted(.dateTime.month(.abbreviated).day()) }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }
}
