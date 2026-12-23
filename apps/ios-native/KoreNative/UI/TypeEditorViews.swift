import SwiftUI

/// Views in a type's settings: the type's own views in tab order (a tap
/// opens one, a hold drags it into place), then one pill per layout it has
/// no view of. All in the draft until Save.
struct TypeViewsSection: View {
    @Binding var draft: TypeDefinition
    @Binding var edit: TypeViewsEdit
    let open: (SavedView.ID) -> Void

    var body: some View {
        let views = edit.views(in: draft)
        Section {
            ForEach(views) { view in
                Button { open(view.id) } label: {
                    KoreRow(glyph: view.view.icon, title: view.name, subtitle: edit.detail(of: view, in: draft), accessory: .chevron, glyphTint: Tokens.textMuted)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color(token: Tokens.surface))
                .listRowSeparator(.hidden)
                .listRowInsets(.koreRow)
                .accessibilityIdentifier("type-view-\(view.name)")
            }
            .onMove(perform: views.count > 1 ? { edit.move(fromOffsets: $0, toOffset: $1, in: &draft) } : nil)
            if let removed = edit.removed {
                HStack(spacing: Tokens.space2) {
                    Text("Removed \(removed.view.name)")
                        .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                    KoreTextButton(title: "Undo") {
                        Haptics.selection()
                        withAnimation(.koreSnappy) { edit.undoRemove(in: &draft) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("type-view-undo")
                    Spacer(minLength: 0)
                }
                .listRowBackground(Color(token: Tokens.surface))
                .listRowSeparator(.hidden)
                .listRowInsets(.koreRow)
            }
        } header: { SectionLabel(text: "Views", count: views.count) } footer: {
            if views.count > 1 {
                Text("Hold a view to drag it into place.").font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
            }
        }
        Section {
            FlowLayout(spacing: Tokens.space2) {
                ForEach(edit.missing(in: draft), id: \.self) { layout in
                    KorePill(title: layout.label, icon: "Plus") { add(layout) }
                        .accessibilityLabel("Add \(layout.label)")
                        .accessibilityIdentifier("type-view-add-\(layout.rawValue)")
                }
                Menu {
                    ForEach(edit.present(in: draft), id: \.self) { layout in
                        Button { add(layout) } label: { Label(layout.label, image: layout.icon) }
                    }
                } label: {
                    KorePillLabel(title: "Another", icon: "Plus", menu: true)
                }
                .accessibilityLabel("Add another view")
                .accessibilityIdentifier("type-view-another")
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
        } header: { SectionTitle(text: "Add a view") }
    }

    private func add(_ layout: SavedView.Layout) {
        Haptics.selection()
        withAnimation(.koreSnappy) { _ = edit.add(layout, to: &draft) }
    }
}

/// One view of a type's settings: its name, its layout, and Delete while
/// others remain.
struct TypeDraftViewPage: View {
    @Binding var draft: TypeDefinition
    @Binding var edit: TypeViewsEdit
    let id: SavedView.ID
    let delete: () -> Void
    @State private var name = ""
    /// The name an emptied field goes back to.
    @State private var kept = ""
    @FocusState private var naming: Bool

    private var view: SavedView? { edit.views(in: draft).first { $0.id == id } }

    var body: some View {
        List {
            if let view {
                Section {
                    TextField("View name", text: $name)
                        .font(.kore(.row))
                        .focused($naming)
                        .submitLabel(.done)
                        .frame(minHeight: KoreLayout.rowSingle)
                        .listRowBackground(Color(token: Tokens.surface))
                        .listRowSeparator(.hidden)
                        .listRowInsets(.koreRow)
                        .accessibilityIdentifier("type-view-name")
                } header: { SectionTitle(text: "Name") }
                Section {
                    ForEach(edit.choices(for: view), id: \.self) { layout in
                        ChoiceRow(label: layout.label, icon: layout.icon, chosen: view.view == layout) {
                            Haptics.selection()
                            edit.setLayout(id, layout, in: &draft)
                            showStoredName()
                        }
                    }
                } header: { SectionTitle(text: "Layout") } footer: {
                    Text(edit.detail(of: view, in: draft)).font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
                }
                if edit.views(in: draft).count > 1 {
                    Section {
                        Button(role: .destructive) {
                            Haptics.notify(.warning)
                            delete()
                        } label: {
                            KoreRow(glyph: "Trash", title: "Delete view", tint: Tokens.destructive, glyphTint: Tokens.destructive)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color(token: Tokens.surface))
                        .listRowSeparator(.hidden)
                        .listRowInsets(.koreRow)
                        .accessibilityIdentifier("type-view-delete")
                    }
                }
            }
        }
        .koreList()
        .navigationTitle(view?.name ?? "View")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { showStoredName() }
        .onChange(of: name) { _, typed in
            guard naming else { return }
            let empty = typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            edit.rename(id, to: empty ? kept : typed, in: &draft)
        }
        .onChange(of: naming) { _, on in if !on { showStoredName() } }
    }

    private func showStoredName() {
        name = view?.name ?? ""
        kept = name
    }
}
