import SwiftUI

/// A value a search filter can take: a tag, a folder, a type.
struct SearchChoice: Hashable {
    let value: String
    let title: String
    let icon: String
    var glyph: String?
    /// How many notes it holds, or the folder it is in.
    var detail = ""

    private static let shown = 50

    /// What the filter being typed can take, narrowed by what is typed of it.
    static func of(_ filter: PendingFilter, tags: [TagCount], folders: FolderTree?, types: [NoteType]) -> [SearchChoice] {
        let typed = filter.partial
        func fits(_ name: String) -> Bool { typed.isEmpty || name.localizedStandardContains(typed) }
        switch filter.kind {
        case .tag:
            return tags.lazy.filter { fits($0.tag) }.prefix(shown)
                .map { SearchChoice(value: $0.tag, title: $0.tag, icon: "Hash", detail: $0.count.formatted()) }
        case .folder:
            guard let folders else { return [] }
            let paths = typed.isEmpty ? folders.nested().map(\.path) : folders.search(typed, limit: shown)
            return paths.prefix(shown).map { path in
                let parent = (path as NSString).deletingLastPathComponent
                return SearchChoice(value: path, title: FolderTree.name(of: path), icon: "Folder", detail: parent.isEmpty ? "" : FolderTree.breadcrumb(parent))
            }
        case .type:
            return types.filter { fits($0.name) }.map { type in
                // Kore keeps types as `type/…` tags; the filter says the name alone.
                let key = type.key.hasPrefix("type/") ? String(type.key.dropFirst("type/".count)) : type.key
                return SearchChoice(value: key, title: type.name, icon: type.symbol ?? "Note", glyph: type.glyph)
            }
        }
    }
}

extension PendingFilter.Kind {
    /// The name over its values.
    var heading: String {
        switch self {
        case .tag: "Tags"
        case .folder: "Folders"
        case .type: "Type is"
        }
    }
}

extension AttributedString {
    /// The words searched, on the accent's soft tone, as the editor's Find marks them.
    func marking(_ words: [String]) -> AttributedString {
        guard !words.isEmpty else { return self }
        var out = self
        for found in SearchHelp.marks(in: String(characters), words: words) {
            if let range = Range<AttributedString.Index>(found, in: out) { out[range].backgroundColor = MacTokens.accentSoft }
        }
        return out
    }
}

/// A row of the palette: a note on two lines, anything else on one.
struct QuickRow: View {
    let row: QuickOpen.Row
    let words: [String]
    let front: PaletteCommand.FrontNote
    let selected: Bool
    let selection: Namespace.ID
    /// Drops a saved search from its own row.
    let remove: (SavedSearch) -> Void
    @Environment(VaultStore.self) private var store
    @State private var hovering = false

