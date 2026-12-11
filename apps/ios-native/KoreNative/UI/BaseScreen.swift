import SwiftUI

/// An Obsidian base (`.base`) as a database page (Tauri's
/// MobileBaseDatabasePage): the base's name, its view row, then the view as
/// a table, a board or a gallery. Views, filters, sorts, grouping and shown
/// columns are written back into the `.base` file; cells edit the notes'
/// frontmatter; formula columns are read-only.
struct BaseScreen: View {
    let path: String
    /// The view a `[[X.base#View]]` link named.
    let view: String?
    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote
    @Environment(\.writeFailed) private var writeFailed
    @State private var page: BasePage?
    @State private var sheet: TypeCollection.Sheet?

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color(token: Tokens.surfaceApp))
            .navigationTitle(BaseFile.displayName(path))
            .navigationBarBackButtonHidden(true)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { BackHistoryButton() }
                ToolbarItem(placement: .principal) {
                    Text(BaseFile.displayName(path))
                        .font(.inter(16, .semibold))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                }
            }
            .task(id: path) {
                let page = BasePage(path: path, store: store)
                page.onFailure = writeFailed
                self.page = page
                await page.load(view: view)
            }
            .onChange(of: store.revision) { Task { await page?.load(view: nil) } }
            .onChange(of: page?.state?.current.id) { page?.run() }
    }

    @ViewBuilder private var content: some View {
        if let page, let database = page.database, let state = page.state, let type = page.type {
            ready(page, database, state, type)
        } else if page?.failed == true {
            Text("Couldn’t open this base.").font(.inter(15)).foregroundStyle(Color(token: Tokens.textMuted))
                .padding(.top, 80)
                .accessibilityIdentifier("base-error")
        } else {
            Color.clear
        }
    }

    private func ready(_ page: BasePage, _ database: BaseDatabase, _ state: TypeViewState, _ type: NoteType) -> some View {
        let view = state.current
        let shown = database.view.layout
        let source = page.source(database)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                viewBar(view: view, shown: shown, filters: database.view.filters.count + database.view.advanced.count)
                    .padding(.horizontal, Tokens.space4)
                    .padding(.top, Tokens.space2)
                    .padding(.bottom, Tokens.space2)
                switch shown {
                case .table:
                    TypeTable(type: type, lens: view, hidden: Set(state.hidden), frozen: state.frozen, source: source, open: open)
                default:
                    TypeArranged(type: type, layout: shown, lens: view, hidden: Set(state.hidden), source: source, open: open)
                }
            }
        }
        .accessibilityIdentifier("base-page")
        .sheet(item: $sheet) { which in
            switch which {
            case .views:
                TypeViewsSheet(state: state, available: available(type), failed: writeFailed)
            case .options:
                TypeViewOptionsSheet(type: type, state: state, layout: shown, failed: writeFailed, members: source.notes)
            }
        }
    }

    /// Table, board (with a field to lane by) and gallery: what a base can hold.
    private func available(_ type: NoteType) -> [SavedView.Layout] {
        BaseDatabases.addableLayouts.filter { $0 != .board || !TypeBoardLayout.groupable(type.properties).isEmpty }
    }

    private func open(_ note: NoteSummary) {
        openNote(link: note.path, in: store)
    }

    private func viewBar(view: SavedView, shown: SavedView.Layout, filters: Int) -> some View {
        HStack(spacing: Tokens.space2) {
            Button {
                Haptics.selection()
                sheet = .views
            } label: {
                HStack(spacing: 6) {
                    KoreIcon(name: shown.icon, size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                    Text(view.name)
                        .font(.inter(14, .medium))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                    KoreIcon(name: "ChevronDown", size: 14).foregroundStyle(Color(token: Tokens.textMuted))
                }
                .padding(.leading, Tokens.space3)
                .padding(.trailing, 10)
                .frame(height: 36)
                .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
                .frame(minHeight: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("View: \(view.name)")
            .accessibilityIdentifier("base-views")
            Spacer(minLength: 0)
            Button {
                Haptics.selection()
                sheet = .options
            } label: {
                let lit = view.narrowed || filters > 0
                HStack(spacing: 4) {
                    KoreIcon(name: "Sliders", size: 18)
                    if filters > 0 {
                        Text("\(filters)").font(.inter(13, .semibold)).monospacedDigit()
                    }
                }
                .foregroundStyle(Color(token: lit ? Tokens.accentSoftText : Tokens.textMuted))
                .padding(.horizontal, filters == 0 ? 0 : 10)
                .frame(minWidth: 36, minHeight: 36)
                .background(Capsule().fill(Color(token: lit ? Tokens.accentSoft : Tokens.surfaceActive)))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel(filters == 0 ? "View options" : "View options, \(filters) \(filters == 1 ? "filter" : "filters")")
            .accessibilityIdentifier("base-options")
        }
    }
}

/// A base's file, its run for the view on screen, and the view state the
/// type page's sheets edit. Every view change becomes a `.base` edit.
@MainActor @Observable
final class BasePage {
    let path: String
    @ObservationIgnored private let store: VaultStore
    private(set) var definition: BaseDefinition?
    private(set) var database: BaseDatabase?
    private(set) var state: TypeViewState?
    private(set) var failed = false
    private(set) var revision = 0
    @ObservationIgnored private var text = ""
    @ObservationIgnored private var notes: [BaseNote] = []
    /// The view to show once the next write lands (one just added).
    @ObservationIgnored private var pendingShow: Int?
    /// Says that a write failed.
    @ObservationIgnored var onFailure: ((String) -> Void)?

    init(path: String, store: VaultStore) {
        self.path = path
        self.store = store
    }

    /// The fields as a type, so the type page's table, cards and sheets read it.
    /// Fields come in the view's column order, the others after.
    var type: NoteType? {
        guard let database else { return nil }
        let order = database.view.columns
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let fields = database.fields.enumerated()
            .sorted { (rank[$0.element.key] ?? order.count + $0.offset) < (rank[$1.element.key] ?? order.count + $1.offset) }
            .map(\.element)
        return NoteType(tag: "base", key: "base:" + path, icon: nil, folder: nil, summary: nil, properties: fields, path: path)
    }

    /// Reads the file and the notes, then runs the view on screen. `view`
    /// names the one to show first.
    func load(view: String?) async {
        let vault = store.vault, path = path, summaries = store.notes
        let loaded: (String, BaseDefinition, [BaseNote])? = await Task.detached(priority: .userInitiated) {
            guard let text = try? vault.read(path), let definition = try? BaseFile.parse(text) else { return nil }
            return (text, definition, BasePage.inputs(vault: vault, notes: summaries))
        }.value
        guard let (text, definition, notes) = loaded else {
            if self.definition == nil { failed = true }
            return
        }
        self.text = text
        self.definition = definition
        self.notes = notes
        let views = Self.savedViews(definition)
        if let state {
            state.reload(views)
        } else {
            let state = TypeViewState(type: NoteType(tag: "base", key: "base:" + path, icon: nil, folder: nil, summary: nil, properties: [], path: path),
                                      saved: views) { [weak self] next in try self?.write(next) }
            state.onHidden = { [weak self] keys in self?.writeHidden(keys) }
            self.state = state
        }
        if let view, let index = definition.views.firstIndex(where: { $0.name == view }) {
            state?.show(String(index))
        } else if let pendingShow {
            state?.show(String(pendingShow))
        }
        pendingShow = nil
        run()
    }

    /// Runs the view on screen over the notes read last.
    func run() {
        guard let definition, let state else { return }
        let index = Int(state.current.id) ?? 0
        let result = baseDatabase(definition, view: index, notes: notes, now: Date(), thisPath: path)
        let columns = Set(result.view.columns)
        // A view that names its columns hides the rest.
        let hidden = columns.isEmpty ? [] : result.fields.map(\.key).filter { !columns.contains($0) }
        if hidden != state.hidden { state.adoptHidden(hidden) }
        database = result
        revision += 1
    }

    /// The rows the table and cards show, as notes, with formulas computed.
    func source(_ database: BaseDatabase) -> TypeSource {
        let byPath = Dictionary(store.notes.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let rows = database.view.rows
        let prefill = database.view.newNote
        return TypeSource(
            notes: rows.compactMap { byPath[$0.path] },
            computed: Dictionary(rows.map { ($0.path, $0.computed) }, uniquingKeysWith: { a, _ in a }),
            readOnly: Set(database.fields.map(\.key)).subtracting(database.editableKeys),
            revision: revision
        ) { [store] title, values in
            store.newNote(titled: title ?? "Untitled", in: prefill.folder ?? "",
                          values: prefill.properties.merging(values) { _, new in new }, tags: prefill.tags)
        }
    }

    // MARK: Writing the file

    /// The page's views for the file's: ids are the views' indexes. A base
    /// has one grouping, so it is both the board's lanes and the table's groups.
    static func savedViews(_ definition: BaseDefinition) -> [SavedView] {
        definition.views.enumerated().map { index, view in
            let state = BaseFileEdit.filterState(view)
            let group = view.groupBy.flatMap { BaseDatabases.pageKey($0.property) }
            return SavedView(id: String(index), name: view.name, view: BaseDatabases.layout(view),
                             sorts: view.sort.compactMap { sort in BaseDatabases.sortKey(sort.property).map { ViewSort(key: $0, ascending: sort.ascending) } },
                             group: group, tableGroup: group, match: state.match, filters: state.filters)
        }
    }

    /// Turns the sheets' new list of views into edits of the `.base` file.
    private func write(_ next: [SavedView]) throws {
        guard let definition, let state else { return }
        let before = Self.savedViews(definition)
        var text = text
        let current = Int(state.current.id) ?? 0
        if next.count > before.count, let added = next.last {
            text = try BaseFileEdit.addView(text, type: BaseDatabases.viewType(for: added.view), name: BaseFileEdit.freeName(definition.views, added.name),
                                            from: definition.views.indices.contains(current) ? definition.views[current] : nil)
            pendingShow = definition.views.count
        } else if next.count < before.count {
            let kept = Set(next.map(\.id))
            guard let removed = before.firstIndex(where: { !kept.contains($0.id) }) else { return }
            text = try BaseFileEdit.removeView(text, at: removed)
            pendingShow = current > removed ? current - 1 : (current == removed ? 0 : current)
        } else {
            for (index, (old, new)) in zip(before, next).enumerated() where old != new {
                if old.name != new.name { text = try BaseFileEdit.edit(text, view: index, .name(new.name)) }
                if old.view != new.view { text = try BaseFileEdit.edit(text, view: index, .type(BaseDatabases.viewType(for: new.view))) }
                if old.sorts != new.sorts { text = try BaseFileEdit.edit(text, view: index, .sort(BaseDatabases.baseSort(new.sorts))) }
                let oldGroup = old.view == .board ? old.group : old.tableGroup
                let newGroup = new.view == .board ? new.group : new.tableGroup
                if oldGroup != newGroup || old.view != new.view {
                    text = try BaseFileEdit.edit(text, view: index, .group(newGroup.map(BaseDatabases.propertyId)))
                }
                if old.filters != new.filters || old.match != new.match {
                    let advanced = BaseFileEdit.filterState(definition.views[index]).advanced
                    text = try BaseFileEdit.edit(text, view: index, .filters(BaseViewFilterState(filters: new.filters, match: new.match, advanced: advanced)))
                }
            }
            pendingShow = current
        }
        try save(text)
    }

    /// Hidden fields become the view's `order`: file columns and the shown
    /// fields keep their places, a field shown again joins at the end.
    private func writeHidden(_ keys: [String]) {
        guard let definition, let database, let state else { return }
        let index = Int(state.current.id) ?? 0
        guard definition.views.indices.contains(index) else { return }
        let hidden = Set(keys)
        let order = definition.views[index].order
        var next = order.filter { id in BaseDatabases.pageKey(id).map { !hidden.contains($0) } ?? true }
        let named = Set(order.compactMap(BaseDatabases.pageKey))
        let base = order.isEmpty ? ["file.name"] : []
        next = base + next + database.fields.map(\.key).filter { !hidden.contains($0) && !named.contains($0) }
        do {
            try save(BaseFileEdit.edit(text, view: index, .columns(next)))
            pendingShow = index
        } catch {
            onFailure?("Couldn't save the view.")
        }
    }

    private func save(_ next: String) throws {
        guard next != text else { return }
        try next.write(to: store.vault.url(for: path), atomically: true, encoding: .utf8)
        text = next
        // The sheets set their own copy of the views after this returns:
        // the file's, re-read, replace it on the next turn.
        Task { await load(view: nil) }
    }

    // MARK: The notes

    /// Every note as the engine reads it: frontmatter, tags (frontmatter
    /// and inline), resolved outgoing links, and the file's dates and size.
    nonisolated static func inputs(vault: Vault, notes: [NoteSummary]) -> [BaseNote] {
        var byName: [String: String] = [:]
        for note in notes {
            let withoutExt = note.path.lowercased().hasSuffix(".md") ? String(note.path.dropLast(3)).lowercased() : note.path.lowercased()
            byName[withoutExt] = byName[withoutExt] ?? note.path
            let stem = (withoutExt as NSString).lastPathComponent
            byName[stem] = byName[stem] ?? note.path
        }
        var tags: [String: [String]] = [:]
        for (tag, paths) in vault.tagPaths() { for path in paths { tags[path, default: []].append(tag) } }
        let pattern = try! NSRegularExpression(pattern: #"\[\[([^\]|#\n]+)"#)
        var out = [BaseNote?](repeating: nil, count: notes.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: notes.count) { i in
            let note = notes[i], url = vault.url(for: note.path)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
            let attributes = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
            let frontmatter = Dictionary(NoteText.frontmatterValues(text).map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
            let ns = text as NSString
            var links: [String] = []
            for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let target = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces).lowercased()
                if let path = byName[target], path != note.path, !links.contains(path) { links.append(path) }
            }
            let row = BaseNote(path: note.path, modified: note.modified, created: attributes?.creationDate ?? note.modified,
                               size: attributes?.fileSize ?? text.utf8.count, frontmatter: frontmatter,
                               tags: tags[note.path] ?? [], links: links)
            lock.lock(); out[i] = row; lock.unlock()
        }
        return out.compactMap { $0 }
    }
}
