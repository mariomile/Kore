import SwiftUI

/// Views in a type's settings: the type's own views in tab order, each with
/// its name to type over, its layout, and arrows and a bin under the
/// pointer; then one pill per layout it has no view of. All in the draft
/// until Save.
struct TypeEditorViews: View {
    @Binding var draft: TypeDefinition
    @Binding var edit: TypeViewsEdit

    var body: some View {
        let views = edit.views(in: draft)
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            SectionHeading(title: "Views", count: views.count)
            SettingGroup {
                ForEach(Array(views.enumerated()), id: \.element.id) { index, view in
                    TypeEditorViewRow(view: view, detail: edit.detail(of: view, in: draft), choices: edit.choices(for: view),
                                      place: index, count: views.count,
                                      rename: { edit.rename(view.id, to: $0, in: &draft) },
                                      setLayout: { edit.setLayout(view.id, $0, in: &draft) },
                                      move: { edit.move(view.id, by: $0, in: &draft) },
                                      remove: { edit.remove(view.id, from: &draft) })
                }
                if let removed = edit.removed {
                    RemovedRow(name: removed.view.name) { edit.undoRemove(in: &draft) }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("type-view-removed")
                }
            }
            Text("Add a view").font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
                .padding(.top, MacTokens.space1)
            ChipFlow(spacing: MacTokens.space2) {
                ForEach(edit.missing(in: draft), id: \.self) { layout in
                    Button { add(layout) } label: { PillLabel(title: layout.label, icon: "Plus", chevron: false) }
                        .buttonStyle(.korePlain).fixedSize()
                        .accessibilityLabel("Add \(layout.label)")
                        .accessibilityIdentifier("type-view-add-\(layout.rawValue)")
                }
                Menu {
                    ForEach(edit.present(in: draft), id: \.self) { layout in
                        Button { add(layout) } label: { Label(layout.label, image: layout.icon).menuIcon() }
                    }
                } label: { PillLabel(title: "Another", icon: "Plus") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityIdentifier("type-view-another")
            }
        }
    }

    private func add(_ layout: SavedView.Layout) {
        withAnimation(MacTokens.snappy) { _ = edit.add(layout, to: &draft) }
    }
}

private struct TypeEditorViewRow: View {
    let view: SavedView
    let detail: String
    let choices: [SavedView.Layout]
    let place: Int
    let count: Int
    let rename: (String) -> Void
    let setLayout: (SavedView.Layout) -> Void
    let move: (Int) -> Void
    let remove: () -> Void
    @State private var hovering = false
    @State private var name = ""
    /// The name an emptied field goes back to.
    @State private var kept = ""
    @FocusState private var naming: Bool
    /// The keyboard is on the arrows or the bin, which show then too.
    @FocusState private var acting: Bool

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            KoreIcon(name: view.view.icon, size: 16).foregroundStyle(MacTokens.textMuted).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                TextField("", text: $name, prompt: Text("View name").foregroundStyle(MacTokens.textMuted))
                    .textFieldStyle(.plain)
                    .font(MacTokens.row)
                    .foregroundStyle(MacTokens.text)
                    .focused($naming)
                    .onSubmit { naming = false }
                    .accessibilityLabel("View name")
                    .accessibilityIdentifier("type-view-name-\(place)")
                Text(detail).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            }
            Spacer(minLength: MacTokens.space3)
            if count > 1 {
                HStack(spacing: 0) {
                    SettingIconButton("ArrowUp", "Move up") { move(-1) }.disabled(place == 0)
                    SettingIconButton("ArrowDown", "Move down") { move(1) }.disabled(place == count - 1)
                    SettingIconButton("Trash", "Remove view", action: remove)
                }
                .focused($acting)
                // Not 0, which takes them away from VoiceOver too.
                .opacity(hovering || naming || acting ? 1 : 0.001)
            }
            Menu {
                ForEach(choices, id: \.self) { layout in
                    Toggle(isOn: Binding(get: { view.view == layout }, set: { _ in setLayout(layout) })) {
                        Label(layout.label, image: layout.icon).menuIcon()
                    }
                }
            } label: { PillLabel(title: view.view.label) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityIdentifier("type-view-layout-\(place)")
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(minHeight: 48)
        .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
        .onPointer { hovering = $0 }
        .onAppear { showStoredName() }
        .onChange(of: view.name) { if !naming { showStoredName() } }
        .onChange(of: name) { _, typed in
            guard naming else { return }
            rename(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kept : typed)
        }
        .onChange(of: naming) { showStoredName() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("type-view-row-\(place)")
    }

    private func showStoredName() {
        name = view.name
        kept = view.name
    }
}
