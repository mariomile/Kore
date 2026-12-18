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
        if let subject, session.askingOn == subject.key {
            PageAskPanel(subject: subject)
                .frame(maxHeight: .infinity)
                .transition(.opacity)
        } else {
            VStack(spacing: 0) {
                details.frame(maxHeight: .infinity)
                if let subject { AskComposer(subject: subject) }
            }
            .transition(.opacity)
        }
    }

    /// What the page's "Ask about this …" focuses on; nil where there is
    /// nothing to ask about (context-sidebar.tsx askSubjectFor).
    private var subject: AskSubject? {
        switch route {
        case .note(let path): AskSubject.note(path, store: store)
        case .today: AskSubject.day(Date(), store: store)
        case .day(let day): AskSubject.day(day, store: store)
        case .folder(let folder): AskSubject.folder(folder)
        default: nil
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
            if let path = session.previewPath, let note = store.note(at: path) {
                NotePreview(note: note).id(path)
            } else {
                RailEmpty(icon: "Note", title: "Preview", detail: "Select a note to preview it here.")
            }
        case .chat:
            ChatRail()
        case .tasks, .graph, .canvases, .canvas, .memory, .insights, .activity, .trash, .file, .library, .base, .browser, .launcher:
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
        let note = store.note(at: path)
        let text = session.livePath == path ? session.liveText : ""
        ScrollView {
            VStack(alignment: .leading, spacing: MacTokens.space4) {
                RailHeader(icon: "Note", title: note?.displayTitle ?? (path as NSString).lastPathComponent,
                           subtitle: note.map { RailHeader.edited($0.modified) })
                let tasks = (store.tasks ?? []).filter { $0.notePath == path }
                if !tasks.isEmpty {
                    RailSection(title: "Tasks", count: tasks.count) {
                        ForEach(tasks) { task in
                            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                                Circle().strokeBorder(MacTokens.textSecondary, lineWidth: 1.25).frame(width: 14, height: 14)
                                    .onFirstTextLine(MacTokens.textXs)
                                Text(task.words.isEmpty ? task.text : task.words)
                                    .font(MacTokens.row)
                                    .foregroundStyle(MacTokens.text)
                                    .lineLimit(2)
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: MacTokens.rowSingle)
                        }
                    }
                }
                NoteOutline(path: path, text: text, title: note?.title)
                LocalGraphSection(path: path)
                NoteActions(path: path, showTrash: note != nil)
                NoteHistorySection(path: path)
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
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
    }
}

private struct DayRail: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    /// The sections under the calendar come a frame after it, so the
    /// rail's rebuild after a page change is two short turns, not one long.
    @State private var calendarReady = false
    @State private var below = false

    /// The day's note, found by its path.
    static func dailyNote(for day: Date, in store: VaultStore) -> NoteSummary? {
        let path = store.daily.path(for: day)
        return store.note(at: path)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacTokens.space3) {
                RailHeader(icon: "CalendarDays", title: day.formatted(.dateTime.weekday(.wide).month(.wide).day()), subtitle: "Daily note")
                if calendarReady {
                    DayCalendar(day: day)
                    WeekCard(week: IsoWeek(date: day))
                        .padding(.horizontal, MacTokens.space2)
                }
                if below {
                    DayEventsSection(day: day)
                    OnThisDaySection(day: day)
                    NoteActions(path: store.daily.path(for: day))
                    NoteHistorySection(path: store.daily.path(for: day))
                }
            }
            .padding(.bottom, MacTokens.space4)
        }
        .scrollIndicators(.never)
        .task(id: Calendar.current.startOfDay(for: day)) {
            below = false
            // Commit the header before building the month’s interactive cells.
            if !calendarReady {
                await Task.yield()
                guard !Task.isCancelled else { return }
                calendarReady = true
            }
            try? await Task.sleep(for: .milliseconds(10))
            if !Task.isCancelled { below = true }
        }
    }
}

private struct FolderRail: View {
    let folder: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    @State private var summary: (folder: String, subtitle: String, recent: [NoteSummary])?

