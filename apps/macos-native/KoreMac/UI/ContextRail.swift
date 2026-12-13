import SwiftUI

/// The right rail (components/context-sidebar): it describes the page in
/// front. A note shows its tasks, outline and properties; a day its calendar
/// and week; a folder what lives in it; All notes a preview; Tasks the
/// details of nothing yet. Always available, as in Tauri (Mario 2026-11-17).
struct ContextRail: View {
    let route: MacRoute
    /// The route the rail describes: it follows the page a frame later, so a
    /// page or tab change draws the page first and the rail's rebuild (tasks,
    /// outline, versions) never holds that frame back.
    @State private var shown: MacRoute?

    var body: some View {
        RailContent(route: shown ?? route)
            .task(id: route) {
                guard shown != nil else { shown = route; return }
                try? await Task.sleep(for: .milliseconds(10))
                if !Task.isCancelled { shown = route }
            }
    }
}

private struct RailContent: View {
    let route: MacRoute
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        let subject = AskSubject(route: route, store: store)
        if let subject, session.askingOn == subject.key {
            AskPanel(subject: subject)
        } else {
            VStack(spacing: 0) {
                details.frame(maxHeight: .infinity)
                if let subject { AskButton(subject: subject) }
            }
        }
    }

    @ViewBuilder private var details: some View {
        switch route {
        case .note(let path):
            NoteRail(path: path)
        case .today:
            DayRail(day: Date())
        case .day(let day):
            DayRail(day: day)
        case .folder(let folder):
            FolderRail(folder: folder)
        case .allNotes, .type, .tag:
            if let path = session.previewPath, let note = store.notes.first(where: { $0.path == path }) {
                NotePreview(note: note).id(path)
            } else {
                RailEmpty(icon: "Note", title: "Preview", detail: "Select a note to preview it here.")
            }
        case .chat:
            ChatRail()
        case .tasks, .graph, .canvases, .canvas, .memory, .insights, .trash, .file, .library, .base:
            RailEmpty(icon: "Info", title: "Details", detail: "Open a note to see its details here.")
        }
    }
}

// MARK: Pages

private struct NoteRail: View {
    let path: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        let note = store.notes.first { $0.path == path }
        let text = session.livePath == path ? session.liveText : ""
        ScrollView {
            VStack(alignment: .leading, spacing: MacTokens.space4) {
                RailHeader(icon: "Note", title: note?.displayTitle ?? (path as NSString).lastPathComponent,
                           subtitle: note.map { RailHeader.edited($0.modified) })
                let tasks = (store.tasks ?? []).filter { $0.notePath == path }
                if !tasks.isEmpty {
                    RailSection(title: "Tasks") {
                        ForEach(tasks) { task in
                            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                                Circle().strokeBorder(MacTokens.textMuted, lineWidth: 1).frame(width: 12, height: 12)
                                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                                Text(task.words.isEmpty ? task.text : task.words)
                                    .font(MacTokens.font(MacTokens.textXs))
                                    .foregroundStyle(MacTokens.textSecondary)
                                    .lineLimit(2)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                NoteOutline(path: path, text: text, title: note?.title)
                // icon, cover and cover_y are the page's chrome (the note header), not properties.
                let values = NoteText.frontmatterValues(text).filter { !["icon", "cover", "cover_y"].contains($0.key) }
                if !values.isEmpty {
                    RailSection(title: "Properties") {
                        ForEach(values, id: \.key) { item in
                            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space3) {
                                Text(item.key).foregroundStyle(MacTokens.textMuted).frame(width: 88, alignment: .leading).lineLimit(1)
                                Text(item.value.text).foregroundStyle(MacTokens.text).lineLimit(3).textSelection(.enabled)
                                Spacer(minLength: 0)
                            }
                            .font(MacTokens.font(MacTokens.textXs))
                            .padding(.vertical, 3)
                        }
                    }
                }
                NoteHistorySection(path: path)
                if let note { NoteActions(note: note) }
            }
            .padding(.bottom, MacTokens.space4)
        }
        .scrollIndicators(.never)
    }
}

/// The open note's headings as a jump list (Tauri note-outline-section):
/// read off the main thread so a long note opens at once, indented from
/// its shallowest heading (at most three steps), a click scrolls to it.
private struct NoteOutline: View {
    let path: String
    let text: String
    let title: String?
    @State private var headings: [ContextRail.Heading] = []
    @State private var showsAll = false
    /// A long book's hundreds of headings: the first ones, then all on a click.
    private static let firstShown = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !headings.isEmpty {
                let shallowest = headings.map(\.level).min() ?? 1
                let shown = showsAll ? headings : Array(headings.prefix(Self.firstShown))
                RailSection(title: "Outline") {
                    ForEach(shown, id: \.offset) { heading in
                        OutlineRow(heading: heading, depth: min(heading.level - shallowest, 3), top: heading.level == shallowest) {
                            NotificationCenter.default.post(name: .koreRevealOffset, object: path, userInfo: ["offset": heading.offset])
                        }
                    }
                    if shown.count < headings.count {
                        RailRow(title: "Show all \(headings.count) headings") { showsAll = true }
                    }
                }
            }
        }
        .task(id: text) {
            let text = text
            let title = title
            let found = await Task.detached(priority: .userInitiated) {
                ContextRail.headings(text).filter { !($0.level == 1 && $0.title == title) }
            }.value
            if found != headings { headings = found }
        }
        .onChange(of: path) { showsAll = false }
    }
}

