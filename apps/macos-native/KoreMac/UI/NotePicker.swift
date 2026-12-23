import SwiftUI

/// Finds a note to link, add to a chat or put on a canvas: a filter field over
/// the vault (or over one type's notes), most recent first.
struct NotePicker: View {
    let prompt: String
    var hint: String? = nil
    var type: String? = nil
    let pick: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store
    @State private var query = ""

    var body: some View {
        let words = query.trimmingCharacters(in: .whitespaces)
        let pool = type.flatMap { $0.isEmpty ? nil : store.notes(ofType: $0) } ?? store.notes
        let notes = words.isEmpty
            ? Array(pool.sorted { $0.modified > $1.modified }.prefix(8))
            : Array(pool.filter { $0.matches(words) }.prefix(8))
        VStack(alignment: .leading, spacing: 2) {
            if let hint { quiet(hint) }
            FilterField(text: $query, placeholder: prompt, width: nil)
                .padding(.bottom, MacTokens.space1)
                .accessibilityIdentifier("notePicker.field")
            ForEach(notes) { note in
                PickRow(title: note.displayTitle, trailing: note.folder.isEmpty ? nil : note.folder) { pick(note) }
                    .padding(.horizontal, MacTokens.space3)
            }
            if notes.isEmpty { quiet("No notes found").padding(.vertical, MacTokens.space2) }
        }
        .popoverCard(width: 272)
    }

    private func quiet(_ words: String) -> some View {
        Text(words).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
            .padding(.horizontal, MacTokens.space3)
    }
}
