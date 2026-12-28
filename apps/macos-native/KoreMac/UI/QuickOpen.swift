import SwiftUI

/// ⌘K: Kore's command palette: a wide panel over a soft wash, what matches on
/// the left, the selected note read on the right, the keys along the foot.
/// ⌘P opens the same one on its pages and commands (`>`).
/// Type to search the vault (the index's full text when there is one), or
/// press a filter; Return opens, or makes a note of that name.
struct QuickOpen: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    private static let prompt = "Search notes, or > for commands"
    @State private var query = ""
    @State private var front = PaletteCommand.FrontNote()
    @State private var results: [NoteSummary] = []
    /// Notes close in meaning, found after the ones that say the words.
    @State private var related: [NoteSummary] = []
    /// The row the arrows went to; nil rests on the one Return should open.
    @State private var picked: Row?
    @State private var saved = SavedSearches.load()
    /// What a filter lists, read when the first one is opened.
    @State private var tags: [TagCount]?
    @State private var folders: FolderTree?
    /// The values listed, worked out once a keystroke: several things ask.
    @State private var choicesOnce = Once<ChoicesKey, [SearchChoice]>()
    /// The search for the last query: cancelled by the next keystroke, so
    /// the semantic index skips queries nobody waits for any more.
    @State private var searching: Task<Void, Never>?
    @State private var meaning: Task<Void, Never>?
    /// Asks the field for the keyboard again, the caret after its words.
    @State private var focusRequest = 0
    /// The panel settles into place as it opens; typing works from the first frame.
    @State private var lifted = false
    /// The selection glides between rows under the arrow keys.
    @Namespace private var selection

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                // Tauri's bg-scrim/20: the window stays as it is, a shade darker.
                MacTokens.scrim.opacity(0.2)
                    .ignoresSafeArea()
                    .onTapGesture { close() }
                let width = min(896, geo.size.width - 64)
                panel(filtersBeside: width >= 760)
                    .panelWidth(width).frame(height: min(576, geo.size.height * 0.6))
                    .scaleEffect(lifted ? 1 : 0.95, anchor: .top)
                    .offset(y: lifted ? 0 : -8)
                    .padding(.top, geo.size.height * 0.12)
            }
        }
        .onAppear {
            front = PaletteCommand.FrontNote(in: session)
            if let seed = session.takeQuickOpenSeed() { query = seed }
            store.pages.list()
            refresh()
            withAnimation(MacTokens.smooth) { lifted = true }
        }
        .onChange(of: query) { _, _ in picked = nil; refresh() }
        // ⌘K, ⌘P or a search link while it is already open. ⌘K over a search keeps its words.
        .onChange(of: session.quickOpenSeed) { _, _ in if let seed = session.takeQuickOpenSeed(), commandMode || !seed.isEmpty { type(seed) } }
        .task(id: pending?.kind) { await loadChoices() }
        // For when a click in the panel took the keys from its field.
        .onKeyPress(.downArrow) { step(.down); return .handled }
        .onKeyPress(.upArrow) { step(.up); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
        .onDisappear {
            searching?.cancel()
            meaning?.cancel()
        }
    }

    private func panel(filtersBeside: Bool) -> some View {
        let sections = self.sections, chosen = selected(in: sections), words = SearchHelp.words(asked)
        return VStack(spacing: 0) {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: "Search", size: 18).foregroundStyle(MacTokens.textSecondary)
                // Takes the keys itself: `@FocusState` left them in the sidebar
                // when the last click was on a button in the note.
                KeyField(text: $query, placeholder: Self.prompt, size: MacTokens.textBase, weight: .regular,
                         accessibilityLabel: Self.prompt, submit: { open() }, cancel: { close() },
                         selectsAll: false, focusRequest: focusRequest, keys: { step($0) })
                if filtersBeside { SearchFilterPills(add: add) }
            }
            .padding(.horizontal, MacTokens.space5)
            .frame(height: 56)
            if !filtersBeside {
                SearchFilterPills(add: add)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, MacTokens.space5)
                    .padding(.bottom, MacTokens.space3)
            }
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    list(sections, chosen: chosen, words: words)
                    if let last = pinned {
                        row(last, chosen: chosen, words: words)
                            .padding(.horizontal, MacTokens.space2)
                            .padding(.vertical, MacTokens.space1)
                    }
                }
                .panelWidth(360)
                QuickPreview(row: chosen, words: words, front: front)
                    .padding(.trailing, MacTokens.space2)
            }
            QuickKeys(verb: chosen?.verb ?? "Open")
        }
        .background(MacGlass.on ? MacTokens.surface.opacity(0.72) : MacTokens.surface)
        .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        .koreGlass(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous), interactive: false)
        .shadow(color: .black.opacity(0.12), radius: 24, y: 8)
    }

    private func list(_ sections: [Section], chosen: Row?, words: [String]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(sections) { section in
                        heading(section.title, first: section.id == sections.first?.id).id(section.title)
                        ForEach(section.rows, id: \.self) { row($0, chosen: chosen, words: words) }
                    }
                    if !trimmed.isEmpty, sections.isEmpty || store.firstReadShown != nil { nothing(found: !sections.isEmpty) }
                }
                .padding(.horizontal, MacTokens.space2)
                .padding(.bottom, MacTokens.space6)
            }
            .scrollIndicators(.never)
            .mask {
                // The last rows fade under what stays pinned below them.
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: MacTokens.space6)
                }
            }
            // The first note rests under the saved searches: they stay in sight above it.
            .onChange(of: chosen) { _, row in
                guard let row else { return }
                if picked == nil, let first = sections.first { proxy.scrollTo(first.title, anchor: .top) } else { proxy.scrollTo(row) }
            }
        }
    }

    private func row(_ row: Row, chosen: Row?, words: [String]) -> some View {
        QuickRow(row: row, words: words, front: front, selected: row == chosen, selection: selection, remove: remove)
            .onTapGesture { picked = row; open(row) }
    }

    private func heading(_ words: String, first: Bool) -> some View {
        Text(words)
            .font(MacTokens.secondary)
            .foregroundStyle(MacTokens.textSecondary)
            .padding(.horizontal, MacTokens.space3)
            .padding(.top, first ? 0 : MacTokens.space3)
            .padding(.bottom, MacTokens.space1)
    }

    /// While a first read runs a miss only means "not read yet".
    private func nothing(found: Bool) -> some View {
        let reading = store.firstReadShown
        return VStack(alignment: .leading, spacing: 2) {
            if !found {
                Text(reading == nil ? "No notes match" : "No results yet")
                    .font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
            }
            if let reading {
                Text(reading.label).font(MacTokens.secondary).monospacedDigit().foregroundStyle(MacTokens.textSecondary)
            }
        }
        .padding(.horizontal, MacTokens.space3)
        .padding(.vertical, MacTokens.space2)
    }

    // MARK: Rows

    enum Row: Hashable {
        case note(NoteSummary)
        case page(LivePageEntry)
        case command(PaletteCommand)
        /// A saved search, on the empty palette: picking it types it.
        case saved(SavedSearch)
        /// A value of the filter being typed: picking it completes the filter.
        case choice(SearchChoice)
        case create(String)
        /// Keeps the query typed.
        case save(String)

        /// What Return does to it, as the foot says.
        var verb: String {
            switch self {
            case .note, .page: "Open"
            case .command(let command): command.group == .commands ? "Run" : "Open"
            case .saved: "Search"
            case .choice: "Add filter"
            case .create: "Create"
            case .save: "Save"
            }
        }
    }

    struct Section: Identifiable {
        let title: String
        let rows: [Row]
        var id: String { title }
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    /// `>` lists Kore's commands (Tauri's app-commands), filtered by the rest.
    private var commandMode: Bool { query.hasPrefix(">") }

    /// The filter still being typed, as long as it has something to offer.
    private var pending: PendingFilter? { commandMode ? nil : PendingFilter.of(query) }

    private var choices: [SearchChoice] {
        guard let pending else { return [] }
        let key = ChoicesKey(filter: pending, tags: tags, folders: folders != nil, types: store.types)
        return choicesOnce(key) { SearchChoice.of(pending, tags: tags ?? [], folders: folders, types: store.types) }
    }

    private struct ChoicesKey: Equatable { let filter: PendingFilter, tags: [TagCount]?, folders: Bool, types: [NoteType] }

    /// The query as searched: a filter left open is held out, unless its
    /// words are no value Kore knows, and then they are searched as typed.
    private var asked: String {
        if commandMode { return "" }
        if let pending, !pending.partial.isEmpty { return choices.isEmpty ? trimmed : pending.rest }
        return SearchHelp.searched(query).trimmingCharacters(in: .whitespaces)
    }

    private var sections: [Section] {
        func some(_ title: String, _ rows: [Row]) -> Section? { rows.isEmpty ? nil : Section(title: title, rows: rows) }
        if commandMode {
            let rest = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
            return PaletteCommand.Group.allCases.compactMap { some($0.rawValue, commands(in: [$0], matching: rest)) }
        }
        let choices = self.choices
        if let pending, !choices.isEmpty { return [Section(title: pending.kind.heading, rows: choices.map(Row.choice))] }
        let words = asked
        return [
            some("Saved searches", trimmed.isEmpty ? saved.map(Row.saved) : []),
            some("Pages", pages),
            // The few pages of the vault, by name, before its many notes.
            some("Live pages", livePages.map(Row.page)),
            some(words.isEmpty ? "Recent" : "Notes", results.map(Row.note)),
            some("Related by meaning", related.map(Row.note)),
            some("Commands", words.isEmpty ? [] : commands(in: [.commands], matching: words)),
        ].compactMap(\.self)
    }

    /// Kore's pages and its Settings pages that the words name, over the notes that say them.
    private var pages: [Row] { PaletteCommand.pages(matching: asked).map(Row.command) }
    private var livePages: [LivePageEntry] { SearchHelp.isPlain(query) ? store.pages.named(trimmed) : [] }

    /// The commands of `groups` that `words` find, group by group; all of them for no words.
    private func commands(in groups: [PaletteCommand.Group], matching words: String) -> [Row] {
        let words = words.lowercased()
        return groups.flatMap { group in
            PaletteCommand.allCases.filter { $0.group == group && $0.applies(in: session) && (words.isEmpty || $0.matches(words)) }
        }.map(Row.command)
    }

    /// The row that stays under the list: a note of the name typed, or this
    /// search kept when it has filters.
    private var pinned: Row? {
        let words = trimmed
        if SearchHelp.isPlain(query), !results.contains(where: { $0.title.caseInsensitiveCompare(words) == .orderedSame }) { return .create(words) }
        return choices.isEmpty && !commandMode && SavedSearches.offers(words, saved: saved) ? .save(words) : nil
    }

    /// The row Return opens before an arrow is pressed: the first live page
    /// or note that says the words, with the saved searches and Kore's pages
    /// above it, else a page they name, else a new note. One only close in
    /// meaning is never opened for a name just typed.
    private func selected(in sections: [Section]) -> Row? {
        let pinned = self.pinned, rows = sections.flatMap(\.rows) + [pinned].compactMap(\.self)
        if let picked, rows.contains(picked) { return picked }
        if let page = PaletteCommand.page(named: asked, over: results), rows.contains(.command(page)) { return .command(page) }
        if let first = livePages.first { return .page(first) }
        if let first = results.first, rows.contains(.note(first)) { return .note(first) }
        if let page = pages.first, rows.contains(page) { return page }
        if case .create? = pinned { return pinned }
        return rows.first
    }

    /// The arrows go round: past the last row is the first.
    private func step(_ arrow: KeyField.Arrow) {
        let sections = self.sections, rows = sections.flatMap(\.rows) + [pinned].compactMap(\.self)
        guard let chosen = selected(in: sections), let index = rows.firstIndex(of: chosen) else { return }
        withAnimation(MacTokens.snappy) { picked = rows[(index + (arrow == .down ? 1 : -1) + rows.count) % rows.count] }
    }

    // MARK: Search

    private func refresh() {
        searching?.cancel()
        meaning?.cancel()
        meaning = nil
        let words = asked
        if commandMode || !choices.isEmpty { results = []; related = []; return }
        if words.isEmpty {
            results = RecentNotes.top(store.notes, opens: store.opens, limit: 30)
            related = []
            return
        }
        searching = Task {
            guard !Task.isCancelled else { return }
            Perf.shared.begin("search_results")
            await store.lookup(words) { found in
                show(Array(found.prefix(50)))
                ActionSignpost.afterCommit { Perf.shared.end("search_results") }
                if meaning == nil { findRelated(words) }
            }
        }
    }

    /// The notes that say the words. A second answer can come (a sync being
    /// read): a row picked with the arrows meanwhile stays the one Return opens.
    private func show(_ found: [NoteSummary]) {
        results = found
        let shown = Set(found.map(\.path))
        related.removeAll { shown.contains($0.path) }
        if case .note(let before)? = picked, let now = (results + related).first(where: { $0.path == before.path }) { picked = .note(now) }
    }

    /// Notes close in meaning join under the word matches, never repeating one.
    private func findRelated(_ words: String) {
        // Plain words only, as on iPhone: a filter asks for exact matches, and
        // these would bring back what it left out.
        guard words.count >= 3, SemanticPrefs.enabled, !ParsedSearchQuery.parse(words).filtered else { return related = [] }
        meaning = Task {
            let paths = await SemanticIndex.shared.search(words, limit: 8)
            guard !Task.isCancelled else { return }
            let shown = Set(results.map(\.path))
            related = paths.filter { !shown.contains($0) }.compactMap { store.note(at: $0) }
        }
    }

    private func loadChoices() async {
        switch pending?.kind {
        case .tag where tags == nil:
            let found = await store.tags()
            guard !Task.isCancelled else { return }
            tags = found
        case .folder where folders == nil:
            let notes = store.notes.map(\.path)
            let tree = await cancellableDetached { FolderTree(folders: [], notes: notes, newNoteFolder: "") }
            guard !Task.isCancelled else { return }
            folders = tree
        default: return
        }
        refresh()
    }

    /// Types a filter for the person: they write its value, or pick one.
    private func add(_ filter: SearchOperator) { type(filter.typed(into: query)) }

    /// The field takes `words` and the caret goes after them.
    private func type(_ words: String) {
        query = words
        focusRequest += 1
    }

    // MARK: Open

    private func open() { if let row = selected(in: sections) { open(row) } }

    private func open(_ row: Row) {
        switch row {
        case .note(let note): session.go(.note(note.path))
        case .page(let page): session.go(.file(page.path))
        case .create(let title):
            if let note = store.createLinkedNote(title) { session.go(.note(note.path)) }
        case .command(let command): command.run(session, store)
        // These stay in the palette: the search is what comes next.
        case .saved(let search): return type(search.query)
        case .choice(let choice):
            if let pending { type(pending.choosing(choice.value)) }
            return
        case .save(let words): return keep(saved + [SavedSearch(id: UUID().uuidString.lowercased(), query: words)])
        }
        close()
    }

    private func remove(_ search: SavedSearch) { keep(saved.filter { $0.id != search.id }) }

    private func keep(_ list: [SavedSearch]) {
        saved = list
        SavedSearches.store(list)
        picked = nil
    }

    private func close() { session.showsQuickOpen = false }
}

