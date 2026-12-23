import AppKit
import SwiftUI

/// The right-click menu every row that opens a page carries (Tauri's row
/// menus): open it in a new tab, and for a note or folder, show it in the
/// Finder or copy its path.
struct RouteMenu: ViewModifier {
    let route: MacRoute
    /// On a row of the Pinned shelf: takes it off.
    var unpin: (() -> Void)?
    @Environment(MacSession.self) private var session

    func body(content: Content) -> some View {
        content.contextMenu {
            RouteOpenItems(route: route)
            if case .type(let key) = route {
                Button("Edit Type…") { session.editingType = EditingType(tag: key) }
            }
            if let unpin { Button("Unpin", action: unpin) }
            RouteFileItems(route: route)
        }
    }
}

extension View {
    func routeMenu(_ route: MacRoute, unpin: (() -> Void)? = nil) -> some View { modifier(RouteMenu(route: route, unpin: unpin)) }
}

/// The two ways to open a page beside the one in front.
struct RouteOpenItems: View {
    let route: MacRoute
    @Environment(MacSession.self) private var session

    var body: some View {
        Button("Open in New Tab") { session.newTab(route) }
        Button("Open to the Right") { session.openToTheRight(route) }
    }
}

/// Reveal in Finder and Copy Path, for the routes backed by a file or folder.
struct RouteFileItems: View {
    let route: MacRoute
    @Environment(MacSession.self) private var session

    var body: some View {
        if let url {
            Divider()
            ShareLink(item: url) { Text("Share…") }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button(copyTitle) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.path, forType: .string)
            }
        }
    }

    /// Tauri's words: "Copy note path", "Copy folder path".
    private var copyTitle: String {
        switch route {
        case .folder: "Copy folder path"
        case .note, .today, .day: "Copy note path"
        default: "Copy path"
        }
    }

    private var url: URL? {
        guard let root = session.store?.vault.root else { return nil }
        switch route {
        case .note(let path), .canvas(let path), .file(let path), .base(let path, _): return root.appendingPathComponent(path)
        // A day not written yet has no file to show.
        case .today, .day: return session.notePath(of: route).map(root.appendingPathComponent).flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        case .folder(let folder): return root.appendingPathComponent(folder, isDirectory: true)
        default: return nil
        }
    }
}
