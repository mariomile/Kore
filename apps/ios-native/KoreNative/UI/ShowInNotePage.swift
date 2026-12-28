import SwiftUI

/// "Show in a note": the view (all the type's notes with nil) goes at the end
/// of the note picked, today's first, then the ones opened or edited last, or
/// what a search finds.
struct ShowInNotePage: View {
    private static let columns = Array(repeating: GridItem(.flexible(), spacing: Tokens.space3), count: 2)

    let type: NoteType
    let view: SavedView?
    let done: DismissAction
    @Environment(VaultStore.self) private var store
    @State private var query = ""
    @State private var found: [NoteSummary] = []
    @State private var added = false

    private var words: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        let today = store.vault.todayPath()
        PageScroll {
            VStack(spacing: Tokens.space4) {
                SearchPill(placeholder: "Search notes", text: $query)
                    .accessibilityIdentifier("show-search")
                LazyVGrid(columns: Self.columns, spacing: Tokens.space3) {
                    if words.isEmpty {
                        card(today, title: "Today", preview: store.note(at: today)?.preview ?? "", icon: "CalendarDays")
                    }
                    ForEach(found.filter { !words.isEmpty || $0.path != today }) { note in
                        card(note.path, title: note.displayTitle, preview: note.preview, detail: DatePrefs.recency(note.modified))
                    }
                }
                if !words.isEmpty, found.isEmpty { SheetFooter("No notes match") }
            }
            .padding(Tokens.screenMargin)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Color(token: Tokens.surfaceApp))
        .navigationTitle("Show in a note")
        .task(id: query) {
            if words.isEmpty {
                found = RecentNotes.top(store.notes, opens: store.opens, limit: 11)
            } else {
                await store.lookup(words) { found = Array($0.prefix(24)) }
            }
        }
    }

    private func card(_ path: String, title: String, preview: String, icon: String? = nil, detail: String? = nil) -> some View {
        Button { add(to: path, called: title) } label: {
            VStack(alignment: .leading, spacing: Tokens.space1) {
                HStack(spacing: Tokens.space1) {
                    if let icon { KoreIcon(name: icon, size: 16).foregroundStyle(Color(token: Tokens.textSecondary)) }
                    Text(title).font(.kore(.headline)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                }
                Text(PreviewLine.withoutTags(preview))
                    .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineLimit(3).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if let detail { Text(detail).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted)) }
            }
            .padding(Tokens.space3)
            .frame(height: 124, alignment: .topLeading)
            .modifier(CardSurface())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(title)
        .accessibilityIdentifier("show-note")
    }

    private func add(to path: String, called title: String) {
        guard !added else { return }
        added = true
        do {
            try store.show(view, of: type, in: path)
            Haptics.notify(.success)
            IntentInbox.shared.toast = PropertyNotice(text: "Added to \(title)", undo: { IntentInbox.shared.openPath = path }, button: "Open")
        } catch {
            Haptics.notify(.error)
            IntentInbox.shared.notice = "Couldn’t add the view to the note"
        }
        done()
    }
}
