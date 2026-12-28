import SwiftUI

/// The options of the view a block shows: where a change to it lands, its
/// layout, the statuses it keeps, then filter, sort, group and fields. A new
/// view opens with its name on top, ready to type.
struct ViewOptions: View {
    static let width: CGFloat = 288

    let type: NoteType
    let view: SavedView
    /// Kept in the type, so a change shows wherever the view does; else only in this note.
    let isSaved: Bool
    /// The values each field's filter offers, by field key.
    let choices: [String: [String]]
    @Binding var naming: Bool
    /// The name typed: the block keeps it when the options close on it.
    @Binding var name: String
    let rename: (String) -> Void
    let change: ViewChange
    @Environment(VaultStore.self) private var store
    /// The notes that hold a block of the view, once counted.
    @State private var notes: Int?

    var body: some View {
        let properties = type.properties
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                if naming { nameField }
                Text(isSaved ? view.reach(of: type, notes: notes) : "Only this note changes.")
                    .font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("view.reach")
            }
            section("Layout") { layouts }
            if let field = TypeLens.choiceField(properties), !values(of: field).isEmpty {
                section(field.name) {
                    ChipFlow(spacing: 6) {
                        ForEach(values(of: field), id: \.self) { value in
                            ValueChip(title: value, on: view.asks(for: value, in: field.key)) { change { $0.toggle(value, in: field.key) } }
                        }
                    }
                }
            }
            VStack(spacing: 0) {
                OptionMenu(title: "Filter", value: TypeLens.summary(view.filters.map { TypeLens.label($0, properties: properties) })) {
                    FilterFields(view: view, properties: properties, choices: choices, change: change)
                }
                OptionMenu(title: "Sort", value: view.sorts.isEmpty ? nil : TypeLens.sortSummary(view.sorts, properties: properties)) {
                    SortChoices(view: view, properties: properties, change: change)
                }
                let grouping = ViewGrouping(view: view, properties: properties)
                if view.noteLayout == .table || view.view == .board, !grouping.fields.isEmpty {
                    OptionMenu(title: "Group", value: grouping.name) {
                        GroupChoices(view: view, properties: properties, change: change)
                    }
                }
                if !properties.isEmpty {
                    let hidden = view.hidden ?? [], shown = properties.count { !hidden.contains($0.key) }
                    OptionMenu(title: "Fields", value: shown == properties.count ? "All" : "\(shown) of \(properties.count)") {
                        FieldChoices(properties: properties, hidden: hidden) { keys in change { $0.hidden = keys } }
                    }
                }
            }
            .padding(.horizontal, -MacTokens.space2)
        }
        .popoverCard(width: Self.width)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("view.options")
        .onAppear { name = view.name }
        .task(id: isSaved ? view.id : nil) {
            // This note counts, also while its block is not on disk yet.
            let count = isSaved ? max(1, await store.notesShowing(view, of: type)) : nil
            guard !Task.isCancelled else { return }
            notes = count
        }
    }

    private var nameField: some View {
        KeyField(text: $name, placeholder: "View name", accessibilityLabel: "View name", submit: { rename(name); naming = false },
                 cancel: { naming = false }, leave: { if naming { rename(name) } }, id: "view.name")
            .padding(.horizontal, MacTokens.space3)
            .frame(height: 32)
            .background(SettingsFieldSurface())
    }

    private var layouts: some View {
        SegmentedPicker(CollectionFence.layouts.filter { CollectionPage.fits($0, type.properties) },
                        selected: Binding(get: { view.noteLayout.rawValue }, set: { chosen in
                            guard let layout = SavedView.Layout(rawValue: chosen) else { return }
                            change { view in
                                view.view = layout
                                if layout == .board, view.group == nil { view.group = CollectionEmbedCard.lane(view, type.properties)?.key }
                            }
                        }), fills: true, label: \.label, icon: { $0.icon })
    }

    private func values(of field: SchemaProperty) -> [String] { field.options.isEmpty ? choices[field.key] ?? [] : field.options }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
            content()
        }
    }
}

/// One value a view keeps, on or off.
private struct ValueChip: View {
    let title: String
    let on: Bool
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            Text(title).font(MacTokens.secondary).lineLimit(1)
                .foregroundStyle(on ? MacTokens.textOnAccent : MacTokens.textSecondary)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(on ? MacTokens.accentFill : hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
                .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A row that says what the view does and opens the ways to change it.
private struct OptionMenu<Items: View>: View {
    let title: String
    let value: String?
    @ViewBuilder let items: () -> Items
    @State private var hovering = false

    var body: some View {
        Menu(content: items) {
            HStack(spacing: MacTokens.space2) {
                Text(title).foregroundStyle(MacTokens.text)
                Spacer(minLength: MacTokens.space2)
                Text(value ?? "None").foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                KoreIcon(name: "ChevronRight", size: 12).foregroundStyle(MacTokens.textMuted)
            }
            .font(MacTokens.control)
            .padding(.horizontal, MacTokens.space2)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.korePlain).menuIndicator(.hidden)
        .onPointer { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(value ?? "None")
    }
}