    /// A daily note reads as Kore's day label (`Sat, December 12th, 2026`).
    static func title(_ note: NoteSummary) -> String {
        guard let day = NoteSummary.day(titled: note.title) else { return note.title }
        return DayHeader.label(day)
    }

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            switch row {
            case .note(let note):
                noteIcon(note)
                VStack(alignment: .leading, spacing: 2) {
                    Text(AttributedString(Self.title(note)).marking(words)).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                    let line = secondLine(note)
                    if !line.characters.isEmpty {
                        Text(line).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                    }
                }
                Spacer(minLength: MacTokens.space2)
                trailing(RelativeDay.recency(note.modified))
            case .page(let page):
                icon(page.symbol)
                title(page.name)
            case .view(let hit):
                icon(hit.view.noteLayout.icon)
                title(hit.view.name)
                trailing(hit.type.name)
            case .command(let command):
                icon(command.icon)
                title(command.title(on: front))
                if let detail = command.detail { trailing(detail) }
            case .choice(let choice):
                if let glyph = choice.glyph { Text(glyph).font(.system(size: 14)).frame(width: 16) } else { icon(choice.icon) }
                title(choice.title)
                trailing(choice.detail)
            case .saved(let search):
                icon("Sym-bookmark")
                title(search.query)
                Button { remove(search) } label: {
                    KoreIcon(name: "Close", size: 12)
                        .foregroundStyle(MacTokens.textSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.korePlain)
                .opacity(selected || hovering ? 1 : 0)
                .iconHelp("Remove saved search “\(search.query)”")
            case .create(let name):
                icon("NotePlus")
                title("Create “\(name)”")
            case .save(let words):
                icon("Sym-bookmark")
                title("Save search “\(words)”")
            }
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(height: height)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(MacTokens.surfaceActive)
                    .matchedGeometryEffect(id: "selection", in: selection)
            }
        }
        .contentShape(Rectangle())
        // SwiftUI's own hover never fired on these rows on macOS 27.3, with the pointer resting on one.
        .onPointer { hovering = $0 }
    }

    private var height: CGFloat {
        if case .note = row { MacTokens.rowDouble + MacTokens.space1 } else { MacTokens.rowSingle + MacTokens.space1 }
    }

    @ViewBuilder private func noteIcon(_ note: NoteSummary) -> some View {
        if NoteSummary.day(titled: note.title) != nil {
            icon("CalendarDays")
        } else if let type = store.types(of: note.path).first {
            TypeGlyph(type: type, size: 16, tint: selected ? MacTokens.text : MacTokens.textSecondary).frame(width: 16)
        } else {
            icon("Note")
        }
    }

    private func icon(_ name: String) -> some View {
        KoreIcon(name: name, size: 16).foregroundStyle(selected ? MacTokens.text : MacTokens.textSecondary)
    }

    private func title(_ words: String) -> some View {
        Text(words).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func trailing(_ words: String) -> some View {
        Text(words).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).monospacedDigit().lineLimit(1).truncationMode(.head)
    }

    /// Where the note lives, then the sentence that says the words, when one does.
    private func secondLine(_ note: NoteSummary) -> AttributedString {
        let place = NotePlace.detail(path: note.path, typeName: nil)
        guard !words.isEmpty else { return AttributedString(place ?? "") }
        let preview = PreviewLine.withoutTags(note.preview)
        guard let first = SearchHelp.marks(in: preview, words: words).first else { return AttributedString(place ?? "") }
        let said = SearchHelp.opening(of: preview, at: first)
        return AttributedString(place.map { $0 + " · " } ?? "") + AttributedString(said).marking(words)
    }
}

/// Where a note lives, what it is and when it changed, over its preview.
struct QuickPlaceLine: View {
    let note: NoteSummary
    @Environment(VaultStore.self) private var store

    var body: some View {
        let folder = NotePlace.detail(path: note.path, typeName: nil)
        HStack(spacing: 6) {
            if folder != nil { KoreIcon(name: "Folder", size: 14) }
            Text([folder, store.types(of: note.path).first?.name, RelativeDay.recency(note.modified)].compactMap(\.self).joined(separator: " · "))
                .lineLimit(1)
        }
        .font(MacTokens.meta)
        .foregroundStyle(MacTokens.textSecondary)
    }
}

/// The palette's right side: the picked note read, or what Return will do.
struct QuickPreview: View {
    let row: QuickOpen.Row?
    let words: [String]
    let front: PaletteCommand.FrontNote
    @Environment(VaultStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    /// Where a new note goes, read once: it comes from a file.
    @State private var newNoteFolder = ""
    /// What is read here, a step behind the typing: a note drawn anew, its
    /// words marked, held up every letter.
    @State private var rested: Shown?

    /// Off until its cost is measured against the same build without it.
    static let restsKey = "KoreQuickPreviewRests"
    private static let rest: Duration = .milliseconds(200)

    private struct Shown: Equatable { let row: QuickOpen.Row?, words: [String] }
    private var asked: Shown { Shown(row: row, words: words) }
    private var rests: Bool { UserDefaults.standard.bool(forKey: Self.restsKey) }

    var body: some View {
        content(rests ? rested ?? asked : asked)
            .task(id: asked) {
                guard rests else { return }
                // The arrows change the row alone: it is read at once.
                if let rested, rested.words != words { try? await Task.sleep(for: Self.rest) }
                if !Task.isCancelled { rested = asked }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // One step off the panel in either scheme.
            .background(scheme.sunken)
            .clipShape(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous))
            .task { newNoteFolder = FolderTree.name(of: store.vault.newNoteFolder) }
    }

    @ViewBuilder private func content(_ shown: Shown) -> some View {
        switch shown.row {
        case .note(let note): NotePreview(note: note, words: shown.words).id(note.path)
        case .page(let page): plain("Live page", page.name)
        case .view(let hit): ViewPreview(hit: hit).id(hit.id)
        case .command(let command): plain(command.group.kind, command.title(on: front))
        case .saved(let search): plain("Saved search", search.query)
        case .choice(let choice): plain("Show only", choice.title)
        case .create(let name): plain(newNoteFolder.isEmpty ? "New note" : "New note in " + newNoteFolder, name)
        case .save(let query): plain("Keep this search", query)
        case nil: Color.clear
        }
    }

    private func plain(_ kind: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            Text(kind).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
            Text(name).font(MacTokens.font(MacTokens.textXl, .semibold)).foregroundStyle(MacTokens.text)
        }
        .padding(.horizontal, MacTokens.space6)
        .padding(.vertical, MacTokens.space5)
    }
}