private struct OutlineRow: View {
    let heading: ContextRail.Heading
    let depth: Int
    let top: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(heading.title.isEmpty ? "Untitled heading" : heading.title)
                .font(MacTokens.font(MacTokens.textXs, top ? .medium : .regular))
                .foregroundStyle(top ? MacTokens.text : MacTokens.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, MacTokens.space2 + CGFloat(depth) * MacTokens.space3)
                .padding(.trailing, MacTokens.space2)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                    .fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct DayRail: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacTokens.space3) {
                RailHeader(icon: "CalendarDays", title: day.formatted(.dateTime.weekday(.wide).month(.wide).day()), subtitle: "Daily note")
                DayCalendar(day: day)
                WeekCard(week: IsoWeek(date: day))
                    .padding(.horizontal, MacTokens.space2)
                DayEventsSection(day: day)
                OnThisDaySection(day: day)
                if let note = store.notes.first(where: { $0.path == store.daily.path(for: day) }) {
                    NoteHistorySection(path: note.path)
                    NoteActions(note: note)
                }
            }
            .padding(.bottom, MacTokens.space4)
        }
        .scrollIndicators(.never)
    }
}

private struct FolderRail: View {
    let folder: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        let inside = store.notes.filter { $0.folder == folder || $0.folder.hasPrefix(folder + "/") }
        let weekAgo = Date().addingTimeInterval(-7 * 86_400)
        let edited = inside.filter { $0.modified > weekAgo }.count
        let count = "\(inside.count) note\(inside.count == 1 ? "" : "s")"
        ScrollView {
            VStack(alignment: .leading, spacing: MacTokens.space4) {
                RailHeader(icon: "Folder", title: (folder as NSString).lastPathComponent,
                           subtitle: edited > 0 ? "\(count) · \(edited) edited this week" : count)
                let recent = inside.sorted { $0.modified > $1.modified }.prefix(8)
                if !recent.isEmpty {
                    RailSection(title: "Recently edited") {
                        ForEach(Array(recent)) { note in
                            RailRow(title: note.displayTitle, trailing: RelativeDay.recency(note.modified)) { session.go(.note(note.path)) }
                        }
                    }
                }
            }
            .padding(.bottom, MacTokens.space4)
        }
        .scrollIndicators(.never)
    }
}

