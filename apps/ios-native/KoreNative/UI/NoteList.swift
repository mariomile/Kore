import SwiftUI

/// All notes, laid out like Kore's iPhone All notes (mobile/screens/all-notes.tsx):
/// a search pill with the sort button and the list/cards toggle, filter chips
/// under it, then the notes as rows or as a two-column grid of cards. Search
/// happens right here, as in Kore, not on a tab of its own.
struct NoteListScreen: View {
    @Environment(VaultStore.self) private var store
    @Binding var path: [NoteSummary]
    @AppStorage("kore.allNotes.layout") private var layout = Layout.list
    @AppStorage("kore.allNotes.sort") private var sort = Sort.modified
    @State private var query = ""
    @State private var folder: String?
    @State private var pinnedOnly = false
    @State private var tag: String?
    @State private var tagged: Set<String>?
    @State private var picking: Picking?
    @FocusState private var searchFocused: Bool
    @Namespace private var zoom

    enum Layout: String { case list, grid }
    enum Sort: String { case modified, title }
    enum Picking: String, Identifiable { case folders, tags; var id: String { rawValue } }

    var body: some View {
        let notes = shown
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                chips
                    .padding(.top, Tokens.space3)
                    .padding(.bottom, Tokens.space4)
                if layout == .grid {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: Tokens.space3), GridItem(.flexible(), spacing: Tokens.space3)], spacing: Tokens.space3) {
                        ForEach(notes) { note in
                            NoteRowButton(note: note, zoom: zoom, open: { path.append($0) }) { NoteCard(note: note) }
                        }
                    }
                    .padding(.horizontal, Tokens.space4)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(notes) { note in
                            NoteRowButton(note: note, zoom: zoom, open: { path.append($0) }, swipe: true) { NoteRow(note: note, highlight: query) }
                        }
                    }
                    .padding(.horizontal, Tokens.space2)
                }
            }
            .padding(.bottom, Tokens.space4)
            .animation(.snappy, value: layout)
        }
        .scrollDismissesKeyboard(.immediately)
        .contentMargins(.bottom, KoreTabBar.clearance, for: .scrollContent)
        .background(Color(token: Tokens.surfaceApp))
        .overlay {
            if let empty = emptyState(notes) {
                empty.padding(.top, 120)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: NoteSummary.self) { note in
            // iOS 18+ zoom: the row grows into the page and shrinks back on swipe.
            NoteEditorScreen(note: note)
                // A new note replacing the open one (New Note shortcut) must get a
                // fresh editor, not the old one's text under a new path.
                .id(note.path)
                .navigationTransition(.zoom(sourceID: note.id, in: zoom))
        }
        .onChange(of: query) { _, q in store.search(q) }
        // "Search in Kore" from Siri or a Shortcut.
        .task(id: IntentInbox.shared.search) {
            guard let words = IntentInbox.shared.search else { return }
            IntentInbox.shared.search = nil
            query = words
        }
        .task(id: tag) {
            guard let tag else { tagged = nil; return }
            tagged = Set(await store.notes(tagged: tag).map(\.path))
        }
        .sheet(item: $picking) { kind in
            switch kind {
            case .folders:
                FilterPicker(title: "Folders", icon: "Folder", items: folderCounts, selected: folder) { folder = $0 }
            case .tags:
                TagPicker(selected: tag) { tag = $0 }
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Tokens.space2) {
            SearchPill(placeholder: "Search anything…", text: $query, focused: $searchFocused)

            Menu {
                Picker("Sort", selection: $sort) {
                    Label("Last edited", image: "SortVertical").tag(Sort.modified)
                    Label("Title", image: "List").tag(Sort.title)
                }
            } label: {
                KoreIcon(name: "SortVertical", size: 20)
                    .foregroundStyle(Color(token: Tokens.text))
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(Color(token: Tokens.surfaceActive)))
            }
            .accessibilityLabel("Sort")

            LayoutToggle(layout: $layout)
        }
        .padding(.horizontal, Tokens.space4)
        .padding(.top, Tokens.space2)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Tokens.space2) {
                FilterChip(title: folder.map { ($0 as NSString).lastPathComponent } ?? "Folders", icon: "Folder", active: folder != nil, menu: true) {
                    picking = .folders
                }
                FilterChip(title: "Pinned", icon: "Pin", active: pinnedOnly, menu: false) {
                    withAnimation(.snappy) { pinnedOnly.toggle() }
                }
                FilterChip(title: tag.map { "#" + $0 } ?? "Tags", icon: "Hash", active: tag != nil, menu: true) {
                    picking = .tags
                }
            }
            .padding(.horizontal, Tokens.space4)
        }
        .sensoryFeedback(.selection, trigger: pinnedOnly)
    }

    // MARK: Data

    private var shown: [NoteSummary] {
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        var notes = searching ? (store.searchResults ?? []) : store.notes
        if let folder { notes = notes.filter { $0.folder == folder || $0.folder.hasPrefix(folder + "/") } }
        if pinnedOnly { notes = notes.filter(\.pinned) }
        if let tagged { notes = notes.filter { tagged.contains($0.path) } }
        // Search keeps the index's ranking; the list follows the sort.
        if !searching, sort == .title {
            notes.sort { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
        }
        return notes
    }

    private var folderCounts: [FilterPicker.Item] {
        var counts: [String: Int] = [:]
        for note in store.notes where !note.folder.isEmpty { counts[note.folder, default: 0] += 1 }
        return counts.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { FilterPicker.Item(value: $0, count: counts[$0] ?? 0) }
    }

    private func emptyState(_ notes: [NoteSummary]) -> EmptyState? {
        guard store.loaded, notes.isEmpty else { return nil }
        let typed = query.trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty {
            guard store.searchResults != nil else { return nil }
            return EmptyState(title: "No results", icon: "SearchOff", message: "Nothing in your vault matches “\(typed)”.")
        }
        if folder != nil || pinnedOnly || tag != nil {
            return EmptyState(title: "No notes here", icon: "Notes", message: "No note matches these filters.")
        }
        return EmptyState(title: "No notes yet", icon: "Notes", message: "Tap + to write your first one.")
    }
}

