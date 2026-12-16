import AppKit
import ImageIO
import SwiftUI

/// All notes, a folder, a type or a tag: Tauri's notes table
/// (all-notes/all-notes-table.tsx). A toolbar, then Subject, Snippet, Types
/// and Updated as columns under a hairline, newest first; a click picks a
/// row for the rail's preview, a click on its subject or a double click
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
    @State private var files: [VaultFile]

    init(scope: Scope) {
        self.scope = scope
        // A page opened again starts from what it showed last time (its
        // files, its tag's notes, its lists), so the first draw does no work.
        let kept = Self.kept[scope]
        _tagged = State(initialValue: kept?.tagged ?? [])
        _files = State(initialValue: kept?.allFiles ?? [])
    }

    /// Each scope's last lists, shared by every page showing it.
    @MainActor private static var kept: [Scope: Listing] = [:]

    /// The page's lists, worked out once per change of what they read: on a
    /// 5,000-note vault the filter and sort ran several times in every draw.
    private final class Listing {
        struct Key: Equatable {
            let scope: Scope, show: String, filter: String, sort: String
            let store: ObjectIdentifier, notes: Int, revision: Int, tags: Int
            let files: [VaultFile], tagged: Int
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
                              store: ObjectIdentifier(store), notes: store.notesVersion, revision: store.revision, tags: store.tagsRevision,
                              files: files, tagged: tagged.count)
        let listing = Self.kept[scope] ?? Listing()
        if listing.key != key {
            Self.kept[scope] = listing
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
            // Tauri lets a narrow page clip the toolbar's right end rather
            // than widen the page: the window's columns never move for it.
            toolbar
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, MacTokens.space6)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .frame(height: 56)
                .clipped()
            if notes.isEmpty && subfolderList.isEmpty && folderFiles.isEmpty && store.loaded {
                EmptyState(icon: "Notes", title: "No notes here yet", detail: "Notes you write in this place show up here.")
                Spacer()
            } else if layout == "cards" {
                // Tauri's grid: cards one step above the sunken ground, dealt
                // into columns so each is as tall as what it shows.
                ScrollView {
                    VStack(alignment: .leading, spacing: MacTokens.space4) {
                        if case .folder(let folder) = scope { subfolders(of: folder) }
                        CardColumns(notes: notes, files: folderFiles)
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
            if case .tag(let tag) = scope { tagged = await store.notes(tagged: tag) }
            if scope == .all || { if case .folder = scope { true } else { false } }() {
                let vault = store.vault
                files = await Task.detached(priority: .userInitiated) { vault.files() }.value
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
        case .folder(let folder): store.notes.filter { $0.folder == folder }
        case .type(let key): store.notes(ofType: key)
        case .tag: tagged
        }
    }

    /// All notes through the Show pill.
    private var shown: [NoteSummary] {
        let notes = store.undatedNotes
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
        if case .folder(let folder) = scope { return FolderTree.index(store.notes)[folder] ?? [] }
        return []
    }

    @ViewBuilder private func subfolders(of folder: String) -> some View {
        let children = subfolderList
        if !children.isEmpty {
            let tree = FolderTree.index(store.notes)
            // Tauri's card section: folders as folders, 13rem and up.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 208), spacing: MacTokens.space4)], alignment: .leading, spacing: MacTokens.space4) {
                ForEach(children, id: \.self) { child in
                    FolderCard(folder: child, notes: store.notes.filter { $0.folder == child || $0.folder.hasPrefix(child + "/") },
                               subfolders: tree[child]?.count ?? 0)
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

    /// The table's gutter (`pl-12`), where a row's select dot sits.
    /// Page content sits 32 from both page edges (design system §11).
    static let inset: CGFloat = MacTokens.pageGutter
    static let trailing: CGFloat = MacTokens.pageGutter

    var body: some View {
        GeometryReader { geo in
            table(NotesGrid(width: geo.size.width))
        }
    }

    /// A row of the table: a subfolder first, then the notes.
    private enum Entry: Identifiable {
        case folder(String, Int)
        case note(NoteSummary)
        var id: String {
            switch self {
            case .folder(let folder, _): "folder:" + folder
            case .note(let note): note.path
            }
        }
    }

    private func table(_ grid: NotesGrid) -> some View {
        let entries = folders.map { folder in
            Entry.folder(folder, store.notes.filter { $0.folder == folder || $0.folder.hasPrefix(folder + "/") }.count)
        } + notes.map(Entry.note)
        return VStack(spacing: 0) {
            NotesTable.columns(subject: Text("Subject"), snippet: Text("Snippet"), types: Text("Type"), updated: Text("Updated"))
                .font(MacTokens.meta)
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.vertical, MacTokens.space2)
            RowTable(items: entries, rowHeight: MacTokens.rowSingle, bottomInset: MacTokens.space6,
                     environment: { [session, store] row in
                         AnyView(row.environment(session).environment(store).environment(\.notesGrid, grid))
                     }) { entry in
                switch entry {
                case .folder(let folder, let count): FolderTableRow(folder: folder, count: count)
                case .note(let note): NoteTableRow(note: note)
                }
            }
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
struct NotesGrid {
    var subject: CGFloat = 240
    var snippet: CGFloat = 0
    var types: CGFloat = 176
    static let updated: CGFloat = 96
    static let gap: CGFloat = 16

    init() {}
    init(width: CGFloat) {
        let free = max(0, width - NotesTable.inset - NotesTable.trailing - NotesGrid.updated - 3 * NotesGrid.gap)
        // Titles first: the type column keeps what its chips need.
        types = min(free / 3, 176)
        subject = min(free - types, 240)
        snippet = max(0, free - types - subject)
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
            snippet.frame(minWidth: 0, maxWidth: grid.snippet, alignment: .leading).clipped()
            types.frame(width: grid.types, alignment: .trailing)
            updated.frame(width: NotesGrid.updated, alignment: .trailing)
        }
        .lineLimit(1)
        .padding(.leading, NotesTable.inset)
        .padding(.trailing, NotesTable.trailing)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One note in the table (all-notes-row.tsx).
private struct NoteTableRow: View {
    let note: NoteSummary
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var hovering = false

    var body: some View {
        let selected = session.previewPath == note.path
        NotesTable.columns(
            subject: Text(note.displayTitle)
                .font(MacTokens.row)
                .foregroundStyle(MacTokens.text)
                .lineLimit(1)
                .onTapGesture { session.openPath(note.path) },
            snippet: Text(note.preview)
                .font(MacTokens.row)
                .foregroundStyle(MacTokens.textSecondary)
                .lineLimit(1),
            types: TagChips(tags: store.noteTags[note.path] ?? [], neutral: true),
            updated: Text(RelativeDay.recency(note.modified))
                .font(MacTokens.meta)
                .foregroundStyle(MacTokens.textSecondary)
                .monospacedDigit()
        )
        .frame(height: MacTokens.rowSingle)
        // Selected and hover are tones, a pill 8 past the text (§4, §11).
        .background(RowPill(fill: selected ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { session.openPath(note.path) }
        .onTapGesture { session.previewPath = selected ? nil : note.path }
        .onHover { hovering = $0 }
        .contextMenu { NoteMenu(note: note) }
    }
}

/// A subfolder, first in its folder's table.
private struct FolderTableRow: View {
    let folder: String
    let count: Int
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        NotesTable.columns(
            subject: HStack(spacing: MacTokens.space2) {
                KoreIcon(name: "Folder", size: 16).foregroundStyle(MacTokens.textSecondary)
                Text((folder as NSString).lastPathComponent).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
            },
            snippet: Text("\(count) note\(count == 1 ? "" : "s")").font(MacTokens.row).foregroundStyle(MacTokens.textMuted),
            types: EmptyView(),
            updated: EmptyView()
        )
        .frame(height: MacTokens.rowSingle)
        .background(RowPill(fill: hovering ? MacTokens.surfaceHover : .clear))
        .contentShape(Rectangle())
        .onTapGesture { session.go(.folder(folder)) }
        .onHover { hovering = $0 }
    }
}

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
struct NoteCard: View {
    let note: NoteSummary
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
    }
}

/// A grid card's surface (grid-card-classes.ts): the page's surface one
/// step above the sunken ground, no border, a soft shadow that lifts a tier
/// on hover.
struct GridCardSurface: ViewModifier {
    let hovering: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(shape.fill(MacTokens.surface)
                .shadow(color: .black.opacity(hovering ? 0.1 : 0.05), radius: hovering ? 8 : 1.5, y: hovering ? 4 : 1))
            .clipShape(shape)
            .contentShape(shape)
            .animation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.15), value: hovering)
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
                ZStack {
                    if let picture {
                        Image(nsImage: picture).resizable().scaledToFill()
                    } else {
                        KoreIcon(name: file.kind.icon, size: 40).foregroundStyle(MacTokens.textMuted)
                    }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(16 / 10, contentMode: .fit)
                .background(picture == nil ? Color.clear : MacTokens.surfaceHover)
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
        .task(id: file.path) {
            guard file.kind == .image else { return }
            let url = store.vault.url(for: file.path)
            let thumb = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 640] as CFDictionary)
            }.value
            picture = thumb.map { NSImage(cgImage: $0, size: .zero) }
        }
    }
}

/// The notes, then the files, dealt left to right into as many columns as
/// fit at 240 pt and up (all-notes-grid.tsx dealIntoColumns).
struct CardColumns: View {
    let notes: [NoteSummary]
    var files: [VaultFile] = []
    @State private var width: CGFloat = 900

    private enum Item: Identifiable {
        case note(NoteSummary), file(VaultFile)
        var id: String { switch self { case .note(let n): "n" + n.path; case .file(let f): "f" + f.path } }
    }

    var body: some View {
        let count = max(1, Int((width + MacTokens.space4) / (240 + MacTokens.space4)))
        let items = notes.map(Item.note) + files.map(Item.file)
        HStack(alignment: .top, spacing: MacTokens.space4) {
            ForEach(0..<count, id: \.self) { column in
                LazyVStack(spacing: MacTokens.space4) {
                    ForEach(Array(stride(from: column, to: items.count, by: count)), id: \.self) { i in
                        switch items[i] {
                        case .note(let note): NoteCard(note: note)
                        case .file(let file): FileCard(file: file)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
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
        Button("Open") { session.openPath(note.path) }
        Button("Open in New Tab") { session.newTab(.note(note.path)) }
        Button("Open in New Window") { openWindow(id: "note", value: note.path) }
        Button(note.pinned ? "Unpin" : "Pin") { Task { await store.setPinned(!note.pinned, note: note) } }
        Divider()
        Button("Rename…") { FileActions.rename(note, store: store, session: session) }
        MoveToMenu(current: note.folder) { FileActions.move(note, to: $0, store: store, session: session) }
        Divider()
        let locked = FileActions.isPrivate(note, store: store)
        Button(locked ? "Make not private" : "Make private") { FileActions.setPrivate(!locked, note, store: store, session: session) }
        Button("Attach file…") { FileActions.attach(to: note, store: store, session: session) }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.vault.url(for: note.path)]) }
        Button("Copy link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("[[\(note.displayTitle)]]", forType: .string)
        }
        Button("Copy deep link") { FileActions.copyDeepLink(note) }
        Button("Export as HTML…") { FileActions.exportHTML(note, store: store) }
        Divider()
        Button("Move to Trash", role: .destructive) { Task { _ = try? await store.trash(note) } }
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
        .help(help)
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
