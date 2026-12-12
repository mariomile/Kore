import SwiftUI

/// A type page's two sheets, after Tauri's mobile-views-sheet.tsx and
/// mobile-view-options.tsx: the views (switch, add, rename, change layout,
/// delete) and the options of the one on screen (filter, sort, group,
/// fields, frozen columns). Every choice applies at once.

/// A list row that opens a page: label, its value, a chevron.
private struct PageRow: View {
    let label: String
    var detail: String = ""
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.space2) {
                Text(label).font(.inter(16, .medium)).foregroundStyle(Color(token: disabled ? Tokens.textMuted : Tokens.text))
                Spacer(minLength: Tokens.space2)
                Text(detail).font(.inter(14, .medium)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        // A 44 pt row, as Tauri's sheet rows: no extra inset above or below.
        .listRowInsets(EdgeInsets(top: 0, leading: Tokens.space5, bottom: 0, trailing: Tokens.space5))
        .listRowSeparator(.hidden)
        .listRowBackground(Color(token: Tokens.surface))
        .accessibilityValue(detail)
    }
}

private struct Footer: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
    }
}

/// A round icon button inside a row (remove, add, more).
private struct RowIconButton: View {
    let icon: String
    let label: String
    var tint: UIColor = Tokens.textMuted
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            KoreIcon(name: icon, size: 16)
                .foregroundStyle(Color(token: tint))
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color(token: Tokens.surfaceActive)))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct DoneButton: ToolbarContent {
    let dismiss: DismissAction
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button { dismiss() } label: { Label("Done", image: "Close") }
                .accessibilityLabel("Done")
        }
    }
}

// MARK: Views

struct TypeViewsSheet: View {
    let state: TypeViewState
    let available: [SavedView.Layout]
    let failed: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Page] = []

    enum Page: Hashable { case new, edit(String) }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(state.views) { view in
                        viewRow(view)
                    }
                }
                Section {
                    Button { path.append(.new) } label: {
                        HStack(spacing: Tokens.space2) {
                            KoreIcon(name: "Plus", size: 20).foregroundStyle(Color(token: Tokens.accent))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("New view").font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                                Text(available.map(\.label).joined(separator: ", "))
                                    .font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color(token: Tokens.surface))
                    .accessibilityIdentifier("views-new")
                }
            }
            .koreList()
            .navigationTitle(state.views.count == 1 ? "1 view" : "\(state.views.count) views")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { DoneButton(dismiss: dismiss) }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .new: newPage
                case let .edit(id): TypeViewEditPage(state: state, id: id, available: available, failed: failed) { path.removeAll() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func viewRow(_ view: SavedView) -> some View {
        let chosen = view.id == state.current.id
        return HStack(spacing: Tokens.space2) {
            Button {
                Haptics.selection()
                state.show(view.id)
                dismiss()
            } label: {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: view.view.icon, size: 20).foregroundStyle(Color(token: chosen ? Tokens.accent : Tokens.textSecondary))
                    Text(view.name).font(.inter(16, chosen ? .semibold : .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                    Spacer(minLength: Tokens.space2)
                    if chosen { KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent)) }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(chosen ? .isSelected : [])
            if view.id != SavedView.liveID {
                RowIconButton(icon: "MoreHorizontal", label: "Edit \(view.name)") { path.append(.edit(view.id)) }
            }
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color(token: chosen ? Tokens.accentSoft : Tokens.surface))
    }

    private var newPage: some View {
        List {
            Section {
                ForEach(available, id: \.self) { layout in
                    Button {
                        do {
                            try state.add(layout)
                            Haptics.notify(.success)
                            dismiss()
                        } catch {
                            failed("Couldn't save the new view.")
                        }
                    } label: {
                        HStack(spacing: Tokens.space2) {
                            KoreIcon(name: layout.icon, size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(layout.label).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                                Text(layout.summary).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color(token: Tokens.surface))
                }
            } header: { SectionTitle(text: "Choose a layout") }
        }
        .koreList()
        .navigationTitle("New view")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { DoneButton(dismiss: dismiss) }
    }
}

/// One saved view: its name, its layout, and Delete while others remain.
private struct TypeViewEditPage: View {
    let state: TypeViewState
    let id: String
    let available: [SavedView.Layout]
    let failed: (String) -> Void
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    private var view: SavedView? { state.saved.first { $0.id == id } }

    var body: some View {
        List {
            if let view {
                Section {
                    HStack(spacing: Tokens.space2) {
                        TextField("View name", text: $name)
                            .font(.inter(16, .medium))
                            .submitLabel(.done)
                            .onSubmit(save)
                            .accessibilityIdentifier("view-name")
                        Button("Save", action: save)
                            .font(.inter(15, .semibold))
                            .tint(Color(token: Tokens.accent))
                            .disabled(trimmed.isEmpty || trimmed == view.name)
                    }
                    .frame(minHeight: 44)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color(token: Tokens.surface))
                } header: { SectionTitle(text: "Name") }
                Section {
                    ForEach(available, id: \.self) { layout in
                        ChoiceRow(label: layout.label, icon: layout.icon, chosen: view.view == layout) {
                            do { try state.setLayout(id, layout) } catch { failed("Couldn't save the view.") }
                        }
                    }
                } header: { SectionTitle(text: "Layout") }
                if state.saved.count > 1 {
                    Section {
                        Button(role: .destructive) {
                            Haptics.notify(.warning)
                            do { try state.delete(id); done() } catch { failed("Couldn't delete the view.") }
                        } label: {
                            Label("Delete view", image: "Trash")
                                .font(.inter(16, .medium))
                                .frame(minHeight: 44)
                        }
                        .foregroundStyle(Color(token: Tokens.destructive))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color(token: Tokens.surface))
                    }
                }
            }
        }
        .koreList()
        .navigationTitle(view?.name ?? "View")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { DoneButton(dismiss: dismiss) }
        .onAppear { name = view?.name ?? "" }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard let view, !trimmed.isEmpty, trimmed != view.name else { return }
        do { try state.rename(id, to: trimmed); done() } catch { failed("Couldn't rename the view.") }
    }
}