/// One palette command (Tauri lib/commands/app-commands.ts): a title, its
/// search words, an icon, and what it does.
enum PaletteCommand: String, CaseIterable, Hashable, NamedPage {
    case today, allNotes, tasks, chat, graph, canvases, memory, livePages, bases, insights, activity, browser, trash
    case settings, syncSettings, aiSettings, connectAgents, connectedApps, appearance, writingSettings, vaultSettings, about
    case newNote, newCanvas, newType, randomNote, newTab, closeTab, back, forward, nextDay, previousDay
    case toggleSidebar, versionHistory, focusMode, whatsNew, shortcuts
    case replaceInVault, audioMemo, summarizeNote, toggleTheme, showLogs
    case focusPaneLeft, focusPaneRight, focusPaneAbove, focusPaneBelow
    case copyLink, copyAppLink, copyPath, makePrivate, attachFile, exportHTML, renameNote, pinNote

    /// The headings the palette lists them under, in order.
    enum Group: String, CaseIterable {
        case pages = "Pages", settings = "Settings", commands = "Commands"

        /// What one of them is, over its name in the preview.
        var kind: String {
            switch self {
            case .pages: "Page"
            case .settings: "Settings"
            case .commands: "Command"
            }
        }
    }

    var group: Group {
        if page != nil { return .pages }
        return self == .settings || settingsPage != nil ? .settings : .commands
    }

