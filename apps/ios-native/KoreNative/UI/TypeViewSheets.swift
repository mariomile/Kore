import SwiftUI

extension View {
    /// A row of these sheets: 4 from the card's edges, so its own padding
    /// puts the content 16 in, and no space above or under it.
    func sheetRow(trailing: CGFloat = Tokens.cardInset) -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardInset, bottom: 0, trailing: trailing))
            .listRowSeparator(.hidden)
            .listRowBackground(Color(token: Tokens.surface))
    }
}

/// A list row that opens a page: label, its value, a chevron.
struct SheetPageRow: View {
    let label: String
    var icon: String? = nil
    var detail: String = ""
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            KoreRow(glyph: icon, title: label, accessory: detail.isEmpty ? .chevron : .valueChevron(detail),
                    tint: disabled ? Tokens.textMuted : Tokens.text)
                .padding(.horizontal, Tokens.rowPadding)
        }
        .buttonStyle(KorePressStyle())
        .disabled(disabled)
        .sheetRow()
        .accessibilityLabel(label)
        .accessibilityValue(detail)
    }
}

struct SheetFooter: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted))
    }
}

/// A round icon button inside a row (remove, add, more).
struct RowIconButton: View {
    let icon: String
    let label: String
    var tint: UIColor = Tokens.textSecondary
    let action: () -> Void

    var body: some View {
        KoreIconButton(icon: icon, label: label, kind: .content, tint: tint, action: action)
    }
}

struct SheetDoneButton: ToolbarContent {
    let dismiss: DismissAction
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button { dismiss() } label: { Label("Done", image: "Close") }
                .accessibilityLabel("Done")
        }
    }
}

// MARK: Options

