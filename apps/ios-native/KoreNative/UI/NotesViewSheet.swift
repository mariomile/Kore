import SwiftUI

/// How All notes shows its notes: rows or cards, the sort, what it lists,
/// then the filters. Everything applies at once behind the sheet; a filter
/// opens its own picker over it.
struct NotesViewSheet: View {
    struct Choice: Identifiable {
        let value: NoteListScreen.Show
        let title: String
        var count: Int? = nil
        var id: NoteListScreen.Show { value }
    }

    @Binding var layout: NoteListScreen.Layout
    @Binding var sort: NoteListScreen.Sort
    @Binding var show: NoteListScreen.Show
    let choices: [Choice]
    /// What a filter is set to, nil for any.
    let value: (NoteListScreen.Picking) -> String?
    let pick: (NoteListScreen.Picking) -> Void
    /// Whether there is anything to reset.
    let filtered: Bool
    let reset: () -> Void

    var body: some View {
        KoreSheet(title: "View", leading: ("Reset", reset), leadingDisabled: !filtered, done: {}) {
            VStack(alignment: .leading, spacing: Tokens.space3) {
                KoreSegmented(options: [
                    .init(value: .list, title: "List", icon: "List", label: "List"),
                    .init(value: .grid, title: "Cards", icon: "LayoutGrid", label: "Cards"),
                ], selection: $layout, fullWidth: true)
                .koreFeedback(.selection, trigger: layout)
                KoreCard {
                    sortRow
                    showRow
                }
                KoreSection(label: "Filters") {
                    filter(.type, "Type", icon: "Sym-widget")
                    filter(.tags, "Tag", icon: "Hash")
                    filter(.property, "Property", icon: "Sliders")
                    filter(.linkedTo, "Linked to", icon: "WikiLink")
                    filter(.linkedBy, "Linked by", icon: "WikiLink")
                    filter(.updated, "Updated", icon: "History")
                }
                .padding(.top, Tokens.space1)
            }
            .padding(.top, Tokens.space2)
        }
    }

    private var sortRow: some View {
        Menu {
            Picker("Sort by", selection: Binding(get: { sort.field }, set: { field in
                // A field starts at its natural direction: newest first, A to Z.
                if field != sort.field { sort = NoteListScreen.Sort(field, ascending: field == .title) }
            })) {
                Text("Last updated").tag(NoteListScreen.Sort.Field.updated)
                Text("Last opened").tag(NoteListScreen.Sort.Field.opened)
                Text("Title").tag(NoteListScreen.Sort.Field.title)
            }
            .pickerStyle(.inline)
            .labelsHidden()
            // Last opened reads one way only.
            if sort.field != .opened {
                Picker("Order", selection: Binding(get: { sort.ascending }, set: { sort = NoteListScreen.Sort(sort.field, ascending: $0) })) {
                    Text(sort.field == .title ? "A to Z" : "Newest first").tag(sort.field == .title)
                    Text(sort.field == .title ? "Z to A" : "Oldest first").tag(sort.field != .title)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        } label: { menuRow("Sort by", icon: "SortVertical", value: sort.summary) }
            .menuOrder(.fixed)
            .buttonStyle(KorePressStyle())
    }

    private var showRow: some View {
        Menu {
            ForEach(choices) { choice in
                Button { show = choice.value } label: {
                    Text(choice.title)
                    if let count = choice.count { Text(count.formatted()) }
                    if choice.value == show { Image("Check") }
                }
            }
        } label: { menuRow("Show", icon: "Layers", value: choices.first { $0.value == show }?.title ?? "Notes") }
            .menuOrder(.fixed)
            .buttonStyle(KorePressStyle())
    }

    private func menuRow(_ title: String, icon: String, value: String) -> some View {
        KoreRow(glyph: icon, title: title, accessory: .valueChevron(value))
            .padding(.horizontal, Tokens.rowPadding)
    }

    private func filter(_ kind: NoteListScreen.Picking, _ title: String, icon: String) -> some View {
        let set = value(kind)
        return Button { pick(kind) } label: {
            KoreRow(glyph: icon, title: title, accessory: .valueChevron(set ?? "Any"), glyphTint: set == nil ? Tokens.textSecondary : Tokens.accent)
                .padding(.horizontal, Tokens.rowPadding)
        }
        .buttonStyle(KorePressStyle())
    }
}
