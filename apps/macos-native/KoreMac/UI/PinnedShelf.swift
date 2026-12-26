import SwiftUI

/// The Pinned shelf (sidebar-pinned.tsx): the pinned folders and types, then
/// the live pages, then the pinned notes, each group in its own order, changed
/// by a drag. The order is the vault's: `.kore.json` for places and pages,
/// `pinned:` for notes.
struct PinnedShelf: View {
    let pins: [VaultPin]
    let notes: [NoteSummary]
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var placeOrder = Reorder<String>(.vertical, space: "sidebar.pinned.places")
    @State private var pageOrder = Reorder<String>(.vertical, space: "sidebar.pinned.pages")
    @State private var noteOrder = Reorder<String>(.vertical, space: "sidebar.pinned.notes")

    private var places: [VaultPin] { pins.filter { $0.kind != .page } }
    private var pages: [VaultPin] { pins.filter { $0.kind == .page } }

    var body: some View {
        Shelf(title: "Pinned") {
            if !places.isEmpty {
                rows(places, in: placeOrder, move: store.movePin) { pin in
                    let route: MacRoute = pin.kind == .folder ? .folder(pin.target) : .type(pin.target)
                    let type = pin.kind == .type ? store.type(pin.target) : nil
                    SidebarRow(icon: pin.kind == .folder ? "Folder" : type?.symbol ?? "Layers", glyph: type?.glyph,
                               label: pin.label ?? type?.name ?? (pin.target as NSString).lastPathComponent,
                               active: session.route == route) { session.open(route) }
                        .routeMenu(route) { store.unpin(pin.id) }
                }
            }
            if !pages.isEmpty {
                rows(pages, in: pageOrder, move: store.movePin) { pin in
                    let route = MacRoute.file(pin.target), page = store.pages.pinned(pin.target)
                    SidebarRow(icon: page.symbol, label: page.name, active: session.route == route) { session.open(route) }
                        .routeMenu(route) { store.unpin(pin.id) }
                }
            }
            if !notes.isEmpty {
                rows(notes, in: noteOrder) {
                    FileActions.movePinned($0, onto: $1, store: store, session: session)
                } row: { note in
                    let shown = store.pinnedRow(note)
                    let route = shown.day.map(MacRoute.on) ?? .note(note.path)
                    SidebarRow(icon: shown.icon, label: shown.title,
                               active: session.notePath(of: session.route) == note.path, notePath: note.path) { session.open(route) }
                        .routeMenu(route) { FileActions.unpin(note.path, store: store, session: session) }
                        .accessibilityIdentifier("sidebar.pinned.\(note.title)")
                }
            }
        }
    }

    /// One group of rows that a drag puts in order.
    private func rows<Item: Identifiable<String>, Row: View>(_ items: [Item], in reorder: Reorder<String>, move: @escaping (String, String) -> Void,
                                                  @ViewBuilder row: @escaping (Item) -> Row) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(items) { item in
                row(item)
                    .reorderHandle(item.id, in: reorder, among: items.map(\.id)) { move(item.id, $0) }
                    .reorderSlot(item.id, in: reorder)
            }
        }
        .coordinateSpace(.named(reorder.space))
    }
}
