import AppKit
import SwiftUI

/// The saved views as pills (collection-view-tabs.tsx): the one on screen
/// tinted, `+` adds a layout. A drag puts them in another order: the first is
/// the one the type opens on. A double click names one.
struct ViewTabs: View {
    let state: TypeViewState
    let type: NoteType
    /// A base's views are its file's: Kore neither names nor orders them.
    let isBase: Bool
    /// Does what shows another view, its titles travelling to their new place.
    let turn: (@escaping () -> Void) -> Void
    /// The view whose name is being typed.
    @Binding var renaming: String?
    @Environment(MacSession.self) private var session
    @State private var reorder = Reorder<String>(.horizontal, space: "type.views")

    var body: some View {
        HStack(spacing: 2) {
            // More views than room: they scroll under a soft edge, the + stays put.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(state.views) { view in tab(view) }
                }
                .coordinateSpace(.named(reorder.space))
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollEdgeEffectStyle(.soft, for: .horizontal)
            .fixedSize(horizontal: false, vertical: true)
            Menu {
                Section("Add a view") {
                    ForEach(CollectionPage.layouts) { layout in
                        Button { add(layout) } label: { Label(layout.label, image: layout.icon).menuIcon() }
                            .disabled(!CollectionPage.fits(layout, type.properties))
                    }
                }
            } label: {
                KoreIcon(name: "Plus", size: 14, spoken: "Add a view").foregroundStyle(MacTokens.textMuted)
                    .frame(width: 28, height: 28)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .iconHelp("Add a view")
            .accessibilityIdentifier("type.addView")
        }
    }

    @ViewBuilder private func tab(_ view: SavedView) -> some View {
        let pill = ViewTab(view: view, selected: view.id == state.current.id, isNaming: renaming == view.id && !isBase,
                           select: { if view.id != state.current.id { turn { state.show(view.id) } } },
                           rename: { if !isBase, view.id != SavedView.liveID { renaming = view.id } },
                           named: { name in
                               // Given up or already named: the field still ends its editing as it goes.
                               guard renaming == view.id else { return }
                               renaming = nil
                               if let name { state.save(in: session) { try state.rename(view.id, to: name) } }
                           })
        if isBase || view.id == SavedView.liveID {
            pill
        } else {
            let order = state.saved.map(\.id)
            pill
                .reorderSlot(view.id, in: reorder)
                .reorderHandle(view.id, in: reorder, among: order) { target in
                    if let place = order.firstIndex(of: target) { move(view, to: place) }
                }
                .contextMenu { MenuItems(items: actions(view, among: order)) }
        }
    }

    private func actions(_ view: SavedView, among order: [String]) -> [MenuAction] {
        let place = order.firstIndex(of: view.id) ?? 0
        var moves: [MenuAction] = []
        if place > 0 { moves.append(.button("Move left", icon: "ArrowLeft") { move(view, to: place - 1) }) }
        if place < order.count - 1 { moves.append(.button("Move right", icon: "ArrowRight") { move(view, to: place + 1) }) }
        return MenuAction.groups(
            [.button("Rename view", icon: "Pencil") { renaming = view.id }], moves,
            order.count > 1 ? [.button("Delete the “\(view.name)” view", icon: "Trash", destructive: true) { state.delete(view, in: session) }] : [])
    }

    private func add(_ layout: SavedView.Layout) {
        turn {
            state.save(in: session) {
                let view = try state.add(layout)
                if !isBase { renaming = view.id }
            }
        }
    }

    private func move(_ view: SavedView, to place: Int) {
        guard let from = state.saved.firstIndex(where: { $0.id == view.id }) else { return }
        let first = state.saved.first?.id
        state.save(in: session) {
            try state.move(view.id, to: place)
            guard let opening = state.saved.first, opening.id != first else { return }
            session.notify("\(type.name) now opens on “\(opening.name)”") { [state, session] in
                state.save(in: session) { try state.move(view.id, to: from) }
            }
        }
    }
}

extension TypeViewState {
    /// Does `work` on the views, and says so when it could not be saved.
    func save(in session: MacSession?, _ work: () throws -> Void) {
        do { try work() } catch { session?.notify("Couldn’t save the view", failed: true) }
    }

    /// Changes the view on screen.
    func change(in session: MacSession?, _ edit: (inout SavedView) -> Void) { save(in: session) { try change(edit) } }

    /// Hides these fields in the view on screen.
    func setHidden(_ keys: [String], in session: MacSession?) { save(in: session) { try setHidden(keys) } }

    /// Deletes a view, with a way back.
    func delete(_ view: SavedView, in session: MacSession) {
        save(in: session) {
            guard let gone = try delete(view.id) else { return }
            session.notify("Deleted \(view.name)") { [weak self, session] in
                self?.save(in: session) { try self?.restore(gone.view, at: gone.place) }
            }
        }
    }
}

private struct ViewTab: View {
    let view: SavedView
    let selected: Bool
    let isNaming: Bool
    let select: () -> Void
    let rename: () -> Void
    /// The name typed, nil when it was given up.
    let named: (String?) -> Void
    @State private var hovering = false
    @State private var draft = ""

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            KoreIcon(name: view.view == .list ? SavedView.Layout.table.icon : view.view.icon, size: 14)
            if isNaming { field } else { Text(view.name).font(MacTokens.control).lineLimit(1).fixedSize() }
        }
        .foregroundStyle(selected ? MacTokens.text : MacTokens.textSecondary)
        .padding(.horizontal, MacTokens.space2)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
            .fill(selected ? MacTokens.surfaceHover : hovering ? MacTokens.surfaceHover.opacity(0.6) : .clear))
        .contentShape(Rectangle())
        // Side by side: a click that waited to see whether a second one comes would be late every time.
        .onTapGesture(perform: select)
        .simultaneousGesture(TapGesture(count: 2).onEnded(rename))
        .onPointer { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("type.view.\(view.id)")
    }

    /// As wide as the words typed.
    private var field: some View {
        Text(draft.isEmpty ? view.name : draft).font(MacTokens.control).lineLimit(1).fixedSize().opacity(0)
            .padding(.trailing, MacTokens.space2)
            .overlay {
                KeyField(text: $draft, placeholder: view.name, size: MacTokens.textXs, weight: .regular, accessibilityLabel: "View name",
                         submit: { named(draft) }, cancel: { named(nil) }, leave: { named(draft) }, id: "type.view.name")
            }
            .onAppear { draft = view.name }
    }
}