    /// The page of Kore it opens.
    var page: MacRoute? {
        switch self {
        case .today: .today
        case .allNotes: .allNotes
        case .tasks: .tasks
        case .chat: .chat
        case .graph: .graph
        case .canvases: .canvases
        case .memory: .memory
        case .livePages: .livePages
        case .bases: .base("", nil)
        case .insights: .insights
        case .activity: .activity
        case .browser: .browser
        case .trash: .trash
        default: nil
        }
    }

    /// The page of Settings it opens.
    var settingsPage: SettingsSheet.Page? {
        switch self {
        case .syncSettings: .sync
        case .aiSettings: .ai
        case .connectAgents: .agents
        case .connectedApps: .integrations
        case .appearance: .appearance
        case .writingSettings: .writing
        case .vaultSettings: .vault
        case .about: .about
        default: nil
        }
    }

    /// The pages of Kore and of Settings a search names.
    static func pages(matching words: String) -> [PaletteCommand] {
        allCases.filter { $0.group != .commands }.named(by: words)
    }

    /// The page whose whole name was typed, unless one of the `notes` found
    /// has that name too. Never a page of Settings: "Sync" or "Writing" are
    /// words people look for in their notes.
    static func page(named words: String, over notes: [NoteSummary]) -> PaletteCommand? {
        func named(_ title: String) -> Bool { title.caseInsensitiveCompare(words) == .orderedSame }
        guard !notes.contains(where: { named($0.title) }) else { return nil }
        return allCases.first { $0.group == .pages && named($0.title) }
    }

