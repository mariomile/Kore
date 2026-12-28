import Foundation
import Observation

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
    @ObservationIgnored private var notes: [BaseNote] = [] { didSet { byPath = Dictionary(notes.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a }) } }
    @ObservationIgnored private var byPath: [String: BaseNote] = [:]
    /// The store's revision when `notes` were read.
    @ObservationIgnored private var readAt = -1
    /// The store's notes `notes` were read from, and how many reads there were.
    @ObservationIgnored private var notesVersion: Int?
    @ObservationIgnored private(set) var notesReads = 0
    /// Counts `load` calls: the one that ended last only lands if it began last.
    @ObservationIgnored private var loads = 0
    /// The view to show once the next write lands (one just added).
    @ObservationIgnored private var pendingShow: Int?
    /// The view asked for by name, until a load lands and shows it.
    @ObservationIgnored private var pendingView: String?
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
    func load(view: String?) async { await load(view: view, reusingNotes: false) }

    /// `reusingNotes`: only the file changed (a view saved), so the notes
    /// read last stand unless the store's notes changed since (Astra report 07).
    private func load(view: String?, reusingNotes: Bool) async {
        let vault = store.vault, path = path, summaries = store.notes, version = store.notesVersion, revision = store.revision
        let kept = reusingNotes && notesVersion == version ? notes : nil
        if let view { pendingView = view }
        loads &+= 1
        let load = loads
        let loaded: (String, BaseDefinition, [BaseNote])? = await Task.detached(priority: .userInitiated) {
            guard let text = try? vault.read(path), let definition = try? BaseFile.parse(text) else { return nil }
            return (text, definition, kept ?? BasePage.inputs(vault: vault, notes: summaries))
        }.value
        // Loads overlap (each vault change starts one): only the newest may
        // land, or a slow older read would put back notes as they were.
        guard load == loads else { return }
        guard let (text, definition, notes) = loaded else {
            if self.definition == nil { failed = true }
            return
        }
        self.text = text
        self.definition = definition
        if kept == nil { notesReads += 1; readAt = revision }
        self.notes = notes
        notesVersion = version
        let views = Self.savedViews(definition)
        if let state {
            state.reload(views)
        } else {
            let shown = TypePageMemory.key("activeView", of: "base:" + path)
            let state = TypeViewState(type: NoteType(tag: "base", key: "base:" + path, icon: nil, folder: nil, summary: nil, properties: [], path: path),
                                      saved: views, opening: UserDefaults.standard.string(forKey: shown)) { [weak self] edit in
                guard let self else { throw TypeViewsError.gone }
                var next = self.state?.saved ?? views
                try edit(&next)
                try write(next)
                return next
            }
            // Its order is the file's, so a base opens on the view last shown.
            state.onShow = { UserDefaults.standard.set($0, forKey: shown) }
            state.onHidden = { [weak self] keys in self?.writeHidden(keys) }
            self.state = state
        }
        if let pendingView, let index = definition.views.firstIndex(where: { $0.name == pendingView }) {
            state?.show(String(index))
        } else if let pendingShow {
            state?.show(String(pendingShow))
        }
        pendingShow = nil
        pendingView = nil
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
        let rows = database.view.rows
        let prefill = database.view.newNote
        var source = TypeSource(
            notes: rows.compactMap { store.note(at: $0.path) },
            computed: Dictionary(rows.map { ($0.path, $0.computed) }, uniquingKeysWith: { a, _ in a }),
            readOnly: Set(database.fields.map(\.key)).subtracting(database.editableKeys),
            revision: revision
        ) { [store] title, values in
            store.newNote(titled: title ?? "Untitled", in: prefill.folder ?? "",
                          values: prefill.properties.merging(values) { _, new in new }, tags: prefill.tags)
        }
        // The same read the engine ran on: the views show it as it is.
        source.stored = (Dictionary(rows.compactMap { row in byPath[row.path].map { (row.path, $0.frontmatter) } }, uniquingKeysWith: { a, _ in a }), readAt)
        return source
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
            onFailure?("Couldn’t save the view.")
        }
    }

    private func save(_ next: String) throws {
        guard next != text else { return }
        if case .merged(let merged) = try store.vault.save(next, to: path, base: text) { text = merged } else { text = next }
        // The sheets set their own copy of the views after this returns:
        // the file's, re-read, replace it on the next turn.
        Task { await load(view: nil, reusingNotes: true) }
    }

    // MARK: The notes

    /// Every note as the engine reads it: frontmatter, tags (frontmatter
    /// and inline), resolved outgoing links, and the file's dates and size.
    nonisolated static func inputs(vault: Vault, notes: [NoteSummary]) -> [BaseNote] {
        let tags = vault.tagsByNote(), links = vault.outgoingLinks()
        var out = [BaseNote?](repeating: nil, count: notes.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: notes.count) { i in
            let note = notes[i], url = vault.url(for: note.path)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
            let attributes = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
            let frontmatter = Dictionary(NoteText.frontmatterValues(text).map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
            let row = BaseNote(path: note.path, modified: note.modified, created: attributes?.creationDate ?? note.modified,
                               size: attributes?.fileSize ?? text.utf8.count, frontmatter: frontmatter,
                               tags: tags[note.path] ?? [], links: (links[note.path] ?? []).filter { $0 != note.path })
            lock.lock(); out[i] = row; lock.unlock()
        }
        return out.compactMap { $0 }
    }
}
