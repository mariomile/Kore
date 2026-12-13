import SwiftUI

/// ⌘K: Kore's command palette (components/command-palette): a wide panel
/// over a soft wash, the results on the left, the selected note read on the
/// right, the keys along the foot. Type to search the vault (the index's
/// full text when there is one); Return opens, or makes a note of that name.
struct QuickOpen: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var query = ""
    @State private var results: [NoteSummary] = []
    @State private var selected = 0
    @FocusState private var focused: Bool
    /// The panel settles into place as it opens; typing works from the first frame.
    @State private var lifted = false
    /// The selection glides between rows under the arrow keys.
    @Namespace private var selection

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                MacTokens.surfaceApp.opacity(0.72)
                    .ignoresSafeArea()
                    .onTapGesture { close() }
                panel
                    .frame(width: min(896, geo.size.width - 128), height: min(500, geo.size.height - 120))
                    .scaleEffect(lifted ? 1 : 0.97, anchor: .top)
                    .offset(y: lifted ? 0 : -6)
                    .padding(.top, 82)
            }
        }
        .onAppear { focused = true; refresh(); withAnimation(MacTokens.swift) { lifted = true } }
        .onChange(of: query) { _, _ in selected = 0; refresh() }
        .onKeyPress(.downArrow) { selected = min(selected + 1, max(0, rows.count - 1)); return .handled }
        .onKeyPress(.upArrow) { selected = max(selected - 1, 0); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            TextField("Search notes, or > for commands…", text: $query)
                .textFieldStyle(.plain)
                .font(MacTokens.font(MacTokens.textBase))
                .focused($focused)
                .onSubmit(open)
                .padding(.horizontal, MacTokens.space4)
                .frame(height: 52)
            Rectangle().fill(MacTokens.border).frame(height: 1)
            HStack(spacing: 0) {
                list
                    .frame(width: 360)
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

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    Text(commandMode ? "COMMANDS" : query.isEmpty ? "RECENT" : "NOTES")
                        .font(MacTokens.font(MacTokens.text2xs, .medium))
                        .foregroundStyle(MacTokens.textMuted)
                        .padding(.horizontal, MacTokens.space3)
                        .padding(.top, MacTokens.space3)
                        .padding(.bottom, MacTokens.space1)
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
                        QuickRow(row: row, selected: i == selected, selection: selection)
                            .id(i)
                            .onTapGesture { selected = i; open() }
                    }
                }
                .padding(.horizontal, MacTokens.space2)
                .padding(.bottom, MacTokens.space2)
                .animation(MacTokens.swift, value: selected)
            }
            .scrollIndicators(.never)
            .onChange(of: selected) { _, i in proxy.scrollTo(i) }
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

    enum Row: Hashable {
        case note(NoteSummary)
        case create(String)
        case command(PaletteCommand)
    }

    /// `>` lists Kore's commands (Tauri's app-commands), filtered by the rest.
    private var commandMode: Bool { query.hasPrefix(">") }

    private var rows: [Row] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if commandMode {
            let rest = q.dropFirst().trimmingCharacters(in: .whitespaces).lowercased()
            return PaletteCommand.all.filter { rest.isEmpty || $0.matches(rest) }.map(Row.command)
        }
        var list = results.map(Row.note)
        if !q.isEmpty && !results.contains(where: { $0.title.caseInsensitiveCompare(q) == .orderedSame }) {
            list.append(.create(q))
        }
        if !q.isEmpty { list += PaletteCommand.all.filter { $0.matches(q.lowercased()) }.map(Row.command) }
        return list
    }

    private func refresh() {
        let q = query.trimmingCharacters(in: .whitespaces)
        if commandMode { results = []; return }
        if q.isEmpty {
            results = Array(store.notes.sorted { (store.opens[$0.path] ?? $0.modified) > (store.opens[$1.path] ?? $1.modified) }.prefix(30))
            return
        }
        Task {
            let found = await store.lookup(q)
            if query.trimmingCharacters(in: .whitespaces) == q { results = Array(found.notes.prefix(50)) }
        }
    }

    private func open() {
        guard rows.indices.contains(selected) else { return }
        switch rows[selected] {
        case .note(let note): session.go(.note(note.path))
        case .create(let title):
            if let note = store.createLinkedNote(title) { session.go(.note(note.path)) }
        case .command(let command): command.run(session, store)
        }
        close()
    }

    private func close() { session.showsQuickOpen = false }
}

