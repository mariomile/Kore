import SwiftUI

/// All notes, a folder, a type or a tag: Tauri's notes page (all-notes/,
/// folders/) on the Mac. A one-line title, then the notes as rows or cards,
/// newest first; a folder shows its subfolders first.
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
    @State private var tagged: [NoteSummary] = []
    @State private var filter = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacTokens.space6) {
                header
                if case .folder(let folder) = scope { subfolders(of: folder) }
                if notes.isEmpty && store.loaded {
                    EmptyState(icon: "Notes", title: "No notes here yet", detail: "Notes you write in this place show up here.")
                } else if layout == "cards" {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: MacTokens.space4)], spacing: MacTokens.space4) {
                        ForEach(notes) { NoteCard(note: $0) }
                    }
                } else {
                    LazyVStack(spacing: 2) {
                        ForEach(notes) { NoteRow(note: $0, showsFolder: showsFolder) }
                    }
                }
            }
            .padding(.horizontal, MacTokens.space8)
            .padding(.vertical, MacTokens.space6)
            .frame(maxWidth: 960)
            .frame(maxWidth: .infinity)
        }
        .task(id: scope) {
            if case .tag(let tag) = scope { tagged = await store.notes(tagged: tag) }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: MacTokens.space3) {
            HStack(spacing: MacTokens.space2) {
                ForEach(Array(titleParts.enumerated()), id: \.offset) { i, part in
                    if i > 0 { KoreIcon(name: "ChevronRight", size: 14).foregroundStyle(MacTokens.textMuted) }
                    Text(part)
                        .font(MacTokens.font(MacTokens.textSubject, .semibold))
                        .foregroundStyle(i == titleParts.count - 1 ? MacTokens.text : MacTokens.textMuted)
                        .lineLimit(1)
                }
            }
            Text("\(notes.count)")
                .font(MacTokens.font(MacTokens.textSm))
                .foregroundStyle(MacTokens.textMuted)
                .monospacedDigit()
            Spacer()
            FilterField(text: $filter)
            LayoutToggle(layout: $layout)
        }
    }

    private var titleParts: [String] {
        switch scope {
        case .all: ["All notes"]
        case .folder(let f): f.split(separator: "/").map(String.init)
        case .type(let key): [store.type(key)?.name ?? key]
        case .tag(let tag): ["#" + tag]
        }
    }

    private var showsFolder: Bool { if case .folder = scope { false } else { true } }

    private var scoped: [NoteSummary] {
        switch scope {
        case .all: store.notes
        case .folder(let folder): store.notes.filter { $0.folder == folder }
        case .type(let key): store.notes(ofType: key)
        case .tag: tagged
        }
    }

    private var notes: [NoteSummary] {
        let q = filter.trimmingCharacters(in: .whitespaces)
        let list = q.isEmpty ? scoped : scoped.filter { $0.matches(q) }
        return list.sorted { $0.modified > $1.modified }
    }

    @ViewBuilder private func subfolders(of folder: String) -> some View {
        let children = FolderTree.index(store.notes)[folder] ?? []
        if !children.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 220), spacing: MacTokens.space3)], alignment: .leading, spacing: MacTokens.space3) {
                ForEach(children, id: \.self) { child in
                    FolderTile(folder: child, count: store.notes.filter { $0.folder == child || $0.folder.hasPrefix(child + "/") }.count)
                }
            }
        }
    }
}

/// A note as a rounded row: title, one line of preview, folder and date.
struct NoteRow: View {
    let note: NoteSummary
    var showsFolder = true
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var hovering = false

    var body: some View {
        Button { session.go(.note(note.path)) } label: {
            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.displayTitle)
                        .font(MacTokens.font(MacTokens.textSm, .medium))
                        .foregroundStyle(MacTokens.text)
                        .lineLimit(1)
                    if !note.preview.isEmpty {
                        Text(note.preview)
                            .font(MacTokens.font(MacTokens.textXs))
                            .foregroundStyle(MacTokens.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: MacTokens.space4)
                if showsFolder && !note.folder.isEmpty {
                    Text((note.folder as NSString).lastPathComponent)
                        .font(MacTokens.font(MacTokens.text2xs))
                        .foregroundStyle(MacTokens.textMuted)
                        .lineLimit(1)
                }
                Text(RelativeDay.label(note.modified))
                    .font(MacTokens.font(MacTokens.text2xs))
                    .foregroundStyle(MacTokens.textMuted)
                    .monospacedDigit()
                    .frame(minWidth: 56, alignment: .trailing)
            }
            .padding(.horizontal, MacTokens.space3)
            .padding(.vertical, MacTokens.space2)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu { NoteMenu(note: note) }
        .draggable(note.path)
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

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            KoreIcon(name: "Search", size: 14).foregroundStyle(MacTokens.textMuted)
            TextField("Filter", text: $text)
                .textFieldStyle(.plain)
                .font(MacTokens.font(MacTokens.textXs))
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(width: 180, height: 28)
        .background(Capsule().fill(MacTokens.surfaceHover))
    }
}

/// List or cards (`mobile/layout-toggle.tsx`'s Mac twin): two round icons in a pill.
struct LayoutToggle: View {
    @Binding var layout: String

    var body: some View {
        HStack(spacing: 2) {
            option("list", icon: "List", help: "List")
            option("cards", icon: "LayoutGrid", help: "Cards")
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
    static func label(_ date: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        if let days = cal.dateComponents([.day], from: date, to: now).day, days < 7 { return date.formatted(.dateTime.weekday(.wide)) }
        if cal.component(.year, from: date) == cal.component(.year, from: now) { return date.formatted(.dateTime.month(.abbreviated).day()) }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }
}
