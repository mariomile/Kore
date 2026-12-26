import SwiftUI

/// The note's properties under its title: a row per field, its name with the
/// kind's glyph on the left, the whole value on the right. A tap on the value
/// edits it (a checkbox flips in place); the name opens its actions.
///
/// On a typed note the types' filled fields stand open in a card, grouped
/// under each type's name when there are two. One quiet line under them opens
/// the rest: "3 empty", and "3 not in Person" for what only this note has
/// (`FieldGroups`). "Add a property" ends the list.
struct NoteFieldList: View {
    let model: NoteChromeModel
    let types: [NoteType]
    @State private var unfolded: Bool
    @State private var looseOpen: Bool
    @State private var renaming: NoteField?

    init(model: NoteChromeModel, types: [NoteType], unfolded: Bool = false) {
        self.model = model
        self.types = types
        _unfolded = State(initialValue: unfolded)
        _looseOpen = State(initialValue: unfolded)
    }

    var body: some View {
        let fields = model.fields
        let groups = FieldGroups(fields, types: types, hidden: model.store?.hiddenFields ?? HiddenNoteFields())
        // Every field folded away: no empty card, only the quiet lines.
        let carded = !types.isEmpty && (!groups.shown.isEmpty || (unfolded && !groups.folded.isEmpty) || (looseOpen && !groups.loose.isEmpty))
        if !fields.isEmpty || !types.isEmpty || !model.tags.isEmpty {
            VStack(alignment: .leading, spacing: carded ? Tokens.space1 : 0) {
                VStack(alignment: .leading, spacing: 0) {
                    if types.count > 1 { rowsByType(groups.shown) } else { rows(groups.shown) }
                    toggles(groups)
                    if unfolded { rows(groups.folded) }
                    if looseOpen { rows(groups.loose) }
                }
                .padding(.horizontal, carded ? Tokens.space4 : 0)
                .padding(.vertical, carded ? Tokens.space3 : 0)
                .background(RoundedRectangle(cornerRadius: Tokens.radius2xl * 1.25, style: .continuous)
                    .fill(Color(token: carded ? Tokens.surface : .clear)))
                PropertyLineButton(title: "Add a property", icon: "Plus") { model.present(.addProperty) }
                    .accessibilityIdentifier("add-property")
                    // With no card above it, it starts on the text's own edge.
                    .padding(.leading, carded ? 0 : -Tokens.space2)
            }
            .renamesProperty($renaming, model: model)
        }
    }

    private func rows(_ fields: [NoteField]) -> some View {
        ForEach(fields) { NotePropertyRow(field: $0, model: model, renaming: $renaming) }
    }

    private func rowsByType(_ fields: [NoteField]) -> some View {
        let filled = types.filter { type in fields.contains { $0.owner == type.key } }
        return ForEach(filled) { type in
            HStack(spacing: Tokens.space1) {
                KoreIcon(name: type.symbol ?? "Sym-widget", size: 14)
                Text(type.name)
            }
            .font(.kore(.secondary, .medium))
            .foregroundStyle(Color(token: Tokens.textMuted))
            .padding(.top, type.id == filled.first?.id ? 0 : Tokens.space3)
            .padding(.bottom, Tokens.space1)
            rows(fields.filter { $0.owner == type.key })
        }
    }

    @ViewBuilder private func toggles(_ groups: FieldGroups<NoteField>) -> some View {
        if groups.foldedLabel != nil || groups.looseLabel != nil {
            FlowLayout(spacing: 0) {
                if let label = groups.foldedLabel { toggle(label, $unfolded) }
                if let label = groups.looseLabel { toggle(label, $looseOpen) }
            }
            .padding(.leading, -Tokens.space2)
        }
    }

    private func toggle(_ label: String, _ open: Binding<Bool>) -> some View {
        PropertyLineButton(title: label, icon: "ChevronRight", turned: open.wrappedValue) {
            model.folds { open.wrappedValue.toggle() }
        }
        .accessibilityValue(open.wrappedValue ? "Open" : "Closed")
    }
}

/// A quiet button among the properties: adds one, or opens a group of them.
private struct PropertyLineButton: View {
    let title: String
    let icon: String
    var turned = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.space1) {
                KoreIcon(name: icon, size: 16).rotationEffect(.degrees(turned ? 90 : 0))
                Text(title)
            }
            .font(.kore(.control, .medium))
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .padding(.horizontal, Tokens.space2)
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }
}
