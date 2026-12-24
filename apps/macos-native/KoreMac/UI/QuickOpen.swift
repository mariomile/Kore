import SwiftUI

/// ⌘K: Kore's command palette (components/command-palette): a wide panel
/// over a soft wash, the results on the left, the selected note read on the
/// right, the keys along the foot. Type to search the vault (the index's
/// full text when there is one); Return opens, or makes a note of that name.
struct QuickOpen: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    private static let prompt = "Search notes, or > for commands…"
    @State private var query = ""
    @State private var results: [NoteSummary] = []
    /// Notes close in meaning to the query, shown under the word matches.
    @State private var near: [NoteSummary] = []
    @State private var selected = 0
    @State private var saved = SavedSearches.load()
    /// The search for the last query: cancelled by the next keystroke, so
    /// the semantic index skips queries nobody waits for any more.
    @State private var searching: Task<Void, Never>?
    @State private var meaning: Task<Void, Never>?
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
                // max-w-4xl, h-[min(60vh,36rem)], pt-[12vh]; zoom-in-95 slide-in-from-top-2.
                panel
                    .panelWidth(min(896, geo.size.width - 64)).frame(height: min(576, geo.size.height * 0.6))
                    .scaleEffect(lifted ? 1 : 0.95, anchor: .top)
                    .offset(y: lifted ? 0 : -8)
                    .padding(.top, geo.size.height * 0.12)
            }
        }
        .onAppear {
            if let seed = session.quickOpenSeed { query = seed; session.quickOpenSeed = nil }
            refresh(); selected = resting; withAnimation(MacTokens.smooth) { lifted = true } }
        .onChange(of: query) { _, _ in refresh(); selected = resting }
        // For when a click in the panel took the keys from its field.
        .onKeyPress(.downArrow) { step(.down); return .handled }
        .onKeyPress(.upArrow) { step(.up); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            // Takes the keys itself: `@FocusState` left them in the sidebar
            // when the last click was on a button in the note.
            KeyField(text: $query, placeholder: Self.prompt, size: MacTokens.textBase, weight: .regular,
                     accessibilityLabel: Self.prompt, submit: { open() }, cancel: { close() }, keys: { step($0) })
                .padding(.horizontal, MacTokens.space4)
                .frame(height: 52)
            Rectangle().fill(MacTokens.border).frame(height: 1)
            HStack(spacing: 0) {
                list
                    .panelWidth(360)
                Rectangle().fill(MacTokens.border).frame(width: 1)
                preview
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            Rectangle().fill(MacTokens.border).frame(height: 1)
            footer
        }
        .background(MacGlass.on ? MacTokens.surface.opacity(0.72) : MacTokens.surface)
        .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        .koreGlass(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous), interactive: false)
        .shadow(color: .black.opacity(0.12), radius: 24, y: 8)
    }

    private func heading(_ words: String) -> some View {
        Text(words)
            .font(MacTokens.secondary)
            .foregroundStyle(MacTokens.textSecondary)
            .padding(.horizontal, MacTokens.space3)
            .padding(.top, MacTokens.space3)
            .padding(.bottom, MacTokens.space1)
    }

    private var list: some View {
        let rows = self.rows
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    heading(rows.first.map(section(of:)) ?? (commandMode ? "Commands" : notesHeading)).id("top")
                    if rows.isEmpty || store.firstReadShown != nil, !query.trimmingCharacters(in: .whitespaces).isEmpty {
                        // While a first read runs a miss only means "not read yet".
                        let reading = store.firstReadShown
                        VStack(alignment: .leading, spacing: 2) {
                            if rows.isEmpty {
                                Text(reading == nil ? "No results" : "No results yet")
                                    .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textMuted)
                            }
                            if let reading {
                                Text(reading.label).font(MacTokens.font(MacTokens.textXs)).monospacedDigit().foregroundStyle(MacTokens.textMuted)
                            }
                        }
                        .padding(.horizontal, MacTokens.space3)
                        .padding(.vertical, MacTokens.space2)
                    }
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                        if i > 0, section(of: rows[i - 1]) != section(of: row) { heading(section(of: row)) }
                        QuickRow(row: row, selected: i == selected, selection: selection, place: place(of: row), remove: remove)
                            .id(i)
                            .onTapGesture { selected = i; open(row) }
                    }
                }
                .padding(.horizontal, MacTokens.space2)
                .padding(.bottom, MacTokens.space2)
                .animation(MacTokens.snappy, value: selected)
            }
            .scrollIndicators(.never)
            // The first note rests under the saved searches: they stay in sight above it.
            .onChange(of: selected) { _, i in
                if i == resting, i < 6 { proxy.scrollTo("top", anchor: .top) } else { proxy.scrollTo(i) }
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if rows.indices.contains(selected), case .note(let note) = rows[selected] {
            NotePreview(note: note).id(note.path)
        }
    }

    private var footer: some View {
        HStack(spacing: MacTokens.space4) {
            hint(["↑", "↓"], "Navigate")
            hint(["↩"], "Open")
            hint(["esc"], "Close")
            Spacer()
            Text("\"phrase\" -word tag: path: file: [prop:value]")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(MacTokens.textMuted)
        }
        .padding(.horizontal, MacTokens.space4)
        .frame(height: 38)
    }

    private func hint(_ keys: [String], _ label: String) -> some View {
        HStack(spacing: MacTokens.space1) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .font(MacTokens.font(MacTokens.text2xs, .medium))
                    .foregroundStyle(MacTokens.textSecondary)
                    .frame(minWidth: 18, minHeight: 18)
                    .padding(.horizontal, 2)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(MacTokens.border))
            }
            Text(label).font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted)
        }
    }

    /// A note row's second line: its folder and its type (`Active · Project`).
    private func place(of row: Row) -> String? {
        guard case .note(let note) = row else { return nil }
        return NotePlace.line(path: note.path, typeName: store.types(of: note.path).first?.name)
    }

    enum Row: Hashable {
        /// The same thing to open, though a note's row may have changed since.
        func isSame(as other: Row) -> Bool {
            if case .note(let note) = self, case .note(let before) = other { return note.path == before.path }
            return self == other
        }

        case note(NoteSummary)
        case create(String)
        case command(PaletteCommand)
        /// A saved search, on the empty palette: picking it types it.
        case saved(SavedSearch)
        /// Keeps the query typed.
        case save(String)
    }

    private var notesHeading: String { query.isEmpty ? "Recent" : "Notes" }

    /// The group a row is listed under.
    private func section(of row: Row) -> String {
        switch row {
        case .note, .create: notesHeading
        case .command: "Commands"
        case .saved: "Saved searches"
        case .save: "Search"
        }
    }

    /// The row Return opens before an arrow is pressed: the first note, with
    /// the saved searches above it, so ⌘K and Return still go to the last one.
    private var resting: Int {
        rows.firstIndex { if case .note = $0 { true } else { false } } ?? 0
    }

    private var available: [PaletteCommand] { PaletteCommand.all.filter { $0.applies(in: session) } }

    /// `>` lists Kore's commands (Tauri's app-commands), filtered by the rest.
    private var commandMode: Bool { query.hasPrefix(">") }

    private var rows: [Row] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if commandMode {
            let rest = q.dropFirst().trimmingCharacters(in: .whitespaces).lowercased()
            return available.filter { rest.isEmpty || $0.matches(rest) }.map(Row.command)
        }
        var list = (q.isEmpty ? saved.map(Row.saved) : []) + results.map(Row.note)
        if !q.isEmpty && !results.contains(where: { $0.title.caseInsensitiveCompare(q) == .orderedSame }) {
            list.append(.create(q))
        }
        if !q.isEmpty { list += available.filter { $0.matches(q.lowercased()) }.map(Row.command) }
        if SavedSearches.offers(q, saved: saved) { list.append(.save(q)) }
        return list
    }

    private func refresh() {
        let q = query.trimmingCharacters(in: .whitespaces)
        searching?.cancel()
        meaning?.cancel()
        meaning = nil
        near = []
        if commandMode { results = []; return }
        if q.isEmpty {
            results = RecentNotes.top(store.notes, opens: store.opens, limit: 30)
            return
        }
        searching = Task {
            Perf.shared.begin("search_results")
            await store.lookup(q) { found in
                guard query.trimmingCharacters(in: .whitespaces) == q else { return }
                show(Array(found.prefix(50)))
                ActionSignpost.afterCommit { Perf.shared.end("search_results") }
                if meaning == nil { findNear(q) }
            }
        }
    }

    /// Joins the notes close in meaning once the words' first answer is up.
    private func findNear(_ q: String) {
        guard q.count >= 3, SemanticPrefs.enabled else { return }
        meaning = Task {
            let paths = await SemanticIndex.shared.search(q, limit: 8)
            guard !Task.isCancelled, query.trimmingCharacters(in: .whitespaces) == q else { return }
            let words = results
            near = paths.compactMap { store.note(at: $0) }
            show(words)
        }
    }

    /// The word matches, then the near notes they do not hold. A second
    /// answer can come (a sync being read): a row picked with the arrows
    /// meanwhile stays the one Return opens.
    private func show(_ found: [NoteSummary]) {
        let picked = selected != resting && rows.indices.contains(selected) ? rows[selected] : nil
        let shown = Set(found.map(\.path))
        results = found + near.filter { !shown.contains($0.path) }
        guard let picked else { return }
        selected = rows.firstIndex { $0.isSame(as: picked) } ?? resting
    }

    private func step(_ key: KeyField.Arrow) {
        switch key {
        case .down: selected = min(selected + 1, max(0, rows.count - 1))
        case .up: selected = max(selected - 1, 0)
        }
    }

    private func open() {
        guard rows.indices.contains(selected) else { return }
        open(rows[selected])
    }

    private func open(_ row: Row) {
        switch row {
        case .note(let note): session.go(.note(note.path))
        case .create(let title):
            if let note = store.createLinkedNote(title) { session.go(.note(note.path)) }
        case .command(let command): command.run(session, store)
        // These two stay in the palette: the search is what comes next.
        case .saved(let search): query = search.query; return
        case .save(let words):
            keep(saved + [SavedSearch(id: UUID().uuidString.lowercased(), query: words)])
            return
        }
        close()
    }

    private func remove(_ search: SavedSearch) { keep(saved.filter { $0.id != search.id }) }

    private func keep(_ list: [SavedSearch]) {
        saved = list
        SavedSearches.store(list)
        selected = resting
    }

    private func close() { session.showsQuickOpen = false }
}