/// The options of a type's view (filter, sort, group, fields, frozen
/// columns), after Tauri's mobile-view-options.tsx, from the type's page or
/// from a note's block. Every choice applies at once.
struct TypeViewOptionsSheet: View {
    let type: NoteType
    let state: TypeViewState
    /// The layout a page draws (the stored one when the fields allow it);
    /// nil for a block, which follows its view.
    var drawn: SavedView.Layout?
    let failed: (String) -> Void
    /// Set for a note's block: what else can be done with its view.
    var block: BlockViewActions?
    /// The notes to offer filter values from, when not the type's (a base's rows).
    var members: [NoteSummary]?
    /// The page to open on, with the list of options behind it.
    var start: Page?
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Page] = []
    @State private var rows: [TypeRow] = []
    /// The name typed for a view the block just made.
    @State private var name = ""

    enum Page: Hashable { case layout, filter, field(String), sort, group, fields, freeze }

    private var view: SavedView { state.current }
    private var layout: SavedView.Layout { drawn ?? view.noteLayout }
    private var properties: [SchemaProperty] { type.properties }
    private var groupChoices: [SchemaProperty] {
        switch layout {
        case .board: TypeBoardLayout.groupable(properties)
        case .table, .list, .timeline: TypeBoardLayout.tableGroupable(properties)
        default: []
        }
    }
    private var visible: [SchemaProperty] { properties.filter { !state.hidden.contains($0.key) } }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let block {
                    BlockViewSection(type: type, view: view, layout: layout, block: block, name: $name, rename: rename) { path.append(.layout) }
                }
                Section {
                    SheetPageRow(label: "Filter", icon: "Sym-filter", detail: view.filterWords(properties),
                            disabled: properties.isEmpty && view.filters.isEmpty) { path.append(.filter) }
                    let children = store.types.tagsBuilding(on: type.key)
                    if block == nil, !children.isEmpty {
                        Toggle(isOn: Binding(get: { state.ownOnly }, set: { state.ownOnly = $0 })) {
                            HStack(spacing: KoreLayout.glyphGap) {
                                KoreGlyph(name: "Hash").accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Only #\(type.tag)").font(.kore(.row)).foregroundStyle(Color(token: Tokens.text))
                                    Text("Leaves out \(children)").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(2)
                                }
                            }
                        }
                        .tint(Color(token: Tokens.accent))
                        .frame(minHeight: KoreLayout.target)
                        .padding(.horizontal, Tokens.rowPadding)
                        .sheetRow()
                    }
                    SheetPageRow(label: "Sort", icon: "SortVertical", detail: TypeLens.sortSummary(view.sorts, properties: properties)) { path.append(.sort) }
                    if !groupChoices.isEmpty {
                        SheetPageRow(label: "Group", icon: "Layers", detail: groupName) { path.append(.group) }
                    }
                } footer: {
                    if block != nil {
                        SheetFooter("On your Mac too.")
                    } else {
                        SheetFooter(state.saved.isEmpty ? "Filter, sort and group are kept on this iPhone." : "Filter, sort and group are saved in \u{201C}\(view.name)\u{201D}, on your Mac too.")
                    }
                }
                if layout != .board && !properties.isEmpty {
                    Section {
                        SheetPageRow(label: "Fields", icon: "TableView", detail: visible.count == properties.count ? "All" : "\(visible.count) of \(properties.count)") { path.append(.fields) }
                        if layout == .table && block == nil {
                            SheetPageRow(label: "Freeze columns", icon: "Pin", detail: frozenName) { path.append(.freeze) }
                        }
                    } footer: { if block == nil, layout == .table { SheetFooter("Column layout is kept on this iPhone.") } }
                }
                if let block, let keep = block.keep {
                    Section {
                        Button {
                            // Named before it is kept: the block takes the name along.
                            if let typed = ViewNameField.typed(name, over: view.name) { rename(typed) }
                            name = ""
                            dismiss()
                            keep()
                        } label: {
                            KoreRow(glyph: block.saved == nil ? "Layers" : "Copy", title: block.saved == nil ? "Save as a view" : "Change only here")
                                .padding(.horizontal, Tokens.rowPadding)
                        }
                        .buttonStyle(KorePressStyle())
                        .sheetRow()
                        .accessibilityIdentifier("view-keep")
                    }
                }
            }
            .koreList()
            .animation(.koreSnappy, value: view)
            .navigationTitle("View options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { SheetDoneButton(dismiss: dismiss) }
            .navigationDestination(for: Page.self) { page in
                Group {
                    switch page {
                    case .layout: layoutPage
                    case .filter: ViewFilterPage(view: view, properties: properties, change: change) { path.append(.field($0)) }
                    case let .field(key): fieldPage(key)
                    case .sort: sortPage
                    case .group: groupPage
                    case .fields: fieldsPage
                    case .freeze: freezePage
                    }
                }
                .koreList()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { SheetDoneButton(dismiss: dismiss) }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { if let start { path = [start] } }
        .onDisappear { block?.closed() }
        .task(id: store.revision) {
            let vault = store.vault, notes = members ?? store.notes(ofType: type.key)
            let values = await Task.detached(priority: .userInitiated) { vault.frontmatter(of: notes.map(\.path)) }.value
            rows = notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) }
        }
    }

    private func change(_ edit: (inout SavedView) -> Void) {
        do { try state.change(edit) } catch { failed("Couldn’t save the view.") }
    }

    private func rename(_ name: String) { change { $0.name = name } }

    private var groupName: String {
        if layout == .board {
            return (properties.first { $0.key == view.group } ?? groupChoices.first)?.name ?? "None"
        }
        return properties.first { $0.key == view.tableGroup }?.name ?? "None"
    }

    private var frozenName: String {
        switch state.frozen {
        case "": "None"
        case TypeViewState.frozenTitle: "Title"
        default: properties.first { $0.key == state.frozen }.map { "Up to \($0.name)" } ?? "Title"
        }
    }

    // MARK: Layout

    private var layoutPage: some View {
        List {
            Section {
                ForEach(CollectionFence.layouts.filter { $0.fits(properties) }) { choice in
                    ChoiceRow(label: choice.label, icon: choice.icon, chosen: layout == choice) { change { $0.view = choice } }
                }
            }
        }
        .navigationTitle("Layout")
        .koreFeedback(.selection, trigger: view.view)
    }

    // MARK: Filter

    @ViewBuilder private func fieldPage(_ key: String) -> some View {
        if let property = properties.first(where: { $0.key == key }) {
            TypeFieldFilterPage(property: property, values: TypeLens.inventory(rows, property), filters: view.filters, change: change)
        }
    }

    // MARK: Sort

    private var sortPage: some View {
        let fields = TypeLens.sortFields(properties)
        return List {
            if !view.sorts.isEmpty {
                Section {
                    ForEach(view.sorts, id: \.key) { sort in
                        HStack(spacing: Tokens.space2) {
                            Text(TypeLens.sortName(sort.key, properties: properties))
                                .font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                            Spacer(minLength: Tokens.space2)
                            Button {
                                Haptics.selection()
                                change { v in if let i = v.sorts.firstIndex(of: sort) { v.sorts[i].ascending.toggle() } }
                            } label: {
                                Text(sort.ascending ? "Ascending" : "Descending")
                                    .font(.kore(.secondary, .medium))
                                    .foregroundStyle(Color(token: Tokens.textSecondary))
                                    .padding(.horizontal, Tokens.space3)
                                    .padding(.vertical, Tokens.space2)
                                    .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                                    .frame(minHeight: KoreLayout.target)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            RowIconButton(icon: "Close", label: "Remove sort by \(TypeLens.sortName(sort.key, properties: properties))") {
                                Haptics.selection()
                                change { $0.sorts.removeAll { $0.key == sort.key } }
                            }
                        }
                        .padding(.leading, Tokens.rowPadding)
                        .frame(minHeight: KoreLayout.rowSingle)
                        .sheetRow(trailing: Tokens.rowPadding)
                    }
                } header: { SectionTitle(text: "Sorted by") } footer: {
                    if view.sorts.count >= 2 { SheetFooter("Each sort breaks the ties of the one above it.") }
                }
            }
            let rest = fields.filter { field in !view.sorts.contains { $0.key == field.key } }
            if !rest.isEmpty {
                Section {
                    ForEach(rest, id: \.key) { field in
                        HStack(spacing: Tokens.space2) {
                            Text(field.name).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                            Spacer(minLength: Tokens.space2)
                            RowIconButton(icon: "Plus", label: "Sort by \(field.name)", tint: Tokens.accent) {
                                Haptics.selection()
                                change { $0.sorts.append(ViewSort(key: field.key, ascending: true)) }
                            }
                        }
                        .padding(.leading, Tokens.rowPadding)
                        .frame(minHeight: KoreLayout.rowSingle)
                        .sheetRow(trailing: Tokens.rowPadding)
                    }
                } header: { SectionTitle(text: view.sorts.isEmpty ? "Sort by" : "Then by") } footer: {
                    if view.sorts.isEmpty { SheetFooter("Unsorted notes keep the most recently edited first.") }
                }
            }
        }
        .navigationTitle("Sort")
    }

    // MARK: Group

    private var groupPage: some View {
        List {
            Section {
                if layout == .board {
                    let chosen = view.group.flatMap { g in groupChoices.first { $0.key == g } } ?? groupChoices.first
                    ForEach(groupChoices, id: \.key) { property in
                        ChoiceRow(label: property.name, icon: PropertyKindIcons.of(property.type), chosen: chosen?.key == property.key) {
                            change { $0.group = property.key }
                        }
                    }
                } else {
                    ChoiceRow(label: "None", chosen: view.tableGroup == nil) { change { $0.tableGroup = nil } }
                    ForEach(groupChoices, id: \.key) { property in
                        ChoiceRow(label: property.name, icon: PropertyKindIcons.of(property.type), chosen: view.tableGroup == property.key) {
                            change { $0.tableGroup = property.key }
                        }
                    }
                }
            } header: { SectionTitle(text: "Group by") } footer: {
                if layout == .board { SheetFooter("A board always groups its cards into lanes.") }
            }
        }
        .navigationTitle("Group")
        .koreFeedback(.selection, trigger: view)
    }

    // MARK: Fields and columns

    private var fieldsPage: some View {
        List {
            Section {
                ForEach(properties, id: \.key) { property in
                    KoreToggleRow(glyph: PropertyKindIcons.of(property.type), title: property.name, isOn: Binding(get: { !state.hidden.contains(property.key) }, set: { on in
                        Haptics.selection()
                        do {
                            try state.setHidden(on ? state.hidden.filter { $0 != property.key } : state.hidden + [property.key])
                        } catch {
                            failed("Couldn’t save the view.")
                        }
                    }))
                    .sheetRow()
                }
            } header: { SectionTitle(text: "Show") } footer: { SheetFooter("The title always shows.") }
        }
        .navigationTitle("Fields")
    }

    private var freezePage: some View {
        List {
            Section {
                ChoiceRow(label: "None", chosen: state.frozen == "") { state.setFrozen("") }
                ChoiceRow(label: "Title", chosen: frozenName == "Title") { state.setFrozen(TypeViewState.frozenTitle) }
                ForEach(visible, id: \.key) { property in
                    ChoiceRow(label: "Up to \(property.name)", chosen: state.frozen == property.key) { state.setFrozen(property.key) }
                }
            } header: { SectionTitle(text: "Keep visible while scrolling sideways") } footer: {
                SheetFooter("Frozen columns stay anchored on the left edge.")
            }
        }
        .navigationTitle("Freeze columns")
        .koreFeedback(.selection, trigger: state.frozen)
    }
}

