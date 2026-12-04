import SwiftUI

/// All notes, newest first, grouped by when they changed: the native
/// counterpart of the Tauri app's Notes tab.
struct NoteListScreen: View {
    @Environment(VaultStore.self) private var store
    @Binding var path: [NoteSummary]
    @State private var showTags = false
    @State private var created = 0
    @Namespace private var zoom

    var body: some View {
        let pinned = store.notes.filter(\.pinned)
        List {
            // Pinned notes stay on top, whatever changed last.
            if !pinned.isEmpty {
                Section {
                    ForEach(pinned) { note in
                        NoteRowButton(note: note, zoom: zoom) { path.append($0) }
                    }
                } header: {
                    Label { SectionTitle(text: "Pinned") } icon: {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(token: Tokens.textMuted))
                    }
                }
            }
            ForEach(Self.sections(store.notes.filter { !$0.pinned }), id: \.title) { section in
                Section {
                    ForEach(section.notes) { note in
                        NoteRowButton(note: note, zoom: zoom) { path.append($0) }
                    }
                } header: {
                    SectionTitle(text: section.title)
                }
            }
        }
        .koreList()
        .overlay {
            if store.loaded, store.notes.isEmpty {
                EmptyState(title: "No notes yet", symbol: "doc.text", message: "Tap the pencil to write your first one.")
            }
        }
        .navigationTitle("Notes")
        .navigationDestination(for: NoteSummary.self) { note in
            // iOS 18+ zoom: the row grows into the page and shrinks back on swipe.
            NoteEditorScreen(note: note)
                // A new note replacing the open one (New Note shortcut) must get a
                // fresh editor, not the old one's text under a new path.
                .id(note.path)
                .navigationTransition(.zoom(sourceID: note.id, in: zoom))
        }
        .toolbar {
            // iOS 27: pinned, so it stays put when the bar minimizes.
            ToolbarItem(placement: .topBarPinnedTrailing) {
                Button { showTags = true } label: { Image(systemName: "number") }
                    .accessibilityLabel("Tags")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if let note = store.newNote() {
                        created += 1
                        Perf.shared.begin("note_open")
                        path.append(note)
                    }
                } label: { Image(systemName: "square.and.pencil") }
                    // The screen's one primary action: the accent on glass.
                    .buttonStyle(.glassProminent)
                    .tint(Color(token: Tokens.accentFill))
                    .accessibilityLabel("New note")
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: created)
        .sheet(isPresented: $showTags) {
            TagsSheet { note in
                Perf.shared.begin("note_open")
                path.append(note)
            }
        }
    }

    // MARK: Sections

    struct DaySection { let title: String; let notes: [NoteSummary] }

    static func sections(_ notes: [NoteSummary]) -> [DaySection] {
        let calendar = Calendar.current
        let now = Date()
        let monthFormat = Date.FormatStyle().month(.wide).year()
        var order: [String] = []
        var groups: [String: [NoteSummary]] = [:]
        for note in notes {
            let title: String
            if calendar.isDateInToday(note.modified) {
                title = "Today"
            } else if calendar.isDateInYesterday(note.modified) {
                title = "Yesterday"
            } else if let days = calendar.dateComponents([.day], from: note.modified, to: now).day, days < 7 {
                title = "Previous 7 days"
            } else {
                title = note.modified.formatted(monthFormat)
            }
            if groups[title] == nil { order.append(title) }
            groups[title, default: []].append(note)
        }
        return order.map { DaySection(title: $0, notes: groups[$0] ?? []) }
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

struct NoteRow: View {
    let note: NoteSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(note.displayTitle)
                .font(.inter(16, .semibold))
                .foregroundStyle(Color(token: Tokens.text))
                .lineLimit(1)
            if !note.preview.isEmpty {
                Text(note.preview)
                    .font(.inter(14))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineLimit(2)
            }
            HStack(spacing: Tokens.space1 + 2) {
                Text(note.modified.formatted(.relative(presentation: .named)))
                if !note.folder.isEmpty {
                    Image(systemName: "folder")
                        .imageScale(.small)
                    Text(note.folder)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            .font(.inter(12, .medium))
            .foregroundStyle(Color(token: Tokens.textMuted))
            .padding(.top, 1)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, Tokens.space3)
        .padding(.vertical, Tokens.space3)
        .contentShape(Rectangle())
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
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