private struct QuickRow: View {
    let row: QuickOpen.Row
    let selected: Bool
    let selection: Namespace.ID
    /// Where a note lives and what it is, under its title; nil for a root
    /// note with no type, and for commands.
    var place: String? = nil
    /// Drops a saved search from its own row.
    let remove: (SavedSearch) -> Void
    @State private var hovering = false

    /// A daily note reads as Kore's day label (`Sat, December 12th, 2026`).
    static func title(_ note: NoteSummary) -> String {
        guard let day = MacSession.dayFormatter.date(from: note.title) else { return note.displayTitle }
        return DayHeader.label(day)
    }

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            switch row {
            case .note(let note):
                KoreIcon(name: note.displayTitle == note.title ? "Note" : "CalendarDays", size: 16)
                    .foregroundStyle(selected ? MacTokens.text : MacTokens.textSecondary)
                // Rex's session rows: the title, where it lives under it, the time on the right.
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.title(note)).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                    if let place {
                        Text(place).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                            .lineLimit(1).truncationMode(.head)
                    }
                }
                Spacer(minLength: MacTokens.space2)
                Text(RelativeDay.recency(note.modified))
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textMuted)
                    .monospacedDigit()
            case .create(let title):
                KoreIcon(name: "NotePlus", size: 16).foregroundStyle(MacTokens.accent)
                Text("Create “\(title)”").font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: 0)
            case .command(let command):
                KoreIcon(name: command.icon, size: 16)
                    .foregroundStyle(selected ? MacTokens.text : MacTokens.textSecondary)
                Text(command.title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: 0)
                if let keys = command.shortcut {
                    Text(keys).font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.textMuted)
                }
            case .saved(let search):
                KoreIcon(name: "Sym-bookmark", size: 16)
                    .foregroundStyle(selected ? MacTokens.text : MacTokens.textSecondary)
                Text(search.query).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: 0)
                Button { remove(search) } label: {
                    KoreIcon(name: "Close", size: 12)
                        .foregroundStyle(MacTokens.textMuted)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.korePlain)
                .opacity(selected || hovering ? 1 : 0)
                .iconHelp("Remove saved search “\(search.query)”")
            case .save(let words):
                KoreIcon(name: "Sym-bookmark", size: 16).foregroundStyle(MacTokens.accent)
                Text("Save search “\(words)”").font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(height: place == nil ? MacTokens.rowSingle + MacTokens.space1 : MacTokens.rowDouble + MacTokens.space1)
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
}

