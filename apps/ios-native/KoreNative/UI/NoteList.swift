import SwiftUI

/// All notes, newest first, grouped by when they changed: the native
/// counterpart of the Tauri app's Notes tab.
struct NoteListScreen: View {
    @Environment(VaultStore.self) private var store
    @Binding var path: [NoteSummary]
    @State private var query = ""
    @State private var showPerf = false
    @State private var created = 0
    @Namespace private var zoom

    var body: some View {
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let notes = searching ? (store.searchResults ?? []) : store.notes
        List {
            ForEach(searching ? [DaySection(title: store.searchIsRanked ? "Best matches" : "Matching notes", notes: notes)] : Self.sections(notes), id: \.title) { section in
                Section {
                    ForEach(section.notes) { note in
                        Button {
                            Perf.shared.begin("note_open")
                            path.append(note)
                        } label: {
                            NoteRow(note: note)
                        }
                        .buttonStyle(RowPressStyle())
                        .matchedTransitionSource(id: note.id, in: zoom)
                        .listRowInsets(EdgeInsets(top: 0, leading: Tokens.space1, bottom: 0, trailing: Tokens.space1))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color(token: Tokens.surface))
                    }
                } header: {
                    Text(section.title)
                        .font(.inter(13, .semibold))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .textCase(nil)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(Tokens.space4)
        .scrollContentBackground(.hidden)
        .background(Color(token: Tokens.surfaceApp))
        .overlay {
            if store.loaded, notes.isEmpty, !searching || store.searchResults != nil {
                Text(query.isEmpty ? "No notes yet" : "No notes match “\(query)”")
                    .font(.inter(15))
                    .foregroundStyle(Color(token: Tokens.textMuted))
            }
        }
        .navigationTitle("Notes")
        .navigationDestination(for: NoteSummary.self) { note in
            // iOS 18+ zoom: the row grows into the page and shrinks back on swipe.
            NoteEditorScreen(note: note)
                .navigationTransition(.zoom(sourceID: note.id, in: zoom))
        }
        .searchable(text: $query, prompt: "Search notes")
        .onChange(of: query) { _, q in store.search(q) }
        .toolbar {
            // iOS 27: pinned, so it stays put when the bar minimizes.
            ToolbarItem(placement: .topBarPinnedTrailing) {
                Button { showPerf = true } label: { Image(systemName: "gauge.with.dots.needle.33percent") }
                    .accessibilityLabel("Timings")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if let note = store.newNote() {
                        created += 1
                        Perf.shared.begin("note_open")
                        path.append(note)
                    }
                } label: { Image(systemName: "square.and.pencil") }
                    .accessibilityLabel("New note")
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: created)
        .sheet(isPresented: $showPerf) { PerfSheet(source: store.source, count: store.notes.count) }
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

struct NoteRow: View {
    let note: NoteSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(note.title)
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
