import SwiftUI

/// The Tauri Mac sidebar (components/sidebar): the primary destinations as
/// one row of round buttons, then the shelves (Pinned, Types, Folders, Tags).
/// Rows are Kore's rounded rows: no dividers, the selected row a step in the
/// surface ramp, never a coloured slab.
struct Sidebar: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var tags: [TagCount] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacTokens.space5) {
                NavRow()
                pinned
                types
                folders
                tagShelf
            }
            .padding(.horizontal, MacTokens.space3)
            .padding(.vertical, MacTokens.space2)
            // Rows take the column's width and truncate, so a narrow column
            // never clips them from the leading edge.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .task(id: store.revision) { tags = await store.tags() ?? [] }
    }

    // MARK: Shelves

    private var pinnedNotes: [NoteSummary] { store.notes.filter(\.pinned) }

    @ViewBuilder private var pinned: some View {
        let pins = store.shownPins
        if !pins.isEmpty || !pinnedNotes.isEmpty {
            Shelf(title: "Pinned") {
                ForEach(pins) { pin in
                    switch pin.kind {
                    case .folder:
                        SidebarRow(icon: "Folder", label: pin.label ?? (pin.target as NSString).lastPathComponent,
                                   active: session.route == .folder(pin.target)) { session.go(.folder(pin.target)) }
                    case .type:
                        let type = store.type(pin.target)
                        SidebarRow(icon: type?.symbol ?? "Layers", glyph: type?.glyph, label: pin.label ?? type?.name ?? pin.target,
                                   active: session.route == .type(pin.target)) { session.go(.type(pin.target)) }
                    }
                }
                ForEach(pinnedNotes) { note in
                    SidebarRow(icon: "Note", label: note.displayTitle, active: session.route == .note(note.path)) { session.go(.note(note.path)) }
                }
            }
        }
    }

    @ViewBuilder private var types: some View {
        if !store.types.isEmpty {
            Shelf(title: "Types") {
                ForEach(store.types) { type in
                    SidebarRow(icon: type.symbol ?? "Layers", glyph: type.glyph, label: type.name,
                               active: session.route == .type(type.key)) { session.go(.type(type.key)) }
                }
            }
        }
    }

    private var folders: some View {
        Shelf(title: "Folders") {
            FolderTree(parent: "", depth: 0, children: FolderTree.index(store.notes))
        }
    }

    @ViewBuilder private var tagShelf: some View {
        let shown = tags.filter { !store.types.map(\.tag).contains($0.tag.lowercased()) }.prefix(30)
        if !shown.isEmpty {
            Shelf(title: "Tags") {
                ForEach(Array(shown)) { tag in
                    SidebarRow(icon: "Hash", label: tag.tag, count: tag.count, active: session.route == .tag(tag.tag)) { session.go(.tag(tag.tag)) }
                }
            }
        }
    }
}

/// Daily notes, All notes, Tasks: round glass buttons, as the Home row.
private struct NavRow: View {
    @Environment(MacSession.self) private var session

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            button("Pencil", "Daily notes  ⌘D", active: session.route.isDaily) { session.go(.today) }
            button("Note", "All notes  ⌘⇧A", active: session.route == .allNotes || isNote) { session.go(.allNotes) }
            button("Checklist", "Tasks  ⌘⇧T", active: session.route == .tasks) { session.go(.tasks) }
            Spacer()
        }
        .padding(.horizontal, MacTokens.space1)
    }

    private var isNote: Bool { if case .note = session.route { true } else { false } }

    private func button(_ icon: String, _ help: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            KoreIcon(name: icon)
                .foregroundStyle(active ? MacTokens.text : MacTokens.textSecondary)
                .frame(width: 32, height: 32)
                .background(Circle().fill(active ? MacTokens.surfaceActive : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .help(help)
    }
}

/// A shelf: a muted label and its rows, folding on a click of the label.
struct Shelf<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @AppStorage private var open: Bool

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
        _open = AppStorage(wrappedValue: true, "kore.mac.shelf.\(title)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button { withAnimation(MacTokens.swift) { open.toggle() } } label: {
                HStack(spacing: MacTokens.space1) {
                    Text(title)
                        .font(MacTokens.font(MacTokens.text2xs, .medium))
                        .foregroundStyle(MacTokens.textMuted)
                    KoreIcon(name: open ? "ChevronDown" : "ChevronRight", size: 12)
                        .foregroundStyle(MacTokens.textMuted)
                        .opacity(0.8)
                    Spacer()
                }
                .padding(.horizontal, MacTokens.space2)
                .frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open { content }
        }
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
                    if let glyph { Text(glyph).font(.system(size: 13)) } else { KoreIcon(name: icon) }
                }
                .frame(width: MacTokens.sidebarIcon, height: MacTokens.sidebarIcon)
                .foregroundStyle(active ? MacTokens.text : MacTokens.textSecondary)
                Text(label)
                    .font(MacTokens.font(MacTokens.textXs, active ? .medium : .regular))
                    .foregroundStyle(active ? MacTokens.text : MacTokens.textSecondary)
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
            .padding(.trailing, MacTokens.space2)
            .frame(height: MacTokens.sidebarRow)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                .fill(active ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// The folder tree, built from the notes' folders (hidden and Kore folders out).
struct FolderTree: View {
    let parent: String
    let depth: Int
    let children: [String: [String]]
    @Environment(MacSession.self) private var session

    var body: some View {
        ForEach(children[parent] ?? [], id: \.self) { folder in
            FolderBranch(folder: folder, depth: depth, children: children)
        }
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
    @Environment(MacSession.self) private var session
    @AppStorage private var open: Bool

    init(folder: String, depth: Int, children: [String: [String]]) {
        self.folder = folder
        self.depth = depth
        self.children = children
        _open = AppStorage(wrappedValue: false, "kore.mac.folderOpen.\(folder)")
    }

    var body: some View {
        let hasChildren = !(children[folder] ?? []).isEmpty
        SidebarRow(icon: open && hasChildren ? "FolderOpen" : "Folder", label: (folder as NSString).lastPathComponent,
                   depth: depth, active: session.route == .folder(folder)) {
            session.go(.folder(folder))
            if hasChildren { withAnimation(MacTokens.swift) { open = true } }
        }
        .contextMenu {
            if hasChildren { Button(open ? "Collapse" : "Expand") { open.toggle() } }
        }
        if open && hasChildren {
            FolderTree(parent: folder, depth: depth + 1, children: children)
        }
    }
}