/// One palette command (Tauri lib/commands/app-commands.ts): a title, its
/// search words, an icon, and what it does.
enum PaletteCommand: String, CaseIterable, Hashable {
    case today, allNotes, tasks, graph, chat, canvases, bases, memory, insights, activity, newNote, newCanvas
    case newType, randomNote, trash, newTab, closeTab, back, forward, nextDay, previousDay
    case toggleSidebar, versionHistory, focusMode, settings, connectAgents, appearance, whatsNew, shortcuts
    case replaceInVault, audioMemo, summarizeNote, toggleTheme, showLogs
    case focusPaneLeft, focusPaneRight, focusPaneAbove, focusPaneBelow
    case copyLink, copyDeepLink, copyPath, makePrivate, attachFile, exportHTML, renameNote, pinNote

    static let all = allCases

    var title: String {
        switch self {
        case .today: "Daily notes"
        case .allNotes: "All notes"
        case .tasks: "Tasks"
        case .graph: "Graph"
        case .chat: "Chat"
        case .canvases: "Canvases"
        case .bases: "Bases"
        case .memory: "Memory"
        case .insights: "Insights"
        case .activity: "Activity"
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
        case .connectAgents: "Connect Agents"
        case .appearance: "Appearance"
        case .whatsNew: "What's new"
        case .shortcuts: "Keyboard shortcuts"
        case .copyLink: "Copy link to this note"
        case .copyDeepLink: "Copy deep link to this note"
        case .copyPath: "Copy note path"
        case .replaceInVault: "Replace in vault…"
        case .audioMemo: "Record audio memo"
        case .summarizeNote: "Summarize note with AI"
        case .toggleTheme: "Toggle theme"
        case .showLogs: "Show logs"
        case .focusPaneLeft: "Focus pane on the left"
        case .focusPaneRight: "Focus pane on the right"
        case .focusPaneAbove: "Focus pane above"
        case .focusPaneBelow: "Focus pane below"
        case .makePrivate: "Make this note private or not"
        case .attachFile: "Attach a file to this note"
        case .exportHTML: "Export this note as HTML"
        case .renameNote: "Rename this note"
        case .pinNote: "Pin or unpin this note"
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
        [.copyLink, .copyDeepLink, .copyPath, .makePrivate, .attachFile, .exportHTML, .renameNote].contains(self)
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

    var keywords: [String] {
        switch self {
        case .today: ["today", "journal", "day"]
        case .allNotes: ["notes", "list"]
        case .tasks: ["todo", "board"]
        case .graph: ["map", "links", "network", "connections", "visual"]
        case .chat: ["ask", "ai", "assistant"]
        case .canvases: ["canvas", "obsidian", "board", "whiteboard", "map", "diagram"]
        case .bases: ["base", "obsidian", "views", "dashboard", "database", "table", "kanban"]
        case .memory: ["agents", "episodes", "remember", "loops", "decisions", "cyber-brain"]
        case .insights: ["stats", "heatmap", "most linked", "dashboard"]
        case .activity: ["changes", "history", "agents", "undo", "log"]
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
        case .connectAgents: ["agents", "mcp", "claude", "codex", "other ai"]
        case .appearance: ["theme", "dark", "light", "font", "accent"]
        case .whatsNew: ["changelog", "release", "version"]
        case .shortcuts: ["keyboard", "keys", "hotkeys"]
        case .copyLink, .copyDeepLink: ["link", "copy", "share"]
        case .copyPath: ["path", "file", "copy", "folder"]
        case .replaceInVault: ["find", "replace", "rename", "substitute", "all notes", "everywhere", "bulk"]
        case .audioMemo: ["voice", "mic", "dictate", "transcribe", "speech", "capture"]
        case .summarizeNote: ["ai", "assistant", "summary", "tldr", "recap"]
        case .toggleTheme: ["dark", "light", "appearance"]
        case .showLogs: ["logs", "log file", "diagnostics", "bug report", "troubleshoot"]
        case .focusPaneLeft, .focusPaneRight: ["split", "pane", "column", "focus"]
        case .focusPaneAbove, .focusPaneBelow: ["split", "pane", "row", "focus"]
        case .makePrivate: ["private", "lock", "local"]
        case .attachFile: ["attach", "file", "image", "upload"]
        case .exportHTML: ["export", "html", "share"]
        case .renameNote: ["rename", "title"]
        case .pinNote: ["pin", "favourite", "favorite"]
        }
    }

    var icon: String {
        switch self {
        case .today: "CalendarDays"
        case .allNotes: "Note"
        case .tasks: "Checklist"
        case .graph: "Graph"
        case .chat: "Chat"
        case .canvases, .newCanvas: "BoardView"
        case .bases: "TableView"
        case .newNote: "NotePlus"
        case .memory: "Bot"
        case .insights: "Sym-chart"
        case .activity: "History"
        case .newType: "Plus"
        case .randomNote: "Sparkles"
        case .trash: "Trash"
        case .newTab: "Plus"
        case .closeTab: "Close"
        case .back: "ChevronLeft"
        case .forward: "ChevronRight"
        case .nextDay: "ChevronRight"
        case .previousDay: "ChevronLeft"
        case .toggleSidebar: "PanelLeft"
        case .versionHistory: "History"
        case .focusMode: "Pencil"
        case .settings, .appearance: "Settings"
        case .connectAgents: "Bot"
        case .whatsNew: "Info"
        case .shortcuts: "Sym-keyboard"
        case .copyLink, .copyDeepLink: "Link"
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
        case .exportHTML: "Share"
        case .renameNote: "Pencil"
        case .pinNote: "Pin"
        }
    }

    func matches(_ query: String) -> Bool {
        title.lowercased().contains(query) || keywords.contains { $0.hasPrefix(query) }
    }

    @MainActor func run(_ session: MacSession, _ store: VaultStore) {
        switch self {
        case .today: session.go(.today)
        case .allNotes: session.go(.allNotes)
        case .tasks: session.go(.tasks)
        case .graph: session.go(.graph)
        case .chat: session.go(.chat)
        case .canvases: session.go(.canvases)
        case .bases: session.go(.base("", nil))
        case .memory: session.go(.memory)
        case .insights: session.go(.insights)
        case .activity: session.go(.activity)
        case .newNote: session.newNote()
        case .newCanvas: if let path = CanvasesPage.create(in: store) { session.go(.canvas(path)) }
        case .newType: session.editingType = .new
        case .randomNote: FileActions.openRandom(store: store, session: session)
        case .trash: session.go(.trash)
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
        case .connectAgents: session.openSettings(.agents)
        case .appearance: session.openSettings(.appearance)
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
        case .copyLink, .copyDeepLink, .copyPath, .makePrivate, .attachFile, .exportHTML, .renameNote:
            guard case .note(let path) = session.route, let note = store.note(at: path) else { return }
            switch self {
            case .copyLink:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("[[\(note.displayTitle)]]", forType: .string)
            case .copyDeepLink: FileActions.copyDeepLink(note)
            case .copyPath:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(store.vault.url(for: note.path).path, forType: .string)
            case .makePrivate: FileActions.setPrivate(!FileActions.isPrivate(note, store: store), note, store: store, session: session)
            case .attachFile: FileActions.attach(to: note, store: store, session: session)
            case .exportHTML: FileActions.exportHTML(note, store: store)
            case .renameNote: FileActions.rename(note, store: store, session: session)
            default: break
            }
        }
    }
}

/// The palette's right side: the note's title and its first lines, read.
struct NotePreview: View {
    let note: NoteSummary
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var markdown: String = ""

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                Text(note.displayTitle)
                    .font(MacTokens.font(MacTokens.text2xl, .bold))
                    .foregroundStyle(MacTokens.text)
                    .padding(.bottom, MacTokens.space2)
                // The note rendered, as Tauri's preview: headings, lists,
                // tasks, quotes, code and links, never raw Markdown marks.
                MacMarkdownText(markdown: markdown, size: MacTokens.textSm)
            }
            .padding(.horizontal, MacTokens.space5)
            .padding(.vertical, MacTokens.space6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "kore-note" else {
                session.openWeb(url, flip: NSEvent.modifierFlags.contains(.option))
                return .handled
            }
            session.openLink(url.host(percentEncoded: false).map { $0 + url.path(percentEncoded: false) } ?? url.path(percentEncoded: false))
            return .handled
        })
        .task {
            let vault = store.vault, path = note.path, title = note.title
            markdown = await Task.detached { Self.previewBody((try? vault.read(path)) ?? "", title: title) }.value
        }
    }

    /// The body without frontmatter or its title heading, its first 60
    /// lines, as a reader sees them: an X post or a video as its words, and
    /// no comment (`<!-- -->`, `%% %%`), so no snapshot JSON ever shows.
    nonisolated static func previewBody(_ text: String, title: String) -> String {
        var body = Substring(text)
        if body.hasPrefix("---"), let end = body.dropFirst(3).range(of: "\n---") { body = body[end.upperBound...] }
        var lines: [String] = []
        var comment: String?
        // A preview without its saved words is read from the web: never for a private note.
        let web = !NoteText.isPrivate(text)
        for raw in body.split(separator: "\n", omittingEmptySubsequences: false) {
            guard lines.count < 60 else { break }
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
        return NoteMarks.reading(lines.joined(separator: "\n"))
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