/// "On this day" (on-this-day-section.tsx): notes created that day, then
/// each earlier year with its daily note as a card (the words written, not
/// just a date) and the notes made that day. Nothing when the vault has
/// nothing for the day: an empty box would only advertise a gap.
private struct OnThisDaySection: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var found = OnThisDay()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !found.isEmpty {
                FoldingRailSection(title: "On this day", key: "kore.mac.onThisDayShown") {
                    VStack(alignment: .leading, spacing: MacTokens.space4) {
                        if !found.made.isEmpty {
                            group("Created this day", nil) { rows(found.made) }
                        }
                        ForEach(found.years, id: \.year) { entry in
                            group(Self.yearsAgo(Calendar.current.component(.year, from: day) - entry.year), detail(entry.year)) {
                                if let daily = entry.daily {
                                    DailyCard(text: entry.excerpt.isEmpty ? daily.preview : entry.excerpt) { session.go(.day(Self.date(of: daily, in: store) ?? day)) }
                                }
                                rows(entry.made)
                            }
                        }
                    }
                }
            }
        }
        .task(id: "\(day.timeIntervalSince1970)-\(store.revision)") { found = await store.onThisDay(day) }
    }

    static func yearsAgo(_ years: Int) -> String { years == 1 ? "1 year ago" : "\(years) years ago" }

    static func date(of note: NoteSummary, in store: VaultStore) -> Date? { store.daily.date(of: note.path) }

    private func detail(_ year: Int) -> String? {
        var c = Calendar.current.dateComponents([.month, .day], from: day)
        c.year = year
        return Calendar.current.date(from: c)?.formatted(.dateTime.weekday(.abbreviated).year().locale(Locale(identifier: "en_US")))
    }

    private func group<Content: View>(_ label: String, _ detail: String?, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                Spacer(minLength: MacTokens.space2)
                if let detail { Text(detail).monospacedDigit() }
            }
            .font(MacTokens.font(MacTokens.text2xs, .medium))
            .foregroundStyle(MacTokens.textMuted)
            .padding(.bottom, 2)
            content()
        }
    }

    private func rows(_ notes: [NoteSummary]) -> some View {
        ForEach(notes) { note in
            RailRow(title: note.displayTitle) { session.go(.note(note.path)) }
        }
    }

    private struct DailyCard: View {
        let text: String
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                Text(text)
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textSecondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, MacTokens.space3)
                    .padding(.vertical, MacTokens.space2)
                    .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                        .fill(hovering ? MacTokens.surfaceHover : MacTokens.surfaceHover.opacity(0.6)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .padding(.bottom, MacTokens.space1)
        }
    }
}

// MARK: Pieces

/// The rail's head (rail-header.tsx): an icon tile, the title, a muted line.
struct RailHeader: View {
    let icon: String
    let title: String
    let subtitle: String?

    var body: some View {
        HStack(spacing: 10) {
            KoreIcon(name: icon, size: 16)
                .foregroundStyle(MacTokens.textSecondary)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.surfaceHover))
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(MacTokens.font(MacTokens.textSm, .semibold))
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(MacTokens.font(MacTokens.text2xs))
                        .foregroundStyle(MacTokens.textMuted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    /// "edited at 6:13pm" today, "edited yesterday", "edited Dec 9" before.
    static func edited(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return "edited at " + RelativeDay.recency(date)
        }
        if calendar.isDateInYesterday(date) { return "edited yesterday" }
        return "edited " + date.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// A rail section (sidebar-section.tsx): a muted title over a quiet card.
struct RailSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            Text(title)
                .font(MacTokens.font(MacTokens.textXs))
                .foregroundStyle(MacTokens.textMuted)
                .padding(.horizontal, MacTokens.space4)
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, MacTokens.space4)
                .padding(.vertical, MacTokens.space2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).strokeBorder(MacTokens.border))
                .padding(.horizontal, MacTokens.space2)
        }
    }
}

/// A rail card whose header folds it, closed until opened (On this day,
/// as Tauri's; Mario 2026-12-13). The choice is kept.
struct FoldingRailSection<Content: View>: View {
    let title: String
    @AppStorage private var open: Bool
    let content: Content