    var body: some View {
        let current = summary?.folder == folder ? summary : nil
        ScrollView {
            VStack(alignment: .leading, spacing: MacTokens.space4) {
                RailHeader(icon: "Folder", title: (folder as NSString).lastPathComponent,
                           subtitle: current?.subtitle ?? "Loading…")
                if let recent = current?.recent, !recent.isEmpty {
                    RailSection(title: "Recently edited") {
                        ForEach(recent) { note in
                            RailRow(title: note.displayTitle, trailing: RelativeDay.recency(note.modified)) { session.go(.note(note.path)) }
                        }
                    }
                }
            }
            .padding(.bottom, MacTokens.space4)
        }
        .scrollIndicators(.never)
        .task(id: "\(store.notesVersion)-\(folder)") {
            let notes = store.notes, folder = self.folder
            let result = await Task.detached(priority: .userInitiated) {
                let inside = notes.filter { $0.folder == folder || $0.folder.hasPrefix(folder + "/") }
                let weekAgo = Date().addingTimeInterval(-7 * 86_400)
                let edited = inside.count { $0.modified > weekAgo }
                let count = "\(inside.count) note\(inside.count == 1 ? "" : "s")"
                let subtitle = edited > 0 ? "\(count) · \(edited) edited this week" : count
                return (folder, subtitle, Array(inside.sorted { $0.modified > $1.modified }.prefix(8)))
            }.value
            if !Task.isCancelled { summary = result }
        }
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
                FoldingRailSection(title: "On this day", open: Bindable(session).onThisDayOpen) {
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
            .buttonStyle(.korePlain)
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
            // A plain glyph, no tile (§5: discs only for avatars and logos).
            KoreIcon(name: icon, size: 16)
                .foregroundStyle(MacTokens.textSecondary)
                .frame(width: 20)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(MacTokens.headline)
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(MacTokens.secondary)
                        .foregroundStyle(MacTokens.textMuted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, MacTokens.space4)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    /// "edited at 6:13pm" today, "edited yesterday", "edited Dec 9" before.
    static func edited(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return "Edited at " + RelativeDay.recency(date)
        }
        if calendar.isDateInYesterday(date) { return "Edited yesterday" }
        return "Edited " + date.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// A rail section (sidebar-section.tsx): a muted title over a quiet card.
struct RailSection<Content: View>: View {
    let title: String
    var count: Int? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            HStack(spacing: MacTokens.space1) {
                Text(title).foregroundStyle(MacTokens.textSecondary)
                if let count { Text("\(count)").foregroundStyle(MacTokens.textMuted).monospacedDigit() }
            }
            .font(MacTokens.secondary)
            .padding(.horizontal, MacTokens.space4)
            VStack(alignment: .leading, spacing: 0) { content }
                .railTone()
        }
    }
}

extension View {
    /// A rail card: the surface's tone, radius 12, content 12 inside (§11).
    func railTone() -> some View {
        padding(.horizontal, MacTokens.space3)
            .padding(.vertical, MacTokens.space1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
            .padding(.horizontal, MacTokens.space2)
    }
}

/// A property's value as Kore shows it: tags as tag chips, a select in its
/// colour, a [[link]] as a link, a date in words, a yes/no as a box.
struct RailProperty: View {
    let value: FrontmatterValue
    let field: SchemaProperty?
    let key: String
    @Environment(MacSession.self) private var session

    static func label(_ key: String) -> String { key.prefix(1).uppercased() + key.dropFirst() }

    var body: some View {
        switch value {
        case .bool(let on):
            ZStack {
                Circle().strokeBorder(on ? .clear : MacTokens.textSecondary, lineWidth: 1.25)
                if on { Circle().fill(MacTokens.accentFill); KoreIcon(name: "Check", size: 10).foregroundStyle(MacTokens.textOnAccent) }
            }
            .frame(width: 14, height: 14)
        case .list(let items) where key == "tags":
            chips(items.map { "#" + $0 })
        case .list(let items):
            if field.map({ ["select", "multiselect", "status"].contains($0.type) }) == true {
                HStack(spacing: MacTokens.space1) { ForEach(items, id: \.self) { OptionBadge(option: $0, colors: field?.colors ?? [:]) } }
            } else {
                Text(items.joined(separator: ", ")).foregroundStyle(MacTokens.text).lineLimit(2)
            }
        case .string(let text) where key == "tags":
            chips(text.split(separator: ",").map { "#" + $0.trimmingCharacters(in: .whitespaces) })
        case .string(let text):
            if let field, ["select", "status"].contains(field.type), !text.isEmpty {
                OptionBadge(option: text, colors: field.colors)
            } else if text.hasPrefix("[["), text.hasSuffix("]]") {
                let target = String(text.dropFirst(2).dropLast(2)).components(separatedBy: "|")
                Button { session.openLink(target[0]) } label: {
                    Text(target.last ?? target[0]).foregroundStyle(MacTokens.accent).lineLimit(1)
                }
                .buttonStyle(.korePlain)
            } else if let day = Self.isoDay.date(from: text) {
                Text(day.formatted(.dateTime.day().month(.abbreviated).year())).foregroundStyle(MacTokens.text)
            } else {
                Text(text).foregroundStyle(MacTokens.text).lineLimit(3).textSelection(.enabled)
            }
        case .number:
            Text(value.text).foregroundStyle(MacTokens.text).monospacedDigit()
        }
    }

    private func chips(_ tags: [String]) -> some View {
        HStack(spacing: MacTokens.space1) {
            ForEach(tags, id: \.self) { tag in
                Text(tag).font(MacTokens.control).foregroundStyle(MacTokens.accentSoftText)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(MacTokens.accentSoft))
            }
        }
    }

