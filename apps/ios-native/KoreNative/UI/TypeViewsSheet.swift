import SwiftUI

/// A type's views, in their order: the first is the one the type opens on.
/// Each opens on a tap, takes another place by a drag, and has its name,
/// filters, layout and way into a note behind •••. A base lists its file's
/// views, with no other order and no way into a note.
struct TypeViewsSheet: View {
    let type: NoteType
    let state: TypeViewState
    let available: [SavedView.Layout]
    let failed: (String) -> Void
    /// Puts a view on screen.
    let show: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Page] = []
    @State private var notice: PropertyNotice?

    enum Page: Hashable { case new, edit(String, isNew: Bool = false), filter(String), field(String, of: String), show(String) }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(state.views, content: viewRow)
                        .onMove(perform: state.canReorder ? move : nil)
                } footer: {
                    if state.canReorder { SheetFooter("The first one opens with the type. Drag to reorder.") }
                }
                Section {
                    Button { path.append(.new) } label: {
                        KoreRow(glyph: "Plus", title: "New view", subtitle: available.map(\.label).joined(separator: ", "), glyphTint: Tokens.accent)
                            .padding(.horizontal, Tokens.rowPadding)
                    }
                    .buttonStyle(KorePressStyle())
                    .sheetRow()
                    .accessibilityIdentifier("views-new")
                }
            }
            .koreList()
            .navigationTitle(state.views.count == 1 ? "1 view" : "\(state.views.count) views")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { SheetDoneButton(dismiss: dismiss) }
            .navigationDestination(for: Page.self) { page in
                destination(page)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { SheetDoneButton(dismiss: dismiss) }
            }
        }
        .modifier(NoticeToast(notice: $notice, covered: false))
        // A sheet has no tab bar for the notice to stand over.
        .environment(\.tabBarClearance, 0)
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private func destination(_ page: Page) -> some View {
        switch page {
        case .new: newPage
        case let .edit(id, isNew):
            TypeViewEditPage(type: type, state: state, id: id, isNew: isNew, available: available, change: { edit in change(id, edit) }, open: { path.append($0) }, delete: { delete(id) })
        case let .filter(id):
            if let view = view(id) { ViewFilterPage(view: view, properties: type.properties, change: { edit in change(id, edit) }) { path.append(.field($0, of: id)) } }
        case let .field(key, id):
            if let view = view(id), let property = type.properties.first(where: { $0.key == key }) {
                TypeViewFieldPage(type: type, property: property, filters: view.filters) { edit in change(id, edit) }
            }
        case let .show(id):
            ShowInNotePage(type: type, view: state.saved.first { $0.id == id }, done: dismiss)
        }
    }

    private func view(_ id: String) -> SavedView? { state.views.first { $0.id == id } }

    private func viewRow(_ view: SavedView) -> some View {
        let chosen = view.id == state.current.id
        return HStack(spacing: Tokens.space2) {
            Button {
                Haptics.selection()
                if !chosen { show(view.id) }
                dismiss()
            } label: {
                KoreRow(glyph: view.view.icon, title: view.name, accessory: chosen ? .check : .none)
                    .padding(.leading, Tokens.rowPadding)
            }
            .buttonStyle(KorePressStyle())
            .accessibilityAddTraits(chosen ? .isSelected : [])
            if view.id != SavedView.liveID || !state.isBase {
                RowIconButton(icon: "MoreHorizontal", label: "Edit \(view.name)") {
                    path.append(view.id == SavedView.liveID ? .show(view.id) : .edit(view.id))
                }
            }
        }
        .sheetRow(trailing: Tokens.rowPadding)
    }

    private var newPage: some View {
        List {
            Section {
                ForEach(available, id: \.self) { layout in
                    Button { add(layout) } label: {
                        KoreRow(glyph: layout.icon, title: layout.label, subtitle: layout.summary)
                            .padding(.horizontal, Tokens.rowPadding)
                    }
                    .buttonStyle(KorePressStyle())
                    .sheetRow()
                }
            } header: { SectionTitle(text: "Choose a layout") }
        }
        .koreList()
        .navigationTitle("New view")
    }

    // MARK: Changes

    /// A new view of a type goes on to its name and its filters; a base's
    /// opens at once.
    private func add(_ layout: SavedView.Layout) {
        do {
            let added = try state.add(layout, named: state.isBase ? nil : SavedView.newName)
            Haptics.notify(.success)
            if state.isBase { dismiss() } else { path = [.edit(added.id, isNew: true)] }
        } catch {
            failed("Couldn’t save the new view.")
        }
    }

    private func change(_ id: String, _ edit: (inout SavedView) -> Void) {
        do { try state.change(id, edit) } catch { failed("Couldn’t save the view.") }
    }

    private func move(_ source: IndexSet, _ destination: Int) {
        let first = state.saved.first?.id, order = state.saved.map(\.id)
        do {
            try state.move(fromOffsets: source, toOffset: destination)
        } catch {
            failed("Couldn’t save the order.")
            return
        }
        Haptics.selection()
        guard let now = state.saved.first, now.id != first, let moved = source.first.map({ order[$0] }), let place = source.first else { return }
        notice = PropertyNotice(text: "\(type.name) now opens on “\(now.name)”") {
            do { try state.move(moved, to: place) } catch { failed("Couldn’t save the order.") }
        }
    }

    private func delete(_ id: String) {
        do {
            guard let gone = try state.delete(id) else { return }
            Haptics.notify(.warning)
            path = []
            notice = PropertyNotice(text: "Deleted \(gone.view.name)", icon: "Trash") {
                do { try state.restore(gone.view, at: gone.place) } catch { failed("Couldn’t bring the view back.") }
            }
        } catch {
            failed("Couldn’t delete the view.")
        }
    }
}