/// A view read beside the list: its type, how many notes it keeps, its name
/// and the first of them.
private struct ViewPreview: View {
    private static let shown = 6

    let hit: ViewHit
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var rows: [TypeRow]?
    @State private var room: CGFloat = 0
    /// A view that is no table, drawn small; nil for a table, shown as its rows.
    @State private var glance: ViewGlance?

    var body: some View {
        let properties = hit.type.properties.filter { hit.view.hidden?.contains($0.key) != true }
        let shown = Array((rows ?? []).prefix(Self.shown)), columns = EmbedColumns.fitting(properties, of: shown, in: room)
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            HStack(spacing: 6) {
                TypeGlyph(type: hit.type, size: 14)
                Text([hit.type.name, rows.map { $0.count == 1 ? "1 note" : "\($0.count) notes" }].compactMap(\.self).joined(separator: " · "))
            }
            .font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
            Text(hit.view.name).font(MacTokens.font(MacTokens.textXl, .semibold)).foregroundStyle(MacTokens.text)
            if let glance {
                ViewGlancePicture(glance: glance, look: .mac).padding(.top, MacTokens.space1)
            } else if !shown.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    EmbedColumns(columns: columns)
                    ForEach(shown) { row in
                        EmbedRow(row: row, columns: columns, finished: TypeTableModel.finished(row, hit.type.properties)) {
                            session.go(.note(row.note.path))
                            session.showsQuickOpen = false
                        }
                    }
                }
                .background(MacTokens.surfaceApp)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
                .padding(.top, MacTokens.space1)
            }
        }
        .padding(.horizontal, MacTokens.space6)
        .padding(.vertical, MacTokens.space5)
        .task {
            let read = await store.rows(of: hit.type, in: hit.view)
            if hit.view.noteLayout != .table { glance = ViewGlance(hit.view, of: read, properties: hit.type.properties) }
            rows = read
        }
    }
}

/// The filters by name, beside the field: each types its own syntax.
struct SearchFilterPills: View {
    let add: (SearchOperator) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(SearchOperator.allCases, id: \.self) { filter in SearchFilterPill(title: filter.title) { add(filter) } }
        }
        .fixedSize()
    }
}

private struct SearchFilterPill: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(MacTokens.secondary)
                .foregroundStyle(hovering ? MacTokens.text : MacTokens.textSecondary)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(Capsule().fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover).toneFade(hovering))
                .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
    }
}

/// The keys along the foot.
struct QuickKeys: View {
    let verb: String

    var body: some View {
        HStack(spacing: MacTokens.space4) {
            hint(["↑", "↓"], "Move")
            hint(["↩"], verb)
            hint(["esc"], "Close")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, MacTokens.space5)
        .frame(height: 40)
    }

    private func hint(_ keys: [String], _ label: String) -> some View {
        HStack(spacing: MacTokens.space1) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .font(MacTokens.font(MacTokens.text2xs, .medium))
                    .frame(minWidth: 18, minHeight: 18)
                    .padding(.horizontal, 2)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(MacTokens.surfaceHover))
            }
            Text(label).font(MacTokens.secondary)
        }
        .foregroundStyle(MacTokens.textSecondary)
    }
}