/// One field's filters: its values to pick, a condition to type, and
/// Is set / Is empty (Ticked / Not ticked for a checkbox).
struct TypeFieldFilterPage: View {
    let property: SchemaProperty
    let values: [String]
    let filters: [ViewFilter]
    let change: ((inout SavedView) -> Void) -> Void
    @State private var drafts: [ViewFilter.Operator: String] = [:]
    @State private var days: [ViewFilter.Operator: Date] = [:]

    private var operators: [ViewFilter.Operator] { TypeLens.operators(property.type) }
    private var isDate: Bool { ["date", "created", "updated"].contains(property.type) }
    private var colored: Bool { ["select", "status", "multiselect"].contains(property.type) }

    var body: some View {
        List {
            if operators.contains(.is), !values.isEmpty {
                Section {
                    ForEach(values, id: \.self) { value in
                        let filter = ViewFilter(key: property.key, op: .is, text: value)
                        Button { toggle(filter) } label: {
                            HStack(spacing: Tokens.space2) {
                                if colored {
                                    OptionBadge(option: value, colors: property.shownColors)
                                } else {
                                    Text(value).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                                }
                                Spacer(minLength: Tokens.space2)
                                if filters.contains(filter) { KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent)) }
                            }
                            .padding(.horizontal, Tokens.rowPadding)
                            .frame(minHeight: KoreLayout.rowSingle)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(KorePressStyle())
                        .accessibilityAddTraits(filters.contains(filter) ? .isSelected : [])
                        .sheetRow()
                    }
                } header: { SectionTitle(text: "Is") } footer: {
                    if values.count > 1 { SheetFooter("Pick several to show any of them.") }
                }
            }
            let conditions = operators.filter { [.contains, .gt, .lt].contains($0) }
            if !conditions.isEmpty {
                Section {
                    ForEach(conditions, id: \.self) { op in condition(op) }
                } header: { SectionTitle(text: "Condition") }
            }
            Section {
                presence(.notEmpty, property.type == "checkbox" ? "Ticked" : "Is set")
                presence(.empty, property.type == "checkbox" ? "Not ticked" : "Is empty")
            } header: { SectionTitle(text: property.type == "checkbox" ? "Show" : "Or") }
        }
        .koreList()
        .navigationTitle(property.name)
    }

    private func toggle(_ filter: ViewFilter) {
        Haptics.selection()
        change { view in
            if let index = view.filters.firstIndex(of: filter) { view.filters.remove(at: index) } else { view.filters.append(filter) }
        }
    }

    private func add(_ filter: ViewFilter) {
        Haptics.selection()
        change { view in if !view.filters.contains(filter) { view.filters.append(filter) } }
    }

    private func label(_ op: ViewFilter.Operator) -> String {
        switch op {
        case .contains: "Contains"
        case .gt: isDate ? "After" : "More than"
        default: isDate ? "Before" : "Less than"
        }
    }

    private func condition(_ op: ViewFilter.Operator) -> some View {
        HStack(spacing: Tokens.space2) {
            Text(label(op)).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).fixedSize()
            if isDate {
                DatePicker(label(op), selection: Binding(get: { days[op] ?? .now }, set: { days[op] = $0 }), displayedComponents: .date)
                    .tint(Color(token: Tokens.controlTint))
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                TextField("Value", text: Binding(get: { drafts[op] ?? "" }, set: { drafts[op] = $0 }))
                    .font(.kore(.row))
                    .multilineTextAlignment(.trailing)
                    .keyboardType(op == .contains ? .default : .decimalPad)
                    .submitLabel(.done)
                    .onSubmit { commit(op) }
            }
            RowIconButton(icon: "Plus", label: "Add \(label(op).lowercased()) filter", tint: Tokens.accent) { commit(op) }
        }
        .padding(.leading, Tokens.rowPadding)
        .frame(minHeight: KoreLayout.rowSingle)
        .sheetRow(trailing: Tokens.rowPadding)
    }

    private func commit(_ op: ViewFilter.Operator) {
        let text = isDate ? TypeLens.dayFormat.string(from: days[op] ?? .now) : (drafts[op] ?? "").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        add(ViewFilter(key: property.key, op: op, text: text))
        drafts[op] = nil
    }

    private func presence(_ op: ViewFilter.Operator, _ title: String) -> some View {
        let filter = ViewFilter(key: property.key, op: op, text: "")
        return ChoiceRow(label: title, chosen: filters.contains(filter)) { toggle(filter) }
    }
}