/// Kore's search field (mobile/search-input.tsx): a white pill with the
/// search glyph and a clear button once there is text.
struct SearchPill: View {
    let placeholder: String
    @Binding var text: String
    var focused: FocusState<Bool>.Binding? = nil
    @FocusState private var ownFocus: Bool

    var body: some View {
        HStack(spacing: Tokens.space2) {
            KoreIcon(name: "Search", size: 18)
                .foregroundStyle(Color(token: Tokens.textMuted))
            TextField(placeholder, text: $text)
                .font(.inter(16))
                .foregroundStyle(Color(token: Tokens.text))
                .focused(focused ?? $ownFocus)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    KoreIcon(name: "Close", size: 16)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(width: 32, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, Tokens.space4)
        .padding(.trailing, Tokens.space2)
        .frame(height: 48)
        .background(Capsule().fill(Color(token: Tokens.surface)))
        .contentShape(Capsule())
        .onTapGesture { if let focused { focused.wrappedValue = true } else { ownFocus = true } }
    }
}

/// Kore's list/cards switch (mobile/layout-toggle.tsx): two round buttons on
/// a tone track, the chosen one on the page surface.
struct LayoutToggle: View {
    @Binding var layout: NoteListScreen.Layout
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            option(.list, icon: "List", label: "List")
            option(.grid, icon: "LayoutGrid", label: "Cards")
        }
        .padding(2)
        .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
        .sensoryFeedback(.selection, trigger: layout)
    }

    private func option(_ value: NoteListScreen.Layout, icon: String, label: String) -> some View {
        Button {
            withAnimation(.snappy) { layout = value }
        } label: {
            KoreIcon(name: icon, size: 20)
                .foregroundStyle(Color(token: layout == value ? Tokens.text : Tokens.textSecondary))
                .frame(width: 44, height: 44)
                .background {
                    if layout == value {
                        Circle()
                            .fill(Color(token: Tokens.surface))
                            .matchedGeometryEffect(id: "thumb", in: thumb)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(layout == value ? .isSelected : [])
    }
}

/// A filter pill under the search field. Active is the accent's soft tone.
struct FilterChip: View {
    let title: String
    let icon: String
    let active: Bool
    let menu: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.space1 + 2) {
                KoreIcon(name: icon, size: 18)
                Text(title)
                    .font(.inter(15, .medium))
                    .lineLimit(1)
                if menu {
                    KoreIcon(name: "ChevronDown", size: 14)
                        .opacity(0.7)
                }
            }
            .foregroundStyle(Color(token: active ? Tokens.accentSoftText : Tokens.textSecondary))
            .padding(.horizontal, Tokens.space4)
            .frame(height: 44)
            .background {
                Capsule().fill(Color(token: active ? Tokens.accentSoft : Tokens.surfaceApp))
                Capsule().strokeBorder(Color(token: active ? .clear : Tokens.rule), lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// A Kore list row: the title with the day on the right, one line of the note
/// under it (mobile/note-row-list.tsx).
struct NoteRow: View {
    let note: NoteSummary
    /// The search query: its words are marked in the title and the preview,
    /// as Kore's search results mark them.
    var highlight = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                Text(marked(note.displayTitle))
                    .font(.inter(16, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                if note.pinned {
                    KoreIcon(name: "Pin", size: 14)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                }
                Spacer(minLength: Tokens.space2)
                Text(note.modified.koreShort)
                    .font(.inter(13))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .monospacedDigit()
            }
            if !note.preview.isEmpty {
                Text(marked(note.preview))
                    .font(.inter(14))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, Tokens.space3)
        .padding(.vertical, Tokens.space3)
        .contentShape(Rectangle())
    }

    private func marked(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        for word in highlight.split(separator: " ") where word.count > 1 {
            var from = out.startIndex
            while from < out.endIndex,
                  let range = out[from...].range(of: String(word), options: [.caseInsensitive, .diacriticInsensitive]) {
                out[range].backgroundColor = Color(token: Tokens.accentSoft)
                out[range].foregroundColor = Color(token: Tokens.text)
                from = range.upperBound
            }
        }
        return out
    }
}

/// A Kore card (mobile/note-card-grid.tsx): the title, the note's opening
/// lines, the day at the foot, on a rounded page.
struct NoteCard: View {
    let note: NoteSummary

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.space1) {
                Text(note.displayTitle)
                    .font(.inter(15, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if note.pinned {
                    Spacer(minLength: 0)
                    KoreIcon(name: "Pin", size: 14)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                }
            }
            Text(note.preview)
                .font(.inter(14))
                .lineSpacing(4)
                .foregroundStyle(Color(token: Tokens.text))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                // The last lines fade out instead of cutting off on a word.
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            Text(note.modified.koreShort)
                .font(.inter(12))
                .foregroundStyle(Color(token: Tokens.textMuted))
        }
        .padding(Tokens.space4)
        .frame(maxWidth: .infinity, minHeight: 216, maxHeight: 216, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl * 1.25, style: .continuous).fill(Color(token: Tokens.surface)))
        .contentShape(RoundedRectangle(cornerRadius: Tokens.radius2xl * 1.25, style: .continuous))
    }
}

/// Picks one value to filter by (a folder), with how many notes each holds.
struct FilterPicker: View {
    struct Item: Identifiable, Hashable { let value: String; let count: Int; var id: String { value } }

    let title: String
    let icon: String
    let items: [Item]
    let selected: String?
    let pick: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""

    var body: some View {
        NavigationStack {
            let shown = items.filter { filter.isEmpty || $0.value.localizedStandardContains(filter) }
            List {
                if selected != nil {
                    row(label: "All notes", icon: "Notes", count: nil, chosen: false) { choose(nil) }
                }
                ForEach(shown) { item in
                    row(label: item.value, icon: icon, count: item.count, chosen: item.value == selected) { choose(item.value) }
                }
            }
            .koreList()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func choose(_ value: String?) {
        pick(value)
        dismiss()
    }

    private func row(label: String, icon: String, count: Int?, chosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: icon, size: 20)
                    .foregroundStyle(Color(token: chosen ? Tokens.accent : Tokens.textSecondary))
                Text(label)
                    .font(.inter(16, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: Tokens.space2)
                if let count {
                    Text("\(count)")
                        .font(.inter(14, .medium))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .monospacedDigit()
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowSeparator(.hidden)
        .listRowBackground(Color(token: chosen ? Tokens.accentSoft : Tokens.surface))
    }
}

/// The Tags chip's picker: every tag, most used first.
struct TagPicker: View {
    let selected: String?
    let pick: (String?) -> Void
    @Environment(VaultStore.self) private var store
    @State private var tags: [TagCount]?

    var body: some View {
        FilterPicker(title: "Tags", icon: "Hash", items: (tags ?? []).map { .init(value: $0.tag, count: $0.count) }, selected: selected, pick: pick)
            .overlay {
                if tags == nil { ProgressView() }
                else if tags?.isEmpty == true { EmptyState(title: "No tags yet", icon: "Hash", message: "Add #tags to your notes to filter by them.") }
            }
            .task { tags = await store.tags() ?? [] }
    }
}

/// A list section's title: Kore's small semibold muted label, not the
/// system's uppercase caption.
struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.inter(13, .semibold))
            .foregroundStyle(Color(token: Tokens.textMuted))
            .textCase(nil)
            .contentTransition(.opacity)
    }
}

/// Pressed is a step in the surface ramp (house rule: state as tone), in a
/// rounded row shape, not the system's grey slab.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous)
                    .fill(Color(token: configuration.isPressed ? Tokens.surfaceActive : .clear))
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension Date {
    /// How Kore's lists show a day: the time today ("10:49am"), "Yesterday",
    /// the weekday this week ("Sat"), then the date ("12 Nov", with the year
    /// when it is not this one).
    var koreShort: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) {
            return formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute()).lowercased().replacingOccurrences(of: " ", with: "")
        }
        if calendar.isDateInYesterday(self) { return "Yesterday" }
        if let days = calendar.dateComponents([.day], from: self, to: .now).day, days < 7 {
            return formatted(.dateTime.weekday(.abbreviated))
        }
        if calendar.isDate(self, equalTo: .now, toGranularity: .year) {
            return formatted(.dateTime.day().month(.abbreviated))
        }
        return formatted(.dateTime.day().month(.abbreviated).year())
    }
}