    var title: String {
        switch self {
        case .today: "Daily notes"
        case .allNotes: "All notes"
        case .tasks: "Tasks"
        case .graph: "Graph"
        case .chat: "Chat"
        case .canvases: "Canvases"
        case .livePages: "Live pages"
        case .bases: "Bases"
        case .memory: "Memory"
        case .insights: "Insights"
        case .activity: "Activity"
        case .browser: "Browser"
        case .newNote: "New note"
        case .newCanvas: "New canvas"
        case .newType: "New type"
        case .randomNote: "Open a random note"
        case .trash: "Recently deleted"
        case .newTab: "New tab"
        case .closeTab: "Close tab"
        case .back: "Go back"
        case .forward: "Go forward"
        case .nextDay: "Next day"
        case .previousDay: "Previous day"
        case .toggleSidebar: "Toggle sidebar"
        case .versionHistory: "Version history"
        case .focusMode: "Toggle focus mode"
        case .settings: "Settings"
        case .whatsNew: "What's new"
        case .shortcuts: "Keyboard shortcuts"
        case .copyLink: "Copy link"
        case .copyAppLink: "Copy app link"
        case .copyPath: "Copy file path"
        case .replaceInVault: "Replace in vault…"
        case .audioMemo: "Record audio memo"
        case .summarizeNote: "Summarize note with AI"
        case .toggleTheme: "Toggle theme"
        case .showLogs: "Show logs"
        case .focusPaneLeft: "Focus pane on the left"
        case .focusPaneRight: "Focus pane on the right"
        case .focusPaneAbove: "Focus pane above"
        case .focusPaneBelow: "Focus pane below"
        case .makePrivate: "Lock from AI"
        case .attachFile: "Attach file…"
        case .exportHTML: "Export as HTML…"
        case .renameNote: "Rename…"
        case .pinNote: "Pin"
        case .syncSettings, .aiSettings, .connectAgents, .connectedApps, .appearance, .writingSettings, .vaultSettings, .about:
            settingsPage?.title ?? "Settings"
        }
    }

