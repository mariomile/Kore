import SwiftUI

/// What is known already of a relation to write; the sheet asks the rest.
struct RelationAsk: Identifiable {
    let id = UUID()
    /// The note it is with.
    var end: RelationGroup.End? = nil
    /// What it is called.
    var relation: RelationGroup.Written? = nil
    /// The one it takes the place of.
    var replacing: RelationGroup.Written? = nil
}

/// The two questions a new relation asks, one after the other: what it is
/// called, then which note it is with.
struct RelationSheet: View {
    let ask: RelationAsk
    let near: Nearby
    let editor: RelationEditor
    /// Carries out the change and says how it went.
    let write: (() throws -> RelationEditor.Done) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var relation: RelationGroup.Written?

    init(ask: RelationAsk, near: Nearby, editor: RelationEditor, write: @escaping (() throws -> RelationEditor.Done) -> Void) {
        self.ask = ask
        self.near = near
        self.editor = editor
        self.write = write
        _relation = State(initialValue: ask.relation)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let relation {
                    RelationNotes(relation: relation, near: near, replaced: editor.replacements()(relation)) { finish(relation, $0) }
                } else {
                    RelationNames(near: near, current: ask.replacing, replaced: ask.end.map { editor.replacements(with: $0) }) { picked in
                        if let end = ask.end { finish(picked, end) } else { withAnimation(.koreSnappy) { relation = picked } }
                    }
                }
            }
            .surfaceBackground()
            .navigationTitle(relation.map { Relation.label($0.relation, $0.side) } ?? (ask.replacing == nil ? "Add relation" : "Change relation"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if relation != nil, ask.relation == nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { withAnimation(.koreSnappy) { relation = nil } } label: { Label("Back", image: "ChevronLeft") }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func finish(_ relation: RelationGroup.Written, _ end: RelationGroup.End) {
        dismiss()
        write {
            if let old = ask.replacing { try editor.change(old, to: relation, for: end) } else { try editor.add(relation, to: end) }
        }
    }
}

/// The vault's relations, most used first, and any name typed.
private struct RelationNames: View {
    let near: Nearby
    /// The one to change, left out.
    let current: RelationGroup.Written?
    /// What each would take the place of, once the note is known.
    @State private var replaced: (RelationGroup.Written) -> String?
    let pick: (RelationGroup.Written) -> Void
    @State private var query = ""

    init(near: Nearby, current: RelationGroup.Written?, replaced: ((RelationGroup.Written) -> String?)?, pick: @escaping (RelationGroup.Written) -> Void) {
        self.near = near
        self.current = current
        _replaced = State(initialValue: replaced ?? { _ in nil })
        self.pick = pick
    }

    var body: some View {
        let choices = RelationChoice.matching(query, used: near.relations, center: near.center.note.displayTitle, except: current)
        RelationSearchList(placeholder: "Relation name…", query: $query,
                           message: RelationChoice.refusal(of: query, used: near.relations) ?? (choices.isEmpty ? RelationChoice.nothing(used: near.relations) : nil)) {
            ForEach(sections(choices), id: \.title) { section in
                SectionLabel(text: section.title).padding(.horizontal, KoreLayout.cardContent).padding(.top, Tokens.space2)
                ForEach(section.choices) { choice in
                    RelationPickRow(row: KoreRow(glyph: choice.isNew ? "Plus" : "WikiLink", title: choice.title,
                                                 subtitle: replaced(choice.written).map { "Replaces \u{201C}\($0)\u{201D}" },
                                                 accessory: choice.count.map { .value($0.formatted()) } ?? .none)) { pick(choice.written) }
                }
            }
        }
    }

    private func sections(_ choices: [RelationChoice]) -> [(title: String, choices: [RelationChoice])] {
        choices.reduce(into: []) { sections, choice in
            if sections.last?.title == choice.section { sections[sections.count - 1].choices.append(choice) } else { sections.append((choice.section, [choice])) }
        }
    }
}

/// The notes the relation could hold, by name.
private struct RelationNotes: View {
    let relation: RelationGroup.Written
    let near: Nearby
    /// The one note it holds already, when it can hold no other.
    let replaced: String?
    let pick: (RelationGroup.End) -> Void
    @Environment(VaultStore.self) private var store
    @State private var query = ""
    @State private var notes: [NoteSummary] = []
    private static let shown = 20

    var body: some View {
        RelationSearchList(placeholder: "Which note?", query: $query,
                           message: notes.isEmpty ? "No note with that name." : replaced.map { "Holds one note: this replaces \u{201C}\($0)\u{201D}." }) {
            ForEach(notes) { note in
                RelationPickRow(row: KoreRow(glyph: "Note", title: note.displayTitle, subtitle: note.folder.isEmpty ? nil : note.folder)) { choose(note) }
            }
        }
        .onChange(of: query, initial: true) {
            let held = near.holds(relation).union([near.center.id])
            notes = Array(store.vault.titled(query, limit: Self.shown + held.count).filter { !held.contains($0.path) }.prefix(Self.shown))
        }
    }

    private func choose(_ note: NoteSummary) {
        let vault = store.vault
        Task {
            if let linked = await cancellableDetached({ vault.linkedNote(note.path) }) { pick(.note(linked)) }
        }
    }
}

/// A search field that has the keyboard, what it can't take, and the rows it finds.
private struct RelationSearchList<Rows: View>: View {
    let placeholder: String
    @Binding var query: String
    let message: String?
    @ViewBuilder let rows: () -> Rows
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let message {
                    Text(message).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, KoreLayout.cardContent)
                        .padding(.vertical, Tokens.space2)
                }
                rows()
            }
            .padding(.horizontal, KoreLayout.margin)
            .padding(.bottom, Tokens.space6)
        }
        .safeAreaInset(edge: .top) {
            SearchPill(placeholder: placeholder, text: $query, focused: $isFocused)
                .padding(.horizontal, KoreLayout.margin)
                .padding(.bottom, Tokens.space2)
                .background(Color(token: Tokens.surfaceApp))
        }
        .onAppear { isFocused = true }
        .accessibilityIdentifier("relation.list")
    }
}

private struct RelationPickRow: View {
    let row: KoreRow
    let action: () -> Void

    var body: some View {
        Button(action: action) { row.padding(.horizontal, KoreLayout.cardContent) }
            .buttonStyle(KorePressStyle())
            // The name alone, with what comes under or beside it as its value.
            .accessibilityLabel(row.title)
            .accessibilityValue(row.subtitle ?? "")
            .accessibilityIdentifier("relation.row")
    }
}