    private static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

/// A rail card whose header folds it (On this day, Tauri #1007).
struct FoldingRailSection<Content: View>: View {
    let title: String
    @Binding var open: Bool
    let content: Content

    init(title: String, open: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.title = title
        _open = open
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            Button { withAnimation(MacTokens.snappy) { open.toggle() } } label: {
                HStack(spacing: MacTokens.space1) {
                    Text(title).font(MacTokens.secondary)
                    KoreIcon(name: "ChevronDown", size: 12)
                        .rotationEffect(.degrees(open ? 0 : -90))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(MacTokens.textMuted)
                .frame(minHeight: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .padding(.horizontal, MacTokens.space4)
            if open {
                VStack(alignment: .leading, spacing: 0) { content }
                    .railTone()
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
                Text(title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                if let trailing { Text(trailing).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted) }
            }
            .frame(minHeight: MacTokens.rowSingle)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .opacity(hovering ? 0.8 : 1)
        .onHover { hovering = $0 }
    }
}

/// Note actions (note-actions-section.tsx), the same rows as Tauri: pin,
/// lock, share with a private link, export, who wrote each line, and on a
/// note (not a day) Move to Trash. A day not written yet takes them too:
/// the first one writes its file.
private struct NoteActions: View {
    let path: String
    var showTrash = false
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @AppStorage(LineAuthors.showAllKey) private var lineAuthors = false
    @State private var sharing = false
    @State private var canShare = false

    private var text: String {
        session.livePath == path && !session.liveText.isEmpty ? session.liveText : (try? store.vault.read(path)) ?? ""
    }

    var body: some View {
        let text = self.text
        let pinned = NoteText.frontmatterValues(text).first { $0.key == "pinned" }?.value.text == "true"
        let locked = NoteText.isPrivate(text)
        let gist = NoteGist.record(in: text)
        RailSection(title: "Note actions") {
            action("Pin", pinned ? "Un-pin this note" : "Pin this note", active: pinned) {
                FileActions.edit(path, store: store, session: session) { NoteText.settingFrontmatter($0, key: "pinned", value: pinned ? nil : "true") }
            }
            action("Lock", locked ? "Unlock note" : "Lock note", active: locked) {
                FileActions.edit(path, store: store, session: session) { NoteText.settingProperty($0, key: "private", value: locked ? nil : .bool(true)) }
            }
            .help("Locks this note out of AI. Backup and sync still include it.")
            if !locked, canShare {
                action("Cloud", sharing ? "Publishing…" : gist == nil ? "Share with private link" : "Unpublish link", active: gist != nil) { share(gist) }
                    .disabled(sharing)
                if let gist {
                    action("Link", "Copy private link") { copy(gist.url) }
                }
            }
            action("Share", "Export as HTML") {
                if let note = store.note(at: path) { FileActions.exportHTML(note, store: store) }
            }
            action("Bot", lineAuthors ? "Hide who wrote each line" : "Show who wrote each line", active: lineAuthors) {
                lineAuthors.toggle()
                MacAppearance.changed()
            }
            if showTrash, let note = store.note(at: path) {
                action("Trash", "Move to Trash") { Task { _ = try? await store.trash(note) } }
            }
        }
        // A keychain lookup can wait for user interaction. Never do it
        // synchronously in body or repeat it on each editor update.
        .task(id: locked) {
            guard !locked, !MacSession.isPreviewRun else { return }
            let available = await Task.detached(priority: .utility) { GitBackup.token() != nil }.value
            guard !Task.isCancelled else { return }
            canShare = available
        }
    }

    private func copy(_ url: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
    }

    private func share(_ gist: NoteGist.Record?) {
        sharing = true
        let title = store.note(at: path)?.displayTitle ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let text = self.text
        Task {
            defer { sharing = false }
            do {
                if let gist {
                    try await NoteGist.unpublish(gist, token: GitBackup.token())
                    FileActions.edit(path, store: store, session: session) { NoteGist.setting(nil, in: $0) }
                } else {
                    let published = try await NoteGist.publish(text: text, title: title, token: GitBackup.token())
                    FileActions.edit(path, store: store, session: session) { NoteGist.setting(published.record, in: $0) }
                    copy(published.url)
                }
            } catch {
                FileActions.fail(error, doing: gist == nil ? "publish the note" : "unpublish the link")
            }
        }
    }

    private func action(_ icon: String, _ label: String, active: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: icon, size: 16).foregroundStyle(active ? MacTokens.accent : MacTokens.textSecondary)
                Text(label).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
    }
}

/// The empty rail of a page with nothing selected (Preview, Details).
private struct RailEmpty: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: MacTokens.space2) {
            KoreIcon(name: icon, size: 20)
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.bottom, MacTokens.space1)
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