    /// What the note in front is, read once as the palette opens.
    struct FrontNote: Equatable {
        var pinned = false
        var locked = false

        init() {}

        @MainActor init(in session: MacSession) {
            guard let path = session.notePath(of: session.route), let text = session.currentText(of: path) else { return }
            pinned = NoteFrontmatter(text).pin.isPinned
            locked = NoteText.isPrivate(text)
        }
    }

    /// What it does to the note in front, whose menu says the same.
    func title(on note: FrontNote) -> String {
        switch self {
        case .pinNote where note.pinned: "Unpin"
        case .makePrivate where note.locked: "Unlock"
        default: title
        }
    }

    /// The side a pane command goes to.
    private var paneSide: PaneTree.Side? {
        switch self {
        case .focusPaneLeft: .left
        case .focusPaneRight: .right
        case .focusPaneAbove: .top
        case .focusPaneBelow: .bottom
        default: nil
        }
    }

    /// Whether it does something on the page in front: a pane command needs a
    /// pane over there, a note one a note (a day's counts for the summary and the pin).
    @MainActor func applies(in session: MacSession) -> Bool {
        if let paneSide { return session.hasPane(toward: paneSide) }
        if self == .summarizeNote || self == .pinNote { return session.notePath(of: session.route) != nil }
        guard needsNote else { return true }
        if case .note = session.route { return true }
        return false
    }

    /// Commands about the note in front: only offered on a note.
    var needsNote: Bool {
        [.copyLink, .copyAppLink, .copyPath, .makePrivate, .attachFile, .exportHTML, .renameNote].contains(self)
    }

    /// The shortcut, as the menus bind it.
    var shortcut: String? {
        switch self {
        case .today: "⌘D"
        case .allNotes: "⇧⌘A"
        case .tasks: "⌘T"
        case .chat: "⌘J"
        case .newNote: "⌘N"
        case .newTab: "⌥⌘T"
        case .closeTab: "⌘W"
        case .back: "⌘["
        case .forward: "⌘]"
        case .nextDay: "⌥⌘→"
        case .previousDay: "⌥⌘←"
        case .settings: "⌘,"
        case .toggleSidebar: "⌘\\"
        case .versionHistory: "⌥⌘H"
        case .focusMode: "⌃⇧⌘F"
        case .audioMemo: "⇧⌘R"
        case .focusPaneLeft: "⌥⌘←"
        case .focusPaneRight: "⌥⌘→"
        case .focusPaneAbove: "⌥⌘↑"
        case .focusPaneBelow: "⌥⌘↓"
        default: nil
        }
    }

    /// The words at the end of its row: the shortcut, or where it is.
    var detail: String? { shortcut ?? (settingsPage == nil ? nil : "Settings") }

