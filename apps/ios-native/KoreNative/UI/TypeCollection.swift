import SwiftUI

/// A type's notes under its view row (Tauri's `MobileViewBar`): the view
/// pill on the left (its layout's glyph and name) opens the views, the
/// options on the right filter, sort, group and lay out the one on screen.
struct TypeCollection: View {
    let type: NoteType
    let zoom: Namespace.ID
    var query = ""
    let open: (NoteSummary) -> Void
    let openFolder: (String) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.writeFailed) private var writeFailed
    @State private var state: TypeViewState?
    @State private var sheet: Sheet?

    /// The two sheets; the options may open on a page of theirs.
    enum Sheet: Identifiable {
        case views, options(TypeViewOptionsSheet.Page? = nil)
        var id: String { if case .views = self { "views" } else { "options" } }
    }

    var body: some View {
        Group {
            if let state {
                content(state)
            } else {
                Color.clear.frame(maxHeight: 1)
            }
        }
        .onAppear {
            guard state == nil else { return }
            let vault = store.vault, type = type
            state = TypeViewState(type: type, saved: vault.savedViews(of: type)) { try vault.saveViews($0, of: type) }
        }
        .onChange(of: store.revision) {
            state?.reload(store.vault.savedViews(of: type))
        }
    }

    private func content(_ state: TypeViewState) -> some View {
        let view = state.current
        let shown = available.contains(view.view) ? view.view : .table
        let hidden = Set(state.hidden)
        let commands = TypeViewCommands(state, filter: { sheet = .options(.field($0.key)) }, failed: writeFailed)
        return VStack(alignment: .leading, spacing: 0) {
            TypeViewBar(
                view: view, layout: shown, properties: type.properties, filters: view.filters.count,
                viewsID: "type-views", optionsID: "type-options", commands: commands, sheet: $sheet)
                .padding(.horizontal, Tokens.space4)
                .padding(.top, Tokens.space2)
                .padding(.bottom, Tokens.space2)
            switch shown {
            case .table, .list:
                TypeTable(type: type, layout: shown, query: query, lens: view, hidden: hidden, frozen: state.frozen, commands: commands, open: open)
            default:
                TypeArranged(type: type, layout: shown, query: query, lens: view, hidden: hidden, open: open)
            }
        }
        .animation(.koreSnappy, value: view)
        .sheet(item: $sheet) { which in
            switch which {
            case .views: TypeViewsSheet(state: state, available: available, failed: writeFailed)
            case .options(let start): TypeViewOptionsSheet(type: type, state: state, layout: shown, failed: writeFailed, start: start)
            }
        }
    }

    /// The layouts the type's fields allow (Tauri's availableTypeViews): a
    /// board needs a field to lane by, a calendar and a timeline a date.
    private var available: [SavedView.Layout] {
        SavedView.Layout.allCases.filter { layout in
            switch layout {
            case .board: !TypeBoardLayout.groupable(type.properties).isEmpty
            case .calendar, .timeline: TypeCalendarLayout.dateProperty(type.properties) != nil
            default: true
            }
        }
    }
}

/// The row under a type's or a base's header: the view pill (its layout's
/// glyph and name) opens the views, a chip per filter says what is left in
/// (a tap takes it off), a list also says its sort, and the options button
/// opens filter, sort, group and fields.
struct TypeViewBar: View {
    let view: SavedView
    let layout: SavedView.Layout
    let properties: [SchemaProperty]
    /// Every filter on, those without a chip included (a base's own).
    let filters: Int
    let viewsID: String
    let optionsID: String
    let commands: TypeViewCommands
    @Binding var sheet: TypeCollection.Sheet?

    var body: some View {
        HStack(spacing: Tokens.space2) {
            KorePill(title: view.name, icon: layout.icon, menu: true) {
                Haptics.selection()
                sheet = .views
            }
            .fixedSize()
            .accessibilityLabel("View: \(view.name)")
            .accessibilityIdentifier(viewsID)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Tokens.space2) {
                    ForEach(view.filters, id: \.self, content: filterChip)
                    if layout == .list, let sort = view.sorts.first { sortChip(sort) }
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            options
                .accessibilityIdentifier(optionsID)
        }
    }

    private func filterChip(_ filter: ViewFilter) -> some View {
        let label = TypeLens.label(filter, properties: properties)
        return Button { commands.change { $0.filters.removeAll { $0 == filter } } } label: {
            HStack(spacing: Tokens.space2) {
                // A plain "is" says enough with its value.
                Text(filter.op == .is ? filter.text : label).lineLimit(1)
                KoreIcon(name: "Close", size: 14)
            }
            .chipFace()
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Remove \(label)")
    }

    private func sortChip(_ sort: ViewSort) -> some View {
        Menu {
            TypeMenu(sections: [TypeViewMenu.sort(sort.key, kind: TypeLens.sortKind(sort.key, properties: properties), sort: sort, commands: commands)])
        } label: {
            HStack(spacing: Tokens.space1) {
                Text(TypeLens.sortName(sort.key, properties: properties)).lineLimit(1)
                KoreIcon(name: sort.ascending ? "ArrowUp" : "ArrowDown", size: 14)
            }
            .chipFace()
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Sorted by \(TypeLens.sortName(sort.key, properties: properties))")
    }

    private var options: some View {
        KoreIconButton(icon: "Sliders", label: filters == 0 ? "View options" : "View options, \(filters) \(filters == 1 ? "filter" : "filters")",
                       kind: .content, tint: view.narrowed || filters > 0 ? Tokens.accent : Tokens.textSecondary) {
            Haptics.selection()
            sheet = .options()
        }
    }
}

private extension View {
    /// A chip beside the view pill: its shape, its accent wash.
    func chipFace() -> some View {
        font(.kore(.control, .medium))
            .foregroundStyle(Color(token: Tokens.accentSoftText))
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: KoreLayout.target)
            .background(Capsule().fill(Color(token: Tokens.accentSoft)))
            .contentShape(Capsule())
    }
}

extension NoteListScreen.Sort {
    /// A type's notes in this order: by title, by when they last changed,
    /// or by when this device last opened them (never opened ones follow,
    /// newest edit first).
    func ordered(_ notes: [NoteSummary], opened: [String: Date] = [:]) -> [NoteSummary] {
        switch field {
        case .opened:
            notes.sorted {
                let a = opened[$0.path] ?? .distantPast, b = opened[$1.path] ?? .distantPast
                if a != b { return a > b }
                if $0.modified != $1.modified { return $0.modified > $1.modified }
                return $0.path < $1.path
            }
        case .title:
            notes.sorted {
                let order = $0.displayTitle.localizedStandardCompare($1.displayTitle)
                return ascending ? order == .orderedAscending : order == .orderedDescending
            }
        case .updated:
            notes.sorted { ascending ? $0.modified < $1.modified : $0.modified > $1.modified }
        }
    }
}