// MARK: Options

struct TypeViewOptionsSheet: View {
    let type: NoteType
    let state: TypeViewState
    /// The layout on screen (the stored one when the fields allow it).
    let layout: SavedView.Layout
    let failed: (String) -> Void
    /// A collection fence in a note: everything is saved in the fence.
    var embedded = false
    /// The notes to offer filter values from, when not the type's (a base's rows).
    var members: [NoteSummary]?
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Page] = []
    @State private var rows: [TypeRow] = []

    enum Page: Hashable { case filter, field(String), sort, group, fields, freeze }

    private var view: SavedView { state.current }
    private var properties: [SchemaProperty] { type.properties }
    private var groupChoices: [SchemaProperty] {
        switch layout {
        case .board: TypeBoardLayout.groupable(properties)
        case .table, .timeline: TypeBoardLayout.tableGroupable(properties)
        default: []
        }
    }
    private var visible: [SchemaProperty] { properties.filter { !state.hidden.contains($0.key) } }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    PageRow(label: "Filter", detail: view.filters.isEmpty ? "None" : "\(view.filters.count)",
                            disabled: properties.isEmpty && view.filters.isEmpty) { path.append(.filter) }
                    PageRow(label: "Sort", detail: TypeLens.sortSummary(view.sorts, properties: properties)) { path.append(.sort) }
                    if !groupChoices.isEmpty {
                        PageRow(label: "Group", detail: groupName) { path.append(.group) }
                    }
                } footer: {
                    if embedded {
                        Footer("Saved in this note\u{2019}s view block, on your Mac too.")
                    } else {
                        Footer("Filter, sort and group are saved in \u{201C}\(view.name)\u{201D}, on your Mac too.")
                    }
                }
                if layout != .board && !properties.isEmpty {
                    Section {
                        PageRow(label: "Fields", detail: visible.count == properties.count ? "All" : "\(visible.count) of \(properties.count)") { path.append(.fields) }
                        if layout == .table && !embedded {
                            PageRow(label: "Freeze columns", detail: frozenName) { path.append(.freeze) }
                        }
                    } footer: { if !embedded { Footer("Column layout is kept on this iPhone.") } }
                }
            }
            .koreList()
            .navigationTitle("View options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { DoneButton(dismiss: dismiss) }
            .navigationDestination(for: Page.self) { page in
                Group {
                    switch page {
                    case .filter: filterPage
                    case let .field(key): fieldPage(key)
                    case .sort: sortPage
                    case .group: groupPage
                    case .fields: fieldsPage
                    case .freeze: freezePage
                    }
                }
                .koreList()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { DoneButton(dismiss: dismiss) }
            }
        }
        .presentationDetents([.medium, .large])
        .task(id: store.revision) {
            let vault = store.vault, notes = members ?? store.notes(ofType: type.key)
            let values = await Task.detached(priority: .userInitiated) { vault.frontmatter(of: notes.map(\.path)) }.value
            rows = notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) }
        }
    }

    private func change(_ edit: (inout SavedView) -> Void) {
        do { try state.change(edit) } catch { failed("Couldn't save the view.") }
    }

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

    // MARK: Filter

    private var filterPage: some View {
        List {
            if !view.filters.isEmpty {
                Section {
                    ForEach(Array(view.filters.enumerated()), id: \.offset) { _, filter in
                        HStack(spacing: Tokens.space2) {
                            Text(TypeLens.label(filter, properties: properties))
                                .font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(2)
                            Spacer(minLength: Tokens.space2)
                            RowIconButton(icon: "Close", label: "Remove \(TypeLens.label(filter, properties: properties))") {
                                Haptics.selection()
                                change { $0.filters.removeAll { $0 == filter } }
                            }
                        }
                        .frame(minHeight: 44)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color(token: Tokens.surface))
                    }
                } header: { SectionTitle(text: "Showing notes where") }
                if view.filters.count >= 2 {
                    Section {
                        Picker("Match", selection: Binding(get: { view.match }, set: { m in change { $0.match = m } })) {
                            Text("All").tag(FilterMatch.all)
                            Text("Any").tag(FilterMatch.any)
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    } header: { SectionTitle(text: "Match") }
                }
            }
            Section {
                ForEach(properties, id: \.key) { property in
                    let count = view.filters.filter { $0.key == property.key }.count
                    PageRow(label: property.name, detail: count == 0 ? "" : "\(count)") { path.append(.field(property.key)) }
                }
            } header: { SectionTitle(text: view.filters.isEmpty ? "Filter by" : "Add a filter") }
            if !view.filters.isEmpty {
                Section {
                    Button(role: .destructive) {
                        Haptics.notify(.warning)
                        change { $0.filters = []; $0.match = .all }
                    } label: {
                        Text("Clear filters").font(.inter(16, .medium)).frame(minHeight: 44)
                    }
                    .foregroundStyle(Color(token: Tokens.destructive))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color(token: Tokens.surface))
                }
            }
        }
        .navigationTitle("Filter")
    }

    @ViewBuilder private func fieldPage(_ key: String) -> some View {
        if let property = properties.first(where: { $0.key == key }) {
            TypeFieldFilterPage(property: property, values: TypeLens.inventory(rows, property), filters: view.filters) { filter in
                Haptics.selection()
                change { view in
                    if let i = view.filters.firstIndex(of: filter) { view.filters.remove(at: i) } else { view.filters.append(filter) }
                }
            } add: { filter in
                Haptics.selection()
                change { view in if !view.filters.contains(filter) { view.filters.append(filter) } }
            }
            .navigationTitle(property.name)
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
                                .font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                            Spacer(minLength: Tokens.space2)
                            Button {
                                Haptics.selection()
                                change { v in if let i = v.sorts.firstIndex(of: sort) { v.sorts[i].ascending.toggle() } }
                            } label: {
                                Text(sort.ascending ? "Ascending" : "Descending")
                                    .font(.inter(13, .medium))
                                    .foregroundStyle(Color(token: Tokens.accentSoftText))
                                    .padding(.horizontal, Tokens.space3)
                                    .frame(height: 32)
                                    .background(Capsule().fill(Color(token: Tokens.accentSoft)))
                                    .frame(minHeight: 44)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            RowIconButton(icon: "Close", label: "Remove sort by \(TypeLens.sortName(sort.key, properties: properties))") {
                                Haptics.selection()
                                change { $0.sorts.removeAll { $0.key == sort.key } }
                            }
                        }
                        .frame(minHeight: 44)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color(token: Tokens.surface))
                    }
                } header: { SectionTitle(text: "Sorted by") } footer: {
                    if view.sorts.count >= 2 { Footer("Each sort breaks the ties of the one above it.") }
                }
            }
            let rest = fields.filter { field in !view.sorts.contains { $0.key == field.key } }
            if !rest.isEmpty {
                Section {
                    ForEach(rest, id: \.key) { field in
                        HStack(spacing: Tokens.space2) {
                            Text(field.name).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                            Spacer(minLength: Tokens.space2)
                            RowIconButton(icon: "Plus", label: "Sort by \(field.name)", tint: Tokens.accent) {
                                Haptics.selection()
                                change { $0.sorts.append(ViewSort(key: field.key, ascending: true)) }
                            }
                        }
                        .frame(minHeight: 44)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color(token: Tokens.surface))
                    }
                } header: { SectionTitle(text: view.sorts.isEmpty ? "Sort by" : "Then by") } footer: {
                    if view.sorts.isEmpty { Footer("Unsorted notes keep the most recently edited first.") }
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
                        ChoiceRow(label: property.name, icon: TypeTable.icon(property.type), chosen: chosen?.key == property.key) {
                            change { $0.group = property.key }
                        }
                    }
                } else {
                    ChoiceRow(label: "None", chosen: view.tableGroup == nil) { change { $0.tableGroup = nil } }
                    ForEach(groupChoices, id: \.key) { property in
                        ChoiceRow(label: property.name, icon: TypeTable.icon(property.type), chosen: view.tableGroup == property.key) {
                            change { $0.tableGroup = property.key }
                        }
                    }
                }
            } header: { SectionTitle(text: "Group by") } footer: {
                if layout == .board { Footer("A board always groups its cards into lanes.") }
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
                    Toggle(isOn: Binding(get: { !state.hidden.contains(property.key) }, set: { on in
                        Haptics.selection()
                        state.setHidden(on ? state.hidden.filter { $0 != property.key } : state.hidden + [property.key])
                    })) {
                        HStack(spacing: Tokens.space2) {
                            KoreIcon(name: TypeTable.icon(property.type), size: 18).foregroundStyle(Color(token: Tokens.textSecondary))
                            Text(property.name).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                        }
                    }
                    .tint(Color(token: Tokens.accent))
                    .frame(minHeight: 44)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color(token: Tokens.surface))
                }
            } header: { SectionTitle(text: "Show") } footer: { Footer("The title always shows.") }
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
                Footer("Frozen columns stay anchored on the left edge.")
            }
        }
        .navigationTitle("Freeze columns")
        .koreFeedback(.selection, trigger: state.frozen)
    }
}

