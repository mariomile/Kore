import SwiftUI

/// The right-click menu every row that opens a page carries (Tauri's row
/// menus): open it beside the one in front, and for a page kept in a file or
/// a folder, send it, show it in the Finder or copy its path.
struct RouteMenu: ViewModifier {
    let route: MacRoute
    /// On a row of the Pinned shelf: takes it off.
    var unpin: (() -> Void)?
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    func body(content: Content) -> some View {
        content.contextMenu { MenuItems(items: actions) }
    }

    private var actions: [MenuAction] {
        var own: [MenuAction] = [], remove: [MenuAction] = []
        if case .type(let key) = route {
            own.append(.button("Edit type…", icon: "Pencil") { session.editingType = EditingType(tag: key) })
            if let type = store.type(key) {
                remove.append(.button("Remove type…", icon: "Trash", destructive: true) { FileActions.removeType(type, store: store, session: session) })
            }
        }
        if let unpin { own.append(.button("Unpin", icon: "PinOff", unpin)) }
        return MenuAction.groups(MenuAction.open(route, in: session), own, MenuAction.file(of: route, in: session), remove)
    }
}

extension View {
    func routeMenu(_ route: MacRoute, unpin: (() -> Void)? = nil) -> some View { modifier(RouteMenu(route: route, unpin: unpin)) }
}