private struct QuickRow: View {
    let row: QuickOpen.Row
    let selected: Bool
    let selection: Namespace.ID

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
                    .foregroundStyle(selected ? MacTokens.accent : MacTokens.textSecondary)
                Text(Self.title(note)).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: 0)
            case .create(let title):
                KoreIcon(name: "NotePlus", size: 16).foregroundStyle(MacTokens.accent)
                Text("Create “\(title)”").font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: 0)
            case .command(let command):
                KoreIcon(name: command.icon, size: 16)
                    .foregroundStyle(selected ? MacTokens.accent : MacTokens.textSecondary)
                Text(command.title).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(height: 32)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.accentSoft)
                    .matchedGeometryEffect(id: "selection", in: selection)
            }
        }
        .contentShape(Rectangle())
    }
}

/// One palette command (Tauri lib/commands/app-commands.ts): a title, its
/// search words, an icon, and what it does.
enum PaletteCommand: String, CaseIterable, Hashable {
    case today, allNotes, tasks, graph, chat, canvases, memory, insights, newNote, newCanvas

    static let all = allCases

    var title: String {
        switch self {
        case .today: "Daily notes"
        case .allNotes: "All notes"
        case .tasks: "Tasks"
        case .graph: "Graph"
        case .chat: "Chat"
        case .canvases: "Canvases"
        case .memory: "Memory"
        case .insights: "Insights"
        case .newNote: "New note"
        case .newCanvas: "New canvas"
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
        case .memory: ["agents", "episodes", "remember", "loops", "decisions", "cyber-brain"]
        case .insights: ["stats", "activity", "heatmap", "most linked", "dashboard"]
        case .newNote: ["create", "note"]
        case .newCanvas: ["create", "canvas", "whiteboard"]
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
        case .newNote: "NotePlus"
        case .memory: "Bot"
        case .insights: "Sym-chart"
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
        case .memory: session.go(.memory)
        case .insights: session.go(.insights)
        case .newNote: session.newNote()
        case .newCanvas: if let path = CanvasesPage.create(in: store) { session.go(.canvas(path)) }
        }
    }
}

/// The palette's right side: the note's title and its first lines, read.
struct NotePreview: View {
    let note: NoteSummary
    @Environment(VaultStore.self) private var store
    @State private var lines: [String] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                Text(note.displayTitle)
                    .font(MacTokens.font(MacTokens.text2xl, .bold))
                    .foregroundStyle(MacTokens.text)
                    .padding(.bottom, MacTokens.space2)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    if line.hasPrefix("• ") {
                        HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                            Circle().fill(MacTokens.textMuted).frame(width: 5, height: 5)
                            Text(ContextRail.readable(String(line.dropFirst(2))))
                        }
                    } else {
                        Text(ContextRail.readable(line))
                    }
                }
                .font(MacTokens.font(MacTokens.textSm))
                .foregroundStyle(MacTokens.text)
            }
            .padding(.horizontal, MacTokens.space5)
            .padding(.vertical, MacTokens.space6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .task {
            let vault = store.vault, path = note.path
            let text = await Task.detached { (try? vault.read(path)) ?? "" }.value
            lines = Self.readable(text, title: note.title)
        }
    }

    /// The body's lines without frontmatter, its title heading or Markdown marks.
    static func readable(_ text: String, title: String) -> [String] {
        var body = Substring(text)
        if body.hasPrefix("---"), let end = body.dropFirst(3).range(of: "\n---") { body = body[end.upperBound...] }
        var out: [String] = []
        for raw in body.split(separator: "\n", omittingEmptySubsequences: true).prefix(40) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line == "# " + title { continue }
            while line.hasPrefix("#") { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespaces)
            for marker in ["- [ ] ", "- [x] ", "* [ ] ", "- ", "* "] where line.hasPrefix(marker) {
                line = "• " + line.dropFirst(marker.count)
                break
            }
            if !line.isEmpty { out.append(line) }
        }
        return out
    }
}