    var keywords: [String] {
        switch self {
        case .today: ["today", "journal", "day"]
        case .allNotes: ["notes", "list"]
        case .tasks: ["todo", "board"]
        case .graph: ["map", "links", "network", "connections", "visual"]
        case .chat: ["ask", "ai", "assistant"]
        case .canvases: ["canvas", "obsidian", "board", "whiteboard", "map", "diagram"]
        case .livePages: ["web", "html", "dashboard", "artifacts"]
        case .bases: ["base", "obsidian", "views", "dashboard", "database", "table", "kanban"]
        case .memory: ["agents", "sessions", "episodes", "remember", "loops", "decisions", "cyber-brain"]
        case .insights: ["stats", "heatmap", "most linked", "dashboard", "usage"]
        case .activity: ["changes", "history", "agents", "undo", "log"]
        case .browser: ["web", "internet"]
        case .newNote: ["create", "note"]
        case .newCanvas: ["create", "canvas", "whiteboard"]
        case .newType: ["create", "type", "schema", "database"]
        case .randomNote: ["random", "surprise", "serendipity"]
        case .trash: ["trash", "deleted", "restore", "bin"]
        case .newTab, .closeTab: ["tab"]
        case .back, .forward: ["history", "navigate"]
        case .nextDay, .previousDay: ["day", "daily", "tomorrow", "yesterday"]
        case .toggleSidebar: ["sidebar", "panel", "hide", "show"]
        case .versionHistory: ["versions", "history", "restore", "undo", "changes"]
        case .focusMode: ["focus", "zen", "dim", "writing"]
        case .settings: ["preferences", "options"]
        case .syncSettings: ["kore cloud", "github", "backup", "devices"]
        case .aiSettings: ["ai", "model", "provider", "api key"]
        case .connectAgents: ["agents", "mcp", "claude", "codex", "other ai"]
        case .connectedApps: ["apps", "integrations", "calendar", "readwise", "granola"]
        case .appearance: ["theme", "dark", "light", "font", "accent"]
        case .writingSettings: ["editor", "templates", "dates"]
        case .vaultSettings: ["storage", "folder", "backup"]
        case .about: ["version", "update"]
        case .whatsNew: ["changelog", "release", "version"]
        case .shortcuts: ["keyboard", "keys", "hotkeys"]
        case .copyLink, .copyAppLink: ["link", "copy", "share"]
        case .copyPath: ["path", "file", "copy", "folder"]
        case .replaceInVault: ["find", "replace", "rename", "substitute", "all notes", "everywhere", "bulk"]
        case .audioMemo: ["voice", "mic", "dictate", "transcribe", "speech", "capture"]
        case .summarizeNote: ["ai", "assistant", "summary", "tldr", "recap"]
        case .toggleTheme: ["dark", "light", "appearance"]
        case .showLogs: ["logs", "log file", "diagnostics", "bug report", "troubleshoot"]
        case .focusPaneLeft, .focusPaneRight: ["split", "pane", "column", "focus"]
        case .focusPaneAbove, .focusPaneBelow: ["split", "pane", "row", "focus"]
        case .makePrivate: ["private", "lock", "unlock", "local"]
        case .attachFile: ["attach", "file", "image", "upload"]
        case .exportHTML: ["export", "html", "share"]
        case .renameNote: ["rename", "title"]
        case .pinNote: ["pin", "unpin", "favourite", "favorite"]
        }
    }

    /// A page's is the one its tab and the sidebar show.
    @MainActor var icon: String {
        if let icon = page?.tabIcon ?? settingsPage?.icon { return icon }
        return switch self {
        case .newCanvas: "BoardView"
        case .newNote: "NotePlus"
        case .newType: "Plus"
        case .randomNote: "Sparkles"
        case .newTab: "Plus"
        case .closeTab: "Close"
        case .back: "ChevronLeft"
        case .forward: "ChevronRight"
        case .nextDay: "ChevronRight"
        case .previousDay: "ChevronLeft"
        case .toggleSidebar: "PanelLeft"
        case .versionHistory: "History"
        case .focusMode: "Pencil"
        case .settings: "Settings"
        case .whatsNew: "Info"
        case .shortcuts: "Sym-keyboard"
        case .copyLink, .copyAppLink: "Link"
        case .copyPath: "Copy"
        case .replaceInVault: "Search"
        case .audioMemo: "Microphone"
        case .summarizeNote: "Sparkles"
        case .toggleTheme: "SunDim"
        case .showLogs: "Sym-document-text"
        case .focusPaneLeft, .focusPaneRight: "SplitRight"
        case .focusPaneAbove, .focusPaneBelow: "SplitDown"
        case .makePrivate: "Lock"
        case .attachFile: "Paperclip"
        case .exportHTML: "Note"
        case .renameNote: "Pencil"
        case .pinNote: "Pin"
        // Pages have theirs above.
        default: "Note"
        }
    }

    func matches(_ query: String) -> Bool {
        title.lowercased().contains(query) || keywords.contains { $0.hasPrefix(query) }
    }