/// A view's filters: the ones it has, then the fields to filter by.
struct ViewFilterPage: View {
    let view: SavedView
    let properties: [SchemaProperty]
    let change: ((inout SavedView) -> Void) -> Void
    let open: (String) -> Void

    var body: some View {
        List {
            if !view.filters.isEmpty {
                Section {
                    ForEach(Array(view.filters.enumerated()), id: \.offset) { _, filter in
                        HStack(spacing: Tokens.space2) {
                            Text(TypeLens.label(filter, properties: properties))
                                .font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).lineLimit(2)
                            Spacer(minLength: Tokens.space2)
                            RowIconButton(icon: "Close", label: "Remove \(TypeLens.label(filter, properties: properties))") {
                                Haptics.selection()
                                change { $0.filters.removeAll { $0 == filter } }
                            }
                        }
                        .padding(.leading, Tokens.rowPadding)
                        .frame(minHeight: KoreLayout.rowSingle)
                        .sheetRow(trailing: Tokens.rowPadding)
                    }
                } header: { SectionTitle(text: "Showing notes where") }
                if view.filters.count >= 2 {
                    Section {
                        KoreSegmented(options: [.init(value: FilterMatch.all, title: "All", label: "All"),
                                                .init(value: FilterMatch.any, title: "Any", label: "Any")],
                                      selection: Binding(get: { view.match }, set: { m in change { $0.match = m } }),
                                      fullWidth: true)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    } header: { SectionTitle(text: "Match") }
                }
            }
            Section {
                ForEach(properties, id: \.key) { property in
                    let count = view.filters.filter { $0.key == property.key }.count
                    SheetPageRow(label: property.name, detail: count == 0 ? "" : "\(count)") { open(property.key) }
                }
            } header: { SectionTitle(text: view.filters.isEmpty ? "Filter by" : "Add a filter") }
            if !view.filters.isEmpty {
                Section {
                    Button(role: .destructive) {
                        Haptics.notify(.warning)
                        change { $0.filters = []; $0.match = .all }
                    } label: {
                        KoreRow(title: "Clear filters", tint: Tokens.destructive)
                            .padding(.horizontal, Tokens.rowPadding)
                    }
                    .buttonStyle(KorePressStyle())
                    .sheetRow()
                }
            }
        }
        .koreList()
        .navigationTitle("Filter")
    }
}
