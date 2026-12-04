import SwiftUI

/// Every tag in the vault, most used first, and the notes behind each one.
/// Tags are how a Kore vault says what a note is (`type/…`), so this is the
/// fastest way across it on a phone.
struct TagsSheet: View {
    let open: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var tags: [TagCount]?
    @State private var filter = ""

    var body: some View {
        NavigationStack {
            let shown = (tags ?? []).filter { filter.isEmpty || $0.tag.localizedStandardContains(filter) }
            List {
                Section {
                    ForEach(shown) { tag in
                        NavigationLink(value: tag) {
                            HStack(spacing: Tokens.space2) {
                                Image(systemName: "number")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color(token: Tokens.accent))
                                    .frame(width: 28, height: 28)
                                    .background(Circle().fill(Color(token: Tokens.accentSoft)))
                                Text(tag.tag)
                                    .font(.inter(16, .medium))
                                    .foregroundStyle(Color(token: Tokens.text))
                                    .lineLimit(1)
                                Spacer(minLength: Tokens.space2)
                                Text("\(tag.count)")
                                    .font(.inter(14, .medium))
                                    .foregroundStyle(Color(token: Tokens.textMuted))
                                    .monospacedDigit()
                            }
                            .frame(minHeight: 44)
                        }
                        // Denser than the default inset row: a vault has
                        // a hundred tags or more.
                        .listRowInsets(EdgeInsets(top: Tokens.space1, leading: Tokens.space4, bottom: Tokens.space1, trailing: Tokens.space4))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color(token: Tokens.surface))
                    }
                }
            }
            .koreList()
            .overlay {
                if let tags, tags.isEmpty {
                    EmptyState(title: "No tags yet", symbol: "number", message: "Add #tags to your notes to group them here.")
                } else if tags == nil {
                    ProgressView()
                }
            }
            .navigationTitle("Tags")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a tag")
            .navigationDestination(for: TagCount.self) { tag in
                TaggedNotes(tag: tag) { note in
                    dismiss()
                    open(note)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", systemImage: "xmark") { dismiss() }
                        .accessibilityLabel("Close")
                }
            }
            .task { tags = await store.tags() ?? [] }
        }
        .presentationDetents([.large])
    }
}

private struct TaggedNotes: View {
    let tag: TagCount
    let open: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store
    @State private var notes: [NoteSummary] = []

    var body: some View {
        List {
            Section {
                ForEach(notes) { note in
                    Button { open(note) } label: { NoteRow(note: note) }
                        .buttonStyle(RowPressStyle())
                        .listRowInsets(EdgeInsets(top: 0, leading: Tokens.space1, bottom: 0, trailing: Tokens.space1))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color(token: Tokens.surface))
                }
            } header: {
                SectionTitle(text: notes.count == 1 ? "1 note" : "\(notes.count) notes")
            }
        }
        .koreList()
        .navigationTitle("#" + tag.tag)
        .task { notes = await store.notes(tagged: tag.tag) }
    }
}