/// One saved view: its name, its filters, its way into a note, its layout,
/// and Delete while others remain.
private struct TypeViewEditPage: View {
    let type: NoteType
    let state: TypeViewState
    let id: String
    let isNew: Bool
    let available: [SavedView.Layout]
    let change: ((inout SavedView) -> Void) -> Void
    let open: (TypeViewsSheet.Page) -> Void
    let delete: () -> Void
    @State private var name = ""

    var body: some View {
        let view = state.saved.first { $0.id == id }
        List {
            if let view {
                Section {
                    ViewNameField(name: view.name, isNew: isNew, draft: $name) { name in change { $0.name = name } }
                } header: { SectionTitle(text: "Name") }
                if !state.isBase {
                    Section {
                        SheetPageRow(label: "Filter", icon: "Sym-filter", detail: view.filterWords(type.properties), disabled: type.properties.isEmpty) { open(.filter(id)) }
                        SheetPageRow(label: "Show in a note", icon: "Note") { open(.show(id)) }
                    }
                }
                Section {
                    ForEach(available, id: \.self) { layout in
                        ChoiceRow(label: layout.label, icon: layout.icon, chosen: view.view == layout) { change { $0.view = layout } }
                    }
                } header: { SectionTitle(text: "Layout") }
                if state.saved.count > 1 {
                    Section {
                        Button(role: .destructive) {
                            name = ""
                            delete()
                        } label: {
                            KoreRow(glyph: "Trash", title: "Delete the “\(view.name)” view", tint: Tokens.destructive, glyphTint: Tokens.destructive)
                                .padding(.horizontal, Tokens.rowPadding)
                        }
                        .buttonStyle(KorePressStyle())
                        .sheetRow()
                        .accessibilityIdentifier("view-delete")
                    }
                }
            }
        }
        .koreList()
        .navigationTitle(view?.name ?? "View")
    }
}

/// A field's filters, with the values the type's notes hold.
private struct TypeViewFieldPage: View {
    let type: NoteType
    let property: SchemaProperty
    let filters: [ViewFilter]
    let change: ((inout SavedView) -> Void) -> Void
    @Environment(VaultStore.self) private var store
    @State private var values: [String] = []

    var body: some View {
        TypeFieldFilterPage(property: property, values: values, filters: filters, change: change)
            .task {
                let rows = await store.rows(of: type, in: .allNotes)
                values = TypeLens.inventory(rows, property)
            }
    }
}