    init(title: String, key: String, @ViewBuilder content: () -> Content) {
        self.title = title
        _open = AppStorage(wrappedValue: false, key)
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            Button { withAnimation(MacTokens.swift) { open.toggle() } } label: {
                HStack(spacing: MacTokens.space1) {
                    Text(title).font(MacTokens.font(MacTokens.textXs))
                    KoreIcon(name: "ChevronDown", size: 12)
                        .rotationEffect(.degrees(open ? 0 : -90))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(MacTokens.textMuted)
                .frame(minHeight: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, MacTokens.space4)
            if open {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.horizontal, MacTokens.space4)
                    .padding(.vertical, MacTokens.space2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).strokeBorder(MacTokens.border))
                    .padding(.horizontal, MacTokens.space2)
                    .transition(.opacity)
            }
        }
    }
}

/// A row in a rail card: a title and a muted trailing label.
struct RailRow: View {
    let title: String
    var trailing: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                if let trailing { Text(trailing).font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted) }
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(hovering ? 0.8 : 1)
        .onHover { hovering = $0 }
    }
}

/// Note actions (note-actions-section.tsx): pin, show in Finder, copy link.
private struct NoteActions: View {
    let note: NoteSummary
    @Environment(VaultStore.self) private var store

    var body: some View {
        RailSection(title: "Note actions") {
            action(note.pinned ? "PinOff" : "Pin", note.pinned ? "Unpin this note" : "Pin this note") {
                Task { await store.setPinned(!note.pinned, note: note) }
            }
            action("FolderOpen", "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.vault.url(for: note.path)]) }
            action("Link", "Copy link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("[[\(note.displayTitle)]]", forType: .string)
            }
        }
    }

    private func action(_ icon: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: icon, size: 16).foregroundStyle(MacTokens.textSecondary)
                Text(label).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The empty rail of a page with nothing selected (Preview, Details).
private struct RailEmpty: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: MacTokens.space2) {
            KoreIcon(name: icon, size: 18)
                .foregroundStyle(MacTokens.textSecondary)
                .frame(width: 44, height: 44)
                .background(Circle().fill(MacTokens.surfaceHover))
                .padding(.bottom, MacTokens.space2)
            Text(title).font(MacTokens.font(MacTokens.textSm, .semibold)).foregroundStyle(MacTokens.text)
            Text(detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).multilineTextAlignment(.center)
        }
        .padding(MacTokens.space6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension ContextRail {
    struct Heading: Hashable, Sendable {
        let level: Int
        let title: String
        /// Where its line starts, in UTF-16 (the editor's units).
        let offset: Int
    }

    /// The note's headings, fences skipped.
    nonisolated static func headings(_ text: String) -> [Heading] {
        var inFence = false
        var out: [Heading] = []
        var offset = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            defer { offset += line.utf16.count + 1 }
            if line.hasPrefix("```") { inFence.toggle(); continue }
            guard !inFence, line.hasPrefix("#"), let level = MacMarkdownStyler.headingLevel(String(line)) else { continue }
            out.append(Heading(level: level, title: String(line.dropFirst(level + 1)), offset: offset))
        }
        return out
    }

    /// A backlink's line as the editor shows it: `[[Target|alias]]` reads as
    /// its words in the link colour, never with its brackets.
    static func readable(_ context: String) -> AttributedString {
        var out = AttributedString()
        var rest = Substring(context)
        while let open = rest.range(of: "[["), let close = rest[open.upperBound...].range(of: "]]") {
            out += AttributedString(String(rest[..<open.lowerBound]))
            let inner = rest[open.upperBound..<close.lowerBound]
            let shown = inner.split(separator: "|", maxSplits: 1).last.map(String.init) ?? String(inner)
            var link = AttributedString(shown)
            link.foregroundColor = MacTokens.accent
            out += link
            rest = rest[close.upperBound...]
        }
        out += AttributedString(String(rest))
        return out
    }
}

/// The chat's rail (chat context panel): the notes this conversation read,
/// changed or named, newest first; a click opens one.
private struct ChatRail: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        let notes = self.notes
        if notes.isEmpty {
            RailEmpty(icon: "Note", title: "Notes in this chat", detail: "Notes this chat reads show up here.")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: MacTokens.space4) {
                    RailHeader(icon: "Chat", title: "Notes in this chat",
                               subtitle: "\(notes.count) note\(notes.count == 1 ? "" : "s")")
                    RailSection(title: "Notes") {
                        ForEach(notes) { note in
                            RailRow(title: note.displayTitle, trailing: note.folder.isEmpty ? nil : note.folder) { session.go(.note(note.path)) }
                        }
                    }
                }
                .padding(.bottom, MacTokens.space4)
            }
        }
    }

    private var notes: [NoteSummary] {
        let byPath = Dictionary(store.notes.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let byTitle = Dictionary(store.notes.map { ($0.title.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>(), out: [NoteSummary] = []
        for message in session.chat.current.messages.reversed() {
            let named = message.activity.flatMap(\.paths).compactMap { byPath[$0] }
                + MacMarkdownText.links(message.text).compactMap { byTitle[$0.lowercased()] ?? byPath[$0] ?? byPath[$0 + ".md"] }
            for note in named where seen.insert(note.path).inserted { out.append(note) }
        }
        return out
    }
}

// MARK: Ask about this page

/// What the rail's "Ask about this …" talks about (page-ask.tsx): a note or
/// a day rides along with the question; a folder names itself before it.
struct AskSubject {
    let key: String
    let noun: String
    let note: NoteSummary?
    let folder: String?

    @MainActor init?(route: MacRoute, store: VaultStore) {
        switch route {
        case .note(let path):
            key = "note:" + path; noun = "note"; folder = nil
            note = store.notes.first { $0.path == path }
        case .today, .day:
            let day = if case .day(let d) = route { d } else { Date() }
            let path = store.daily.path(for: day)
            key = "day:" + path; noun = "day"; folder = nil
            note = store.notes.first { $0.path == path }
        case .folder(let name):
            key = "folder:" + name; noun = "folder"; folder = name; note = nil
        default:
            return nil
        }
    }

    var preface: String {
        folder.map { "About my folder \"\($0)\" (search and read the notes under \($0)/ first, and keep the answer about it): " } ?? ""
    }
}

/// The quiet field at the foot of the rail: pressing it turns the rail into
/// a conversation about this page.
private struct AskButton: View {
    let subject: AskSubject
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        Button {
            let chat = session.chat
            if session.askingOn != subject.key {
                chat.newChat()
                if let note = subject.note { chat.attached = [note] }
            }
            withAnimation(MacTokens.swift) { session.askingOn = subject.key }
        } label: {
            HStack(spacing: 10) {
                KoreIcon(name: "Sparkles", size: 16).foregroundStyle(MacTokens.accent)
                Text("Ask about this \(subject.noun)")
                    .font(MacTokens.font(MacTokens.textSm))
                    .foregroundStyle(hovering ? MacTokens.textSecondary : MacTokens.textMuted)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                .fill(hovering ? MacTokens.surfaceHover : MacTokens.surfaceApp))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .padding(MacTokens.space2)
    }
}

/// The rail while asking: back to the details, the chat, a way to the Chat page.
private struct AskPanel: View {
    let subject: AskSubject
    @Environment(MacSession.self) private var session

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: MacTokens.space2) {
                roundButton("ChevronLeft", "Back to details") {
                    withAnimation(MacTokens.swift) { session.askingOn = nil }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("Ask about this \(subject.noun)")
                        .font(MacTokens.font(MacTokens.textSm, .semibold))
                        .foregroundStyle(MacTokens.text)
                        .lineLimit(1)
                    if let note = subject.note {
                        Text("Focused on \(note.displayTitle)")
                            .font(MacTokens.font(MacTokens.text2xs))
                            .foregroundStyle(MacTokens.textMuted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                roundButton("Chat", "Open in Chat") {
                    session.askingOn = nil
                    session.go(.chat)
                }
            }
            .padding(.horizontal, MacTokens.space2)
            .padding(.top, 10)
            ChatMessages(chat: session.chat, inset: MacTokens.space4)
            ChatComposer(chat: session.chat, placeholder: "Ask about this \(subject.noun)", preface: subject.preface)
                .padding(.horizontal, MacTokens.space2)
                .padding(.bottom, MacTokens.space2)
        }
    }

    private func roundButton(_ icon: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            KoreIcon(name: icon, size: 16)
                .foregroundStyle(MacTokens.textMuted)
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
