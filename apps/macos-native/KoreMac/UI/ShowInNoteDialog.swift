import SwiftUI

/// A view looking for a note to be shown in; all the type's notes with nil.
struct ViewToShow: Identifiable {
    let type: NoteType
    let view: SavedView?
    var id: String { type.key + "/" + (view?.id ?? "") }
    var name: String { view?.name ?? CollectionFence.allNotes }
}

/// "Show in a note": the view goes at the end of the note picked, today's
/// first, then the ones opened or edited last, or what a search finds.
struct ShowInNoteDialog: View {
    private static let columns = Array(repeating: GridItem(.flexible(), spacing: MacTokens.space3), count: 3)

    let shown: ViewToShow
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.koreDismiss) private var dismiss
    @State private var query = ""
    /// The notes to pick from, and the words they answer.
    @State private var answer: (words: String, notes: [NoteSummary]) = ("", [])
    @State private var pressed = FirstPress()

    private var words: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        let today = store.vault.todayPath(), found = answer.notes
        DialogCard(title: "Show “\(shown.name)” in a note", width: 600) {
            VStack(alignment: .leading, spacing: MacTokens.space4) {
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: "Search", size: 14).foregroundStyle(MacTokens.textMuted)
                    KeyField(text: $query, placeholder: "Search notes", weight: .regular, accessibilityLabel: "Search notes", submit: {
                        if words.isEmpty { return add(to: today) }
                        // Return ahead of the answer picks nothing: what shows is not what was asked.
                        if answer.words == words, let first = found.first { add(to: first.path) }
                    }, id: "show.search")
                }
                .padding(.horizontal, MacTokens.space3)
                .frame(height: 32)
                .background(Capsule().fill(MacTokens.surfaceHover))
                PageScroll {
                    LazyVGrid(columns: Self.columns, spacing: MacTokens.space3) {
                        if words.isEmpty {
                            card(today, title: "Today", preview: store.note(at: today)?.preview ?? "", icon: "CalendarDays")
                        }
                        ForEach(found.filter { !words.isEmpty || $0.path != today }) { note in
                            card(note.path, title: note.displayTitle, preview: note.preview, detail: RelativeDay.recency(note.modified))
                        }
                    }
                    // Room for the cards' shadows.
                    .padding(MacTokens.space1)
                }
                .scrollIndicators(.never)
                .frame(height: 320)
                .overlay {
                    if !words.isEmpty, answer.words == words, found.isEmpty {
                        Text("No notes match").font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
                    }
                }
            }
        } foot: {
            SettingsButton(title: "Cancel") { dismiss() }
        }
        .task(id: query) {
            let words = words
            if words.isEmpty {
                answer = ("", RecentNotes.top(store.notes, opens: store.opens, limit: 11))
            } else {
                await store.lookup(words) { answer = (words, Array($0.prefix(24))) }
            }
        }
    }

    private func card(_ path: String, title: String, preview: String, icon: String? = nil, detail: String? = nil) -> some View {
        PlaceCard(title: title, preview: PreviewLine.withoutTags(preview), icon: icon, detail: detail) { add(to: path, called: title) }
    }

    private func add(to path: String, called title: String? = nil) {
        guard pressed() else { return }
        dismiss()
        do {
            try store.show(shown.view, of: shown.type, in: path)
            let name = title ?? (path == store.vault.todayPath() ? "Today" : store.note(at: path)?.displayTitle ?? "the note")
            session.notify("Added to \(name)", offer: .init(title: "Open") { [session] in session.go(.note(path)) })
        } catch {
            session.notify("Couldn’t add the view to the note", failed: true)
        }
    }
}

/// A note as a small card: its name over its first words.
private struct PlaceCard: View {
    let title: String
    let preview: String
    let icon: String?
    let detail: String?
    let pick: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if let icon { KoreIcon(name: icon, size: 14).foregroundStyle(MacTokens.textSecondary) }
                    Text(title).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1)
                }
                Text(preview).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).lineLimit(3)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if let detail { Text(detail).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted) }
            }
            .padding(MacTokens.space3)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: 112)
            .modifier(GridCardSurface(hovering: $hovering))
        }
        .buttonStyle(KorePress(scale: 0.99))
        .onPointer { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityIdentifier("show.note")
    }
}
