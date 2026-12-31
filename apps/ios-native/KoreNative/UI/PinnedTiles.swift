import SwiftUI

/// Pinned on the home: the folders, types and live pages from `.kore.json`,
/// then the pinned notes, as tiles. In Edit a tile has an x, the places are
/// dragged by holding them anywhere, and one more tile adds a place.
struct PinnedTiles: View {
    /// The vault holds no note yet: nothing to edit.
    let bare: Bool
    let open: (VaultPin) -> Void
    let openNote: (NoteSummary) -> Void
    let removeType: (NoteType) -> Void
    @Environment(VaultStore.self) private var store
    @State private var editing = false
    @State private var adding = false

    var body: some View {
        let notes = store.pinned, pins = store.shownPins
        let empty = pins.isEmpty && notes.isEmpty
        HomeHeading("Pinned") {
            if !empty, !bare {
                EditTilesButton(editing: $editing)
            }
        }
        if empty {
            Text("Keep the folders and types you open most here.")
                .font(.kore(.secondary))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .padding(.horizontal, Tokens.screenMargin + Tokens.space1)
                .padding(.bottom, Tokens.space3)
        }
        TilePairs {
            ForEach(pins) { pin in
                slot(tile(pin), id: pin.id, name: name(pin), open: { open(pin) }, unpin: { store.unpin(pin.id) }) {
                    PinMenuButton(pinned: true) { store.unpin(pin.id) }
                    if pin.kind == .type, let type = store.type(pin.target) { RemoveTypeButton { removeType(type) } }
                }
                .onDrop(of: [.text], delegate: TileDrop(target: pin.id, move: store.movePin))
            }
            ForEach(notes) { note in
                let shown = store.pinnedRow(note)
                let unpin = { _ = Task { await store.setPinned(false, note: note) } }
                slot(PlaceTile(icon: shown.icon, title: shown.title, subtitle: note.modified.koreShort, note: note), id: nil, name: shown.title, open: { openNote(note) }, unpin: unpin) {
                    PinMenuButton(pinned: true, toggle: unpin)
                }
            }
            if editing || empty {
                Button { adding = true } label: { PlaceTile(icon: "Plus", title: "Add folder or type") }
                    .buttonStyle(PressScaleStyle())
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, Tokens.screenMargin)
        .onChange(of: empty) { _, now in if now { editing = false } }
        .sheet(isPresented: $adding) { PinPickerSheet().environment(store) }
    }

    /// A tile that opens its place, or in Edit one to take away and, with an
    /// `id`, to drag.
    @ViewBuilder private func slot(_ tile: PlaceTile, id: String?, name: String, open: @escaping () -> Void, unpin: @escaping () -> Void,
                                   @ViewBuilder menu: () -> some View) -> some View {
        if editing {
            tile
                .modifier(DragsTile(id: id))
                .overlay(alignment: .topTrailing) {
                    Button {
                        Haptics.selection()
                        withAnimation(.koreSnappy, unpin)
                    } label: { UnpinMark() }
                        .buttonStyle(PressScaleStyle())
                        .accessibilityLabel("Unpin \(name)")
                        // The mark stands on the tile's corner, its target around it.
                        .offset(x: UnpinMark.reach, y: -UnpinMark.reach)
                }
                .transition(.identity)
        } else {
            Button(action: open) { tile }
                .buttonStyle(PressScaleStyle())
                .contextMenu(menuItems: menu)
                .transition(.identity)
        }
    }

    private func tile(_ pin: VaultPin) -> PlaceTile {
        switch pin.kind {
        case .folder:
            PlaceTile(icon: store.folderIcon(pin.target), glyph: store.type(homedIn: pin.target)?.glyph, title: name(pin), subtitle: noteCountLabel(store.noteCount(in: pin.target)))
        case .page:
            PlaceTile(icon: store.pages.pinned(pin.target).symbol, title: name(pin), subtitle: "Live page")
        case .type:
            PlaceTile(icon: store.type(pin.target)?.symbol ?? "Sym-widget", glyph: store.type(pin.target)?.glyph, title: name(pin), subtitle: noteCountLabel(store.noteCount(ofType: pin.target)))
        }
    }

    private func name(_ pin: VaultPin) -> String {
        switch pin.kind {
        case .folder: pin.label ?? store.folderLabel(pin.target)
        case .type: pin.label ?? store.type(pin.target)?.name ?? pin.target
        case .page: pin.label ?? store.pages.pinned(pin.target).name
        }
    }
}

/// Edit, or Done, at the end of a section whose tiles can be moved.
struct EditTilesButton: View {
    @Binding var editing: Bool

    var body: some View {
        Button {
            Haptics.selection()
            withAnimation(.koreSnappy) { editing.toggle() }
        } label: {
            Text(editing ? "Done" : "Edit")
                .font(.kore(.secondary, .medium))
                .foregroundStyle(Color(token: Tokens.text))
                .frame(minWidth: KoreLayout.target, minHeight: KoreLayout.target, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }
}

/// The round x on a pinned tile's corner in Edit.
private struct UnpinMark: View {
    private static let disc: CGFloat = 22
    /// How far its target reaches past the tile, the disc's centre a little inside the corner.
    static let reach: CGFloat = 14

    var body: some View {
        KoreIcon(name: "Close", size: 12)
            .foregroundStyle(Color(token: Tokens.surfaceApp))
            .frame(width: Self.disc, height: Self.disc)
            .background(Circle().fill(Color(token: Tokens.text)))
            .frame(width: KoreLayout.target, height: KoreLayout.target)
            .contentShape(Circle())
    }
}

/// The whole tile is its own handle; a pinned note, without an `id`, stays put.
struct DragsTile: ViewModifier {
    let id: String?

    func body(content: Content) -> some View {
        if let id {
            content
                .contentShape(.dragPreview, PlaceTile.shape)
                .onDrag { TileItem.make(id) }
        } else {
            content
        }
    }
}

/// What a tile's drag carries. The item itself says which tile it is: kept
/// beside the drag, a tile let go outside the others would still be there
/// when something else is dragged over them.
private enum TileItem {
    private static let mark = "app.kore.tile"

    static func make(_ id: String) -> NSItemProvider {
        let item = NSItemProvider(object: id as NSString)
        item.registerDataRepresentation(forTypeIdentifier: mark, visibility: .ownProcess) { done in
            done(Data(), nil)
            return nil
        }
        item.suggestedName = id
        return item
    }

    static func id(in info: DropInfo) -> String? {
        info.itemProviders(for: [.text]).first { $0.registeredTypeIdentifiers.contains(mark) }?.suggestedName
    }
}

/// A tile dragged over another of its section takes that tile's place.
struct TileDrop: DropDelegate {
    let target: String
    let move: (String, String) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging = TileItem.id(in: info), dragging != target else { return }
        Haptics.selection()
        withAnimation(.koreSnappy) { move(dragging, target) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool { true }
}
