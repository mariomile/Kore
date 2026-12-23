import SwiftUI

/// The Pinned shelf (sidebar-pinned.tsx): the pinned folders and types, then
/// the pinned notes, each group in its own order, changed by a drag. The
/// order is the vault's: `.kore.json` for places, `pinned:` for notes.
struct PinnedShelf: View {
    let pins: [VaultPin]
    let notes: [NoteSummary]
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var placeOrder = Reorder<String>(.vertical, space: "sidebar.pinned.places")
    @State private var noteOrder = Reorder<String>(.vertical, space: "sidebar.pinned.notes")

    var body: some View {
        Shelf(title: "Pinned") {
            if !pins.isEmpty {
                rows(pins, in: placeOrder, move: store.movePin) { pin in
                    let route: MacRoute = pin.kind == .folder ? .folder(pin.target) : .type(pin.target)
                    let type = pin.kind == .type ? store.type(pin.target) : nil
                    SidebarRow(icon: pin.kind == .folder ? "Folder" : type?.symbol ?? "Layers", glyph: type?.glyph,
                               label: pin.label ?? type?.name ?? (pin.target as NSString).lastPathComponent,
                               active: session.route == route) { session.open(route) }
                        .routeMenu(route) { store.unpin(pin.id) }
                }
            }
            if !notes.isEmpty {
                rows(notes, in: noteOrder) {
                    FileActions.movePinned($0, onto: $1, store: store, session: session)
                } row: { note in
                    let day = store.daily.date(of: note.path)
                    let route = day.map(MacRoute.on) ?? .note(note.path)
                    SidebarRow(icon: day == nil ? "Note" : "Sun", label: day.map { DatePrefs.dayLabel($0) } ?? note.displayTitle,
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