    @MainActor func run(_ session: MacSession, _ store: VaultStore) {
        if let page { return session.go(page) }
        if let settingsPage { return session.openSettings(settingsPage) }
        switch self {
        case .newNote: session.newNote()
        case .newCanvas: session.namesCanvas = true
        case .newType: session.editingType = .new
        case .randomNote: FileActions.openRandom(store: store, session: session)
        case .newTab: session.newTab()
        case .closeTab: session.closeActiveTab()
        case .back: session.goBack()
        case .forward: session.goForward()
        case .nextDay: session.stepDay(1)
        case .previousDay: session.stepDay(-1)
        case .toggleSidebar: session.showsSidebar.toggle()
        case .versionHistory: session.toggleHistory()
        case .focusMode:
            UserDefaults.standard.set(!MacAppearance.focusMode, forKey: MacAppearance.focusModeKey)
            NotificationCenter.default.post(name: .koreFocusMode, object: nil)
        case .settings: session.showsSettings = true
        case .whatsNew: session.showsWhatsNew = true
        case .shortcuts: session.showsShortcuts = true
        case .replaceInVault: session.replacing = VaultReplaceRequest(seed: "")
        case .audioMemo: MacMemoRecorder.shared.toggle(vault: store.vault)
        case .summarizeNote: session.summarizeNote()
        case .toggleTheme: MacAppearance.toggleTheme()
        case .showLogs: session.showLogs()
        case .focusPaneLeft, .focusPaneRight, .focusPaneAbove, .focusPaneBelow:
            if let paneSide { session.focusPane(toward: paneSide) }
        case .pinNote:
            if let path = session.writtenPath(on: session.route) { FileActions.togglePin(path, store: store, session: session) }
        case .copyLink, .copyAppLink, .copyPath, .makePrivate, .attachFile, .exportHTML, .renameNote:
            guard case .note(let path) = session.route, let note = store.note(at: path) else { return }
            switch self {
            case .copyLink: FileActions.copyLink(note)
            case .copyAppLink: FileActions.copyAppLink(note)
            case .copyPath: FileActions.copy(store.vault.url(for: note.path).path)
            case .makePrivate: FileActions.setPrivate(!FileActions.isPrivate(note, store: store), note, store: store, session: session)
            case .attachFile: FileActions.attach(to: note, store: store, session: session)
            case .exportHTML: FileActions.exportHTML(note, store: store)
            case .renameNote: FileActions.rename(note, store: store, session: session)
            default: break
            }
        // Pages open above.
        default: break
        }
    }
}

/// A note read beside the list: where it lives, its title and its first lines,
/// with the words searched marked in them.
struct NotePreview: View {
    let note: NoteSummary
    var words: [String] = []
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    /// Publish the marks with the matching excerpt, even across rapid keystrokes.
    struct Excerpt: Sendable {
        let blocks: [MacMarkdownText.Block]
        let words: [String]
    }

