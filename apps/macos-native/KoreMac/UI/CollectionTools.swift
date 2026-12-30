import SwiftUI

/// The view's tools (collection-options-menu.tsx and friends), saying what
/// the view does: its group, its sort and its filters in words, then search,
/// the fields, more, and New.
struct CollectionTools: View {
    let state: TypeViewState
    let type: NoteType
    /// An Obsidian base shown as this page: `type` only stands for its columns,
    /// so there is none to edit or remove.
    let isBase: Bool
    /// Does what shows another layout, its titles travelling to their new place.
    let turn: (@escaping () -> Void) -> Void
    /// The values each field's filter offers, by field key.
    let choices: [String: [String]]
    @Binding var query: String
    @Binding var searching: Bool
    /// The view whose name is being typed in its tab.
    @Binding var renaming: String?
    /// Import and Export CSV (a type's page; a base has none).
    var csv: CSVActions? = nil
    /// Icons alone, for a page too narrow for the words.
    var compact = false
    let create: () -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        let view = state.current
        HStack(spacing: 2) {
            groupMenu(view)
            sortMenu(view)
            filterMenu(view)
            StripButton(icon: "Search", help: "Search this view", active: searching) {
                searching.toggle()
                if !searching { query = "" }
            }
            fieldsMenu
            moreMenu(view)
            newButton
        }
    }

    private func change(_ edit: (inout SavedView) -> Void) {
        state.change(in: session, edit)
    }

    // MARK: Group

    private func groupMenu(_ view: SavedView) -> some View {
        let grouping = ViewGrouping(view: view, properties: type.properties)
        return Menu {
            GroupChoices(view: view, properties: type.properties, change: change)
        } label: {
            ToolLabel(icon: "Layers", title: "Group", value: grouping.name, compact: compact)
        }
        .toolMenu()
        .iconHelp("Group")
        .disabled(grouping.fields.isEmpty)
    }

    // MARK: Sort

    private func sortMenu(_ view: SavedView) -> some View {
        Menu {
            SortChoices(view: view, properties: type.properties, change: change)
        } label: {
            ToolLabel(icon: "SortVertical", title: "Sort",
                      value: view.sorts.isEmpty ? nil : TypeLens.sortSummary(view.sorts, properties: type.properties), compact: compact)
        }
        .toolMenu()
        .iconHelp("Sort")
    }

    // MARK: Filter

    private func filterMenu(_ view: SavedView) -> some View {
        HStack(spacing: 0) {
            Menu {
                let children = store.types.tagsBuilding(on: type.key)
                if !children.isEmpty {
                    Toggle("With \(children)", isOn: Binding(get: { !state.ownOnly }, set: { state.ownOnly = !$0 }))
                    Toggle(ownWords, isOn: Binding(get: { state.ownOnly }, set: { state.ownOnly = $0 }))
                    Divider()
                }
                FilterFields(view: view, properties: type.properties, choices: choices, change: change)
            } label: {
                ToolLabel(icon: "Sym-filter", title: "Filter", value: filterWords(view), compact: compact)
            }
            .toolMenu()
            .iconHelp("Filter")
            if !view.filters.isEmpty || state.ownOnly {
                StripButton(icon: "Close", size: 12, muted: true, help: "Clear filters") {
                    if !view.filters.isEmpty { change { $0.filters = [] } }
                    state.ownOnly = false
                }
            }
        }
    }

    private func filterWords(_ view: SavedView) -> String? {
        let own = state.ownOnly ? [ownWords] : []
        let all = own + view.filters.map { TypeLens.label($0, properties: type.properties) }
        return TypeLens.summary(all)
    }

    private var ownWords: String { "Only #\(type.tag)" }

    // MARK: Fields and more

    private var fieldsMenu: some View {
        Menu {
            FieldChoices(properties: type.properties, hidden: state.hidden) { state.setHidden($0, in: session) }
        } label: {
            ToolLabel(icon: "Sliders", title: "Fields", value: nil, compact: true)
        }
        .toolMenu()
        .iconHelp("Fields")
        .disabled(type.properties.isEmpty)
    }

    private func moreMenu(_ view: SavedView) -> some View {
        let saved = view.id != SavedView.liveID
        return Menu {
            if !isBase {
                Button { session.showing = ViewToShow(type: type, view: saved ? view : nil) } label: { Label("Show in a note…", image: "Note").menuIcon() }
                if saved { Button { renaming = view.id } label: { Label("Rename view", image: "Pencil").menuIcon() } }
                Divider()
            }
            Menu("Layout") {
                ForEach(CollectionPage.layouts.filter { CollectionPage.fits($0, type.properties) }, id: \.self) { layout in
                    // A List made on the iPhone shows as a table here.
                    Toggle(layout.label, isOn: Binding(get: { view.view == layout || (layout == .table && view.view == .list) }, set: { chosen in
                        guard chosen else { return }
                        turn { state.save(in: session) { try state.setLayout(view.id, layout) } }
                    }))
                }
            }
            if !isBase {
                Button { session.editingType = EditingType(tag: type.tag) } label: { Label("Edit the type", image: "Settings").menuIcon() }
            }
            if let csv {
                Divider()
                Button { csv.importFile() } label: { Label("Import CSV", image: "Inbox").menuIcon() }
                Button { csv.export() } label: { Label("Export CSV", image: "Share").menuIcon() }
            }
            if saved, state.views.count > 1 {
                Divider()
                Button("Delete the “\(view.name)” view", role: .destructive) { state.delete(view, in: session) }
            }
            if !isBase {
                Divider()
                Button(role: .destructive) { FileActions.removeType(type, store: store, session: session) } label: { Label("Remove type…", image: "Trash").menuIcon() }
            }
        } label: {
            ToolLabel(icon: "MoreHorizontal", title: "More", value: nil, compact: true)
        }
        .toolMenu()
        .iconHelp("More")
    }

    private var newButton: some View {
        Button(action: create) {
            HStack(spacing: MacTokens.space1) {
                KoreIcon(name: "Plus", size: 14)
                Text("New").font(MacTokens.font(MacTokens.textXs, .medium))
            }
            .foregroundStyle(MacTokens.surface)
            .padding(.leading, MacTokens.space2)
            .padding(.trailing, MacTokens.space3)
            .frame(height: 28)
            .background(Capsule().fill(MacTokens.text))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .iconHelp("New \(type.name.lowercased())")
        .padding(.leading, 6)
    }
}

/// The ••• menu's CSV gestures (collection-options-menu.tsx).
struct CSVActions {
    let export: () -> Void
    let importFile: () -> Void
}

/// A tool: its name and what it is set to, or its icon alone.
private struct ToolLabel: View {
    let icon: String
    let title: String
    let value: String?
    let compact: Bool
    @State private var hovering = false

    var body: some View {
        Group {
            if compact {
                KoreIcon(name: icon, size: 16, spoken: title).frame(width: 28)
            } else {
                HStack(spacing: MacTokens.space1) {
                    Text(title)
                    if let value { Text(value).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text) }
                }
                .font(MacTokens.control)
                .lineLimit(1)
                .padding(.horizontal, MacTokens.space2)
            }
        }
        .foregroundStyle(value == nil ? MacTokens.textSecondary : MacTokens.text)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
            .fill(hovering || (compact && value != nil) ? MacTokens.surfaceHover : .clear))
        .contentShape(Rectangle())
        .onPointer { hovering = $0 }
    }
}

private extension View {
    func toolMenu() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}