/// One field's filters: its values to pick, a condition to type, and
/// Is set / Is empty (Ticked / Not ticked for a checkbox).
private struct TypeFieldFilterPage: View {
    let property: SchemaProperty
    let values: [String]
    let filters: [ViewFilter]
    let toggle: (ViewFilter) -> Void
    let add: (ViewFilter) -> Void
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
                                    Circle().fill(Color(token: Tokens.optionDot(OptionColor.of(value, colors: property.colors)))).frame(width: 8, height: 8)
                                }
                                Text(value).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                                Spacer(minLength: Tokens.space2)
                                if filters.contains(filter) { KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent)) }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color(token: filters.contains(filter) ? Tokens.accentSoft : Tokens.surface))
                    }
                } header: { SectionTitle(text: "Is") } footer: {
                    if values.count > 1 { Footer("Pick several to show any of them.") }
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
            Text(label(op)).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text)).fixedSize()
            if isDate {
                DatePicker(label(op), selection: Binding(get: { days[op] ?? .now }, set: { days[op] = $0 }), displayedComponents: .date)
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                TextField("Value", text: Binding(get: { drafts[op] ?? "" }, set: { drafts[op] = $0 }))
                    .font(.inter(16))
                    .multilineTextAlignment(.trailing)
                    .keyboardType(op == .contains ? .default : .decimalPad)
                    .submitLabel(.done)
                    .onSubmit { commit(op) }
            }
            RowIconButton(icon: "Plus", label: "Add \(label(op).lowercased()) filter", tint: Tokens.accent) { commit(op) }
        }
        .frame(minHeight: 44)
        .listRowSeparator(.hidden)
        .listRowBackground(Color(token: Tokens.surface))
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
