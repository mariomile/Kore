import SwiftUI

/// The view's tools (collection-options-menu.tsx and friends), saying what
/// the view does: its group, its sort and its filters in words, then search,
/// the fields, more, and New.
struct CollectionTools: View {
    let state: TypeViewState
    let type: NoteType
    /// The values each field's filter offers, by field key.
    let choices: [String: [String]]
    @Binding var query: String
    @Binding var searching: Bool
    /// Import and Export CSV (a type's page; a base has none).
    var csv: CSVActions? = nil
    /// An Obsidian base stands in for a type here: there is none to edit or remove.
    var isBase = false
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
        let board = view.view == .board
        let kinds = board ? CollectionPage.laneKinds : TypeLens.tableGroupable
        let groupable = type.properties.filter { kinds.contains($0.type) }
        let key = board ? view.group ?? groupable.first?.key : view.tableGroup
        return Menu {
            if !board {
                Toggle("None", isOn: Binding(get: { key == nil }, set: { _ in change { $0.tableGroup = nil } }))
            }
            ForEach(groupable, id: \.key) { property in
                Toggle(property.name, isOn: Binding(get: { key == property.key }, set: { _ in
                    change { if board { $0.group = property.key } else { $0.tableGroup = property.key } }
                }))
            }
        } label: {
            ToolLabel(icon: "Layers", title: "Group", value: groupable.first { $0.key == key }?.name, compact: compact)
        }
        .toolMenu()
        .iconHelp("Group")
        .disabled(groupable.isEmpty)
    }

    // MARK: Sort

    private func sortMenu(_ view: SavedView) -> some View {
        Menu {
            ForEach(TypeLens.sortFields(type.properties), id: \.key) { field in
                Button {
                    change { $0.sorts = TypeLens.cycle($0.sorts, key: field.key) }
                } label: {
                    if let current = view.sorts.first(where: { $0.key == field.key }) {
                        Label(field.name, image: current.ascending ? "ArrowUp" : "ArrowDown").menuIcon()
                    } else {
                        Text(field.name)
                    }
                }
            }
            if !view.sorts.isEmpty {
                Divider()
                Button("Clear sorting") { change { $0.sorts = [] } }
            }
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
                ForEach(Array(view.filters.enumerated()), id: \.offset) { index, filter in
                    Button {
                        change { $0.filters.remove(at: index) }
                    } label: {
                        Label(TypeLens.label(filter, properties: type.properties), image: "Close").menuIcon()
                    }
                }
                if !view.filters.isEmpty { Divider() }
                ForEach(type.properties, id: \.key) { property in
                    Menu(property.name) {
                        FilterChoices(property: property, values: choices[property.key] ?? property.options) { filter in change { if !$0.filters.contains(filter) { $0.filters.append(filter) } } }
                    }
                }
                if view.filters.count > 1 {
                    Divider()
                    Toggle("Match any", isOn: Binding(get: { view.match == .any }, set: { any in change { $0.match = any ? .any : .all } }))
                }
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
        guard let first = all.first else { return nil }
        let words = all.count == 1 ? first : "\(all.count) filters"
        return words.count > 32 ? words.prefix(31) + "…" : words
    }

    private var ownWords: String { "Only #\(type.tag)" }

    // MARK: Fields and more

    private var fieldsMenu: some View {
        Menu {
            ForEach(type.properties, id: \.key) { property in
                Toggle(property.name, isOn: Binding(get: { !state.hidden.contains(property.key) }, set: { shown in
                    state.setHidden(shown ? state.hidden.filter { $0 != property.key } : state.hidden + [property.key], in: session)
                }))
            }
        } label: {
            ToolLabel(icon: "Sliders", title: "Fields", value: nil, compact: true)
        }
        .toolMenu()
        .iconHelp("Fields")
        .disabled(type.properties.isEmpty)
    }

    private func moreMenu(_ view: SavedView) -> some View {
        Menu {
            Menu("Layout") {
                ForEach(CollectionPage.layouts.filter { CollectionPage.fits($0, type.properties) }, id: \.self) { layout in
                    // A List made on the iPhone shows as a table here.
                    Toggle(layout.label, isOn: Binding(get: { view.view == layout || (layout == .table && view.view == .list) }, set: { chosen in
                        guard chosen else { return }
                        do { try state.setLayout(view.id, layout) } catch { session.notify("Could not save the view", failed: true) }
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
            if view.id != SavedView.liveID && state.views.count > 1 {
                Divider()
                Button("Delete view", role: .destructive) {
                    do { try state.delete(view.id) } catch { session.notify("Could not delete the view", failed: true) }
                }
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

extension TypeViewState {
    /// Changes the view on screen, and says so when it could not be saved.
    func change(in session: MacSession?, _ edit: (inout SavedView) -> Void) {
        do { try change(edit) } catch { session?.notify("Could not save the view", failed: true) }
    }

    /// Hides these fields in the view on screen, and says so when it could not be saved.
    func setHidden(_ keys: [String], in session: MacSession?) {
        do { try setHidden(keys) } catch { session?.notify("Could not save the view", failed: true) }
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
