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
    @State private var tagged: [NoteSummary] = []
    @State private var filter = ""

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
            if notes.isEmpty && store.loaded {
                EmptyState(icon: "Notes", title: "No notes here yet", detail: "Notes you write in this place show up here.")
                Spacer()
            } else if layout == "cards" {
                ScrollView {
                    if case .folder(let folder) = scope { subfolders(of: folder).padding(.bottom, MacTokens.space4) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: MacTokens.space4)], spacing: MacTokens.space4) {
                        ForEach(notes) { NoteCard(note: $0) }
                    }
                    .padding(.horizontal, NotesTable.inset)
                    .padding(.vertical, MacTokens.space4)
                }
            } else {
                NotesTable(notes: notes, folders: subfolderList)
            }
        }
        .task(id: scope) {
            if case .tag(let tag) = scope { tagged = await store.notes(tagged: tag) }
        }
    }

    @ViewBuilder private var toolbar: some View {
        HStack(spacing: MacTokens.space2) {
            if case .folder = scope {
                FilterField(text: $filter)
            } else {
                Text(title)
                    .font(MacTokens.font(MacTokens.textBase, .semibold))
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(1)
                    .padding(.trailing, MacTokens.space2)
            }
            SortMenu(sort: $sort)
            Spacer(minLength: MacTokens.space2)
            LayoutToggle(layout: $layout)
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
        // Tauri's All notes is every non-daily note.
        case .all: store.notes.filter { store.daily.date(of: $0.path) == nil }
        case .folder(let folder): store.notes.filter { $0.folder == folder }
        case .type(let key): store.notes(ofType: key)
        case .tag: tagged
        }
    }

    private var notes: [NoteSummary] {
        let q = filter.trimmingCharacters(in: .whitespaces)
        let list = q.isEmpty ? scoped : scoped.filter { $0.matches(q) }
        if sort == "title" { return list.sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending } }
        return list.sorted { $0.modified > $1.modified }
    }

    private var subfolderList: [String] {
        if case .folder(let folder) = scope { return FolderTree.index(store.notes)[folder] ?? [] }
        return []
    }

    @ViewBuilder private func subfolders(of folder: String) -> some View {
        let children = FolderTree.index(store.notes)[folder] ?? []
        if !children.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 220), spacing: MacTokens.space3)], alignment: .leading, spacing: MacTokens.space3) {
                ForEach(children, id: \.self) { child in
                    FolderTile(folder: child, count: store.notes.filter { $0.folder == child || $0.folder.hasPrefix(child + "/") }.count)
                }
            }
            .padding(.horizontal, NotesTable.inset)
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
    static let inset: CGFloat = 48
    static let trailing: CGFloat = 28

    var body: some View {
        GeometryReader { geo in
            table.environment(\.notesGrid, NotesGrid(width: geo.size.width))
        }
    }

    private var table: some View {
        VStack(spacing: 0) {
            NotesTable.columns(subject: Text("Subject"), snippet: Text("Snippet"), types: Text("Types"), updated: Text("Updated"))
                .font(MacTokens.font(MacTokens.textXs, .medium))
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.vertical, MacTokens.space3)
            Rectangle().fill(MacTokens.border).frame(height: 1)
            // A List, not a lazy stack: AppKit's table reuses its rows, so a
            // 5,000-note vault scrolls at the cost of the rows on screen.
            List {
                ForEach(folders, id: \.self) { folder in
                    FolderTableRow(folder: folder, count: store.notes.filter { $0.folder == folder || $0.folder.hasPrefix(folder + "/") }.count)
                        .tableRow()
                }
                ForEach(notes) { note in
                    NoteTableRow(note: note).tableRow()
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 1)
            .contentMargins(.bottom, MacTokens.space6, for: .scrollContent)
            .scrollIndicators(.automatic)
        }
    }

    /// The grid every row follows (`ALL_NOTES_GRID`).
    static func columns<A: View, B: View, C: View, D: View>(subject: A, snippet: B, types: C, updated: D) -> some View {
        GridRow(subject: subject, snippet: snippet, types: types, updated: updated)
    }
}