    @State private var preview: Excerpt?

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                QuickPlaceLine(note: note)
                Text(AttributedString(QuickRow.title(note)).marking(words))
                    .font(MacTokens.font(MacTokens.textXl, .semibold))
                    .foregroundStyle(MacTokens.text)
                    .padding(.bottom, MacTokens.space1)
                // The note rendered, as Tauri's preview: headings, lists,
                // tasks, quotes, code and links, never raw Markdown marks.
                if let preview {
                    LazyVStack(alignment: .leading, spacing: MacTokens.space2) {
                        MacMarkdownRows(blocks: preview.blocks, size: MacTokens.textSm, marks: preview.words)
                    }
                    .tint(MacTokens.accent)
                    .textSelection(.enabled)
                }
            }
            .padding(.horizontal, MacTokens.space6)
            .padding(.vertical, MacTokens.space5)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .environment(\.openURL, OpenURLAction { url in
            session.openReadLink(url)
            return .handled
        })
        .task(id: request) { [request] in
            let found = await cancellableDetached { [vault = store.vault] in
                request.read(from: vault)
            }
            guard !Task.isCancelled else { return }
            preview = found
        }
    }

    private var request: Request { Request(note: note, words: words) }

    /// Search replaces the row's snippet as results arrive. Only a change to
    /// the file, its displayed title or the search words needs a new excerpt.
    struct Request: Equatable, Sendable {
        let path: String
        let title: String
        let modified: Date
        let words: [String]

        init(note: NoteSummary, words: [String]) {
            path = note.path
            title = note.title
            modified = note.modified
            self.words = words
        }

        nonisolated func read(from vault: Vault) -> Excerpt? {
            guard !Task.isCancelled, let text = try? vault.read(path) else { return nil }
            let body = NotePreview.previewBody(text, title: title, words: words)
            guard !Task.isCancelled else { return nil }
            return Excerpt(blocks: MacMarkdownText.blocks(body), words: words)
        }
    }

    /// The body without frontmatter or its title heading, 60 lines of it from
    /// the start, or from just above the first of `words` further down, as a reader sees them: an X post or a video as its words, and
    /// no comment (`<!-- -->`, `%% %%`), so no snapshot JSON ever shows.
    nonisolated static func previewBody(_ text: String, title: String, words: [String] = []) -> String {
        guard !Task.isCancelled else { return "" }
        var body = Substring(text)
        if body.hasPrefix("---"), let end = body.dropFirst(3).range(of: "\n---") { body = body[end.upperBound...] }
        var lines: [String] = []
        var comment: String?
        // A preview without its saved words is read from the web: never for a private note.
        let web = !NoteText.isPrivate(text)
        // Stop at the excerpt limit without splitting the rest of a long note.
        let limit = words.isEmpty ? 60 : 2000
        var next: String.Index? = body.startIndex
        while let start = next, lines.count < limit {
            if Task.isCancelled { return "" }
            let end = body[start...].firstIndex(of: "\n") ?? body.endIndex
            next = end == body.endIndex ? nil : body.index(after: end)
            let raw = body[start..<end]
            var line = String(raw)
            if let close = comment {
                guard let end = line.range(of: close) else { continue }
                line = String(line[end.upperBound...])
                comment = nil
            }
            if let preview = LinkLooks.preview(line) {
                lines += web || EmbedSnapshot.parse(line) != nil ? Self.readable(preview: preview.url, line: line) : Self.linked(preview.url)
                continue
            }
            (line, comment) = Self.uncommented(line)
            if raw.isEmpty || !line.trimmingCharacters(in: .whitespaces).isEmpty { lines.append(line) }
        }
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        if let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "# " + title { lines.removeFirst() }
        return NoteMarks.reading(Self.window(lines, on: words).joined(separator: "\n"))
    }

    /// The lines the preview has room for: the first ones, or those around
    /// the first that says one of `words` when it is out of sight. A code
    /// block cut at its head keeps its opening line.
    nonisolated private static func window(_ lines: [String], on words: [String]) -> [String] {
        guard let hit = lines.firstIndex(where: { !SearchHelp.marks(in: $0, words: words).isEmpty }), hit > 10 else { return Array(lines.prefix(60)) }
        let start = hit - 2
        let fences = lines[..<start].filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        let head = fences.count.isMultiple(of: 2) ? ["…", ""] : [fences[fences.count - 1]]
        return head + lines[start...].prefix(60)
    }

    /// A line without its comments, and the closing mark still owed when
    /// one runs on past it.
    nonisolated private static func uncommented(_ line: String) -> (String, String?) {
        var out = "", rest = Substring(line)
        while true {
            let html = rest.range(of: "<!--"), obsidian = rest.range(of: "%%"), code = rest.range(of: "`[^`]+`", options: .regularExpression)
            guard let open = [html, obsidian, code].compactMap({ $0 }).min(by: { $0.lowerBound < $1.lowerBound }) else { return (out + rest, nil) }
            // A comment's marks inside code are code.
            if open == code {
                out += rest[..<open.upperBound]
                rest = rest[open.upperBound...]
                continue
            }
            let close = open == html ? "-->" : "%%"
            out += rest[..<open.lowerBound]
            guard let end = rest[open.upperBound...].range(of: close) else { return (out, close) }
            rest = rest[end.upperBound...]
        }
    }

    /// An X post or a video saved as a Preview, read as a quote of its words.
    nonisolated private static func readable(preview url: String, line: String) -> [String] {
        if let post = PostSnapshot.of(line: line, url: url) {
            let byline = "> **\(post.name)**" + (post.handle.map { " @\($0)" } ?? "")
            return [byline] + post.text.split(separator: "\n").map { "> " + $0 } + [""]
        }
        if let video = VideoSnapshot.of(line: line, url: url), !video.title.isEmpty {
            return ["> ▶ \(video.title)", ""]
        }
        return linked(url)
    }

    nonisolated private static func linked(_ url: String) -> [String] {
        ["[\(URL(string: url)?.host() ?? url)](\(url))", ""]
    }

    /// The body's lines without frontmatter, its title heading or Markdown marks.
    static func readable(_ text: String, title: String) -> [String] {
        var body = Substring(text)
        if body.hasPrefix("---"), let end = body.dropFirst(3).range(of: "\n---") { body = body[end.upperBound...] }
        var out: [String] = []
        for raw in NoteMarks.reading(String(body)).split(separator: "\n", omittingEmptySubsequences: true).prefix(40) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line == "# " + title { continue }
            while line.hasPrefix("#") { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespaces)
            if let marker = line.range(of: "^[-*+] (" + TaskMarks.box + " )?", options: .regularExpression) {
                line = "• " + line[marker.upperBound...]
            }
            if !line.isEmpty { out.append(line) }
        }
        return out
    }
}

/// The notes opened or edited last, newest first, without sorting the whole
/// vault: one pass keeping the best `limit` (Quick Open and a new pane's
/// launcher, both on an empty query). On a tie the note listed first wins,
/// as a stable sort would order them.
enum RecentNotes {
    static func top(_ notes: [NoteSummary], opens: [String: Date], limit: Int) -> [NoteSummary] {
        var top: [(note: NoteSummary, date: Date)] = []
        top.reserveCapacity(limit + 1)
        for note in notes {
            let date = opens[note.path] ?? note.modified
            if top.count == limit, let last = top.last, date <= last.date { continue }
            let index = top.firstIndex { $0.date < date } ?? top.count
            top.insert((note, date), at: index)
            if top.count > limit { top.removeLast() }
        }
        return top.map(\.note)
    }
}
