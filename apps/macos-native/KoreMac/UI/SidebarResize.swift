import AppKit
import SwiftUI

/// The edge between the sidebar and the page, open or closed: drag to resize
/// it, past its narrowest to close it, out of the strip to open it (a sidebar
/// over the page stays, pulled by its own);
/// double-click for the default width, or to open the strip. The page always keeps 360 pt
/// (EDITOR_MIN_WIDTH_PX).
struct SidebarResizeHandle: View {
    /// Where the column ends now, open or closed.
    let edge: CGFloat
    @Environment(MacSession.self) private var session
    @State private var drag: SidebarDrag?
    /// Falls back to false when the gesture ends, a cancelled one included.
    @GestureState private var dragging = false

    var body: some View {
        Color.clear
            .frame(width: MacTokens.space2)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .updating($dragging) { _, dragging, _ in dragging = true }
                    .onChanged { follow($0.translation.width) }
            )
            .onChange(of: dragging) {
                guard !dragging else { return }
                drag = nil
                session.keepSidebarWidth()
            }
            .onTapGesture(count: 2) {
                MacAppearance.knock(.alignment)
                if session.showsSidebar {
                    withAnimation(MacTokens.smooth) { session.pullSidebar(to: MacTokens.sidebarWidth) }
                    session.keepSidebarWidth()
                } else {
                    session.showsSidebar = true
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Resize sidebar")
            .accessibilityIdentifier("sidebar.resize")
            .offset(x: edge - MacTokens.space1)
    }

    private func follow(_ travel: CGFloat) {
        let window = NSApp.keyWindow?.frame.width ?? 1280
        var now = drag ?? SidebarDrag(start: edge, open: session.sidebarInSight, room: window - 360 - 2 * MacTokens.space2)
        let width = now.width(after: travel)
        drag = now
        if now.open != session.showsSidebar { MacAppearance.knock(.alignment) }
        if let width {
            session.pullSidebar(to: width)
        } else if session.showsSidebar {
            session.showsSidebar = false
        }
    }
}