private extension View {
    /// A row of Kore's table inside a List: edge to edge, no separator, no
    /// system highlight (the row draws its own hover and selection).
    func tableRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// Tauri's `grid-cols-[minmax(0,15rem)_minmax(0,1fr)_minmax(0,11rem)_6rem]`
/// with `gap-4 pl-12 pr-7`: the free width goes to subject and types in
/// equal shares up to their caps, and the snippet takes what is left, so a
/// narrow page keeps titles readable and drops the snippet first.
struct NotesGrid {
    var subject: CGFloat = 240
    var snippet: CGFloat = 0
    var types: CGFloat = 176
    static let updated: CGFloat = 96
    static let gap: CGFloat = 16

    init() {}
    init(width: CGFloat) {
        let free = max(0, width - NotesTable.inset - NotesTable.trailing - NotesGrid.updated - 3 * NotesGrid.gap)
        let share = free / 2
        types = min(share, 176)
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
                .font(MacTokens.font(MacTokens.textXs, .medium))
                .foregroundStyle(selected ? MacTokens.accent : MacTokens.text)
                .lineLimit(1)
                .onTapGesture { session.go(.note(note.path)) },
            snippet: Text(note.preview)
                .font(MacTokens.font(MacTokens.textXs))
                .foregroundStyle(selected ? MacTokens.accent : MacTokens.textSecondary)
                .lineLimit(1),
            types: TagChips(tags: store.noteTags[note.path] ?? []),
            updated: Text(RelativeDay.recency(note.modified))
                .font(MacTokens.font(MacTokens.textXs))
                .foregroundStyle(MacTokens.textSecondary)
                .monospacedDigit()
        )
        .frame(height: 48)
        .background(selected ? MacTokens.accentSoft : hovering ? MacTokens.surfaceHover : .clear)
        .overlay(alignment: .leading) {
            Circle()
                .strokeBorder(MacTokens.accent, lineWidth: selected ? 0 : 1)
                .background(Circle().fill(selected ? MacTokens.accent : .clear))
                .frame(width: 8, height: 8)
                .frame(width: NotesTable.inset)
                .opacity(selected || hovering ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { session.go(.note(note.path)) }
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
                Text((folder as NSString).lastPathComponent).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text).lineLimit(1)
            },
            snippet: Text("\(count) note\(count == 1 ? "" : "s")").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted),
            types: EmptyView(),
            updated: EmptyView()
        )
        .frame(height: 48)
        .background(hovering ? MacTokens.surfaceHover : .clear)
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

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            ForEach(Array(tags.prefix(max)), id: \.self) { tag in
                let color = OptionColor.hashed(tag)
                Text(tag.split(separator: "/").last.map(String.init) ?? tag)
                    .font(MacTokens.font(MacTokens.text2xs, .medium))
                    .foregroundStyle(MacTokens.optionInk(color))
                    .lineLimit(1)
                    .padding(.horizontal, MacTokens.space2)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(MacTokens.optionWash(color)))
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

/// A note as a card: title and a few lines of its text, on the surface ramp.
struct NoteCard: View {
    let note: NoteSummary
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        Button { session.go(.note(note.path)) } label: {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                Text(note.displayTitle)
                    .font(MacTokens.font(MacTokens.textSm, .semibold))
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(2)
                Text(note.preview)
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textSecondary)
                    .lineLimit(5)
                Spacer(minLength: 0)
                Text(RelativeDay.label(note.modified))
                    .font(MacTokens.font(MacTokens.text2xs))
                    .foregroundStyle(MacTokens.textMuted)
            }
            .padding(MacTokens.space4)
            .frame(maxWidth: .infinity, minHeight: 148, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu { NoteMenu(note: note) }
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
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A note's right-click menu.
struct NoteMenu: View {
    let note: NoteSummary
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        Button("Open") { session.go(.note(note.path)) }
        Button(note.pinned ? "Unpin" : "Pin") { Task { await store.setPinned(!note.pinned, note: note) } }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.vault.url(for: note.path)]) }
        Button("Copy link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("[[\(note.displayTitle)]]", forType: .string)
        }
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
        Button { withAnimation(MacTokens.swift) { layout = value } } label: {
            KoreIcon(name: icon, size: 14)
                .foregroundStyle(layout == value ? MacTokens.text : MacTokens.textMuted)
                .frame(width: 26, height: 24)
                .background(Capsule().fill(layout == value ? MacTokens.surface : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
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
        if cal.isDateInToday(date) { return clock.string(from: date).lowercased() }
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
