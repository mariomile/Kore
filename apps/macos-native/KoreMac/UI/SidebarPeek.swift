import AppKit
import SwiftUI

/// The closed sidebar, over the page for a moment: the pointer rests on the
/// window's edge and it slides out, the page under it holds still, and it goes
/// back once the pointer has left it, on Escape, on a click in the page or
/// when a row in it opened something. ⌘\ or a pull on its edge keeps it open.
@MainActor @Observable
final class SidebarPeek {
    private(set) var isShown = false

    /// The pointer rests this long on the edge before the sidebar comes: one
    /// on its way to a button, or out of the window, brings nothing.
    static let dwell = Duration.milliseconds(150)
    /// The pointer has been away this long before the sidebar goes.
    static let grace = Duration.milliseconds(300)
    private static let looks = 3

    /// The sidebar is open, or something lies over the window.
    @ObservationIgnored var isBarred: () -> Bool = { false }
    /// How wide the sidebar is.
    @ObservationIgnored var width: () -> CGFloat = { 0 }
    /// Whether the pointer is on the sidebar.
    @ObservationIgnored lazy var holdsPointer: () -> Bool = { [weak self] in self?.isPointerInside() ?? false }
    /// Whether something begun in the sidebar is still going on.
    @ObservationIgnored lazy var isBusy: () -> Bool = { [weak self] in self?.isInUse() ?? false }

    @ObservationIgnored private var coming: Task<Void, Never>?
    @ObservationIgnored private var going: Task<Void, Never>?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private weak var window: NSWindow?

    /// The pointer came to the window's edge, or left it.
    func pointer(onEdge: Bool) {
        coming?.cancel()
        coming = nil
        guard onEdge, !isShown, NSEvent.pressedMouseButtons == 0 else { return }
        coming = Task { [weak self] in
            try? await Task.sleep(for: Self.dwell)
            if !Task.isCancelled, NSEvent.pressedMouseButtons == 0 { self?.show() }
        }
    }

    func show() {
        guard !isShown, !isBarred() else { return }
        window = NSApp.window(withWindowNumber: NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0))
        isShown = true
        ActionSignpost.begin("sidebarFloat")
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.takes(event) ?? false } ? nil : event
        }
        // Where the pointer is, not what AppKit said last: a drag or a menu
        // out of the sidebar swallows the word that it left.
        going = Task { [weak self] in
            var away = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.grace / Self.looks)
                guard let self, !Task.isCancelled else { return }
                away = self.holdsPointer() || self.isBusy() ? 0 : away + 1
                if away == Self.looks { return self.hide() }
            }
        }
    }

    func hide() {
        coming?.cancel()
        going?.cancel()
        (coming, going) = (nil, nil)
        guard isShown else { return }
        isShown = false
        ActionSignpost.begin("sidebarSink")
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }

    /// Whether the event ends here: the Escape that puts the sidebar away.
    private func takes(_ event: NSEvent) -> Bool {
        if event.type == .keyDown {
            guard event.keyCode == 53, !isBusy() else { return false }
            hide()
            return true
        }
        if !holdsPointer(), !Self.hasPopover { hide() }
        return false
    }

    // MARK: The pointer

    /// Past the edge by a hand's slip still counts: it is where the edge is pulled.
    private func isPointerInside() -> Bool {
        guard let window, window.isVisible else { return false }
        let place = window.convertPoint(fromScreen: NSEvent.mouseLocation), frame = window.contentView?.bounds ?? .zero
        return place.x >= 0 && place.x <= width() + MacTokens.space2 && place.y >= 0 && place.y <= frame.height - MacTokens.titleBar
    }

    private static var hasPopover: Bool { NSApp.windows.contains { $0.isVisible && $0.className.contains("Popover") } }

    /// A drag out of it, a menu or picker of its own, or a name being typed in it.
    private func isInUse() -> Bool {
        if NSEvent.pressedMouseButtons != 0 || Self.hasPopover || RunLoop.main.currentMode == .eventTracking { return true }
        guard let field = window?.firstResponder as? NSTextView, field.isFieldEditor else { return false }
        return field.convert(field.bounds, to: nil).maxX <= width()
    }
}

/// The sidebar's ground while it stands over the page: a card of its own tone,
/// where the open sidebar lies on the window's.
struct SidebarFloor: View {
    @Environment(MacSession.self) private var session
    @AppStorage(MacLook.key) private var look = MacLook.standard

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
        let floats = session.sidebarPeek.isShown
        ZStack {
            // Out of sight, its shadow would still show at the window's edge.
            ZStack {
                shape.fill(MacTokens.surfaceApp).shadow(color: .black.opacity(0.18), radius: 14, y: 5)
                if look.isGlass { shape.fill(.black).blendMode(.destinationOut) }
            }
            .compositingGroup()
            .opacity(floats ? 1 : 0)
            if look.isGlass {
                Color.clear.koreGlass(shape, tint: MacTokens.surfaceApp.opacity(0.7), interactive: false)
            } else {
                shape.fill(MacTokens.surfaceApp)
            }
            shape.strokeBorder(MacTokens.border).opacity(floats ? 1 : 0)
        }
        // It is the room it stands in that tells an open sidebar from the page.
        .opacity(session.showsSidebar ? 0 : 1)
        .animation(MacTokens.glide, value: session.showsSidebar)
        .animation(MacTokens.fade, value: floats)
        .padding(.leading, MacTokens.space1)
        .padding(.bottom, MacTokens.space1)
        .allowsHitTesting(false)
    }
}

/// The parts of the closed sidebar's strip with no button in them: resting the
/// pointer there brings the sidebar out, and the buttons keep to their own.
struct SidebarEdge: View {
    @Environment(MacSession.self) private var session

    var body: some View {
        Color.clear.onPointer { session.sidebarPeek.pointer(onEdge: $0) }
    }
}

// MARK: The controls over the page

extension MacSession {
    /// The sidebar is in the window: open, or over the page for a moment.
    var sidebarInSight: Bool { showsSidebar || sidebarPeek.isShown }

    /// With the tabs in a closed sidebar the page keeps the title bar's line,
    /// and the lights, the toggle and the arrows stand on its corner.
    var controlsLieOnPage: Bool { tabsInSidebar && !showsSidebar }

    /// How far into the page they reach.
    var controlsOnPage: CGFloat {
        guard controlsLieOnPage else { return 0 }
        return TabStrip.lead + TabStrip.controls - sideColumn - MacLook.current.gutter
    }
}

extension View {
    /// The start of a page's top line gives way to the window's controls where
    /// they stand on it. `ofPane` is a split pane's own line, over its page's.
    func clearsWindowControls(ofPane: Bool = false) -> some View { modifier(ClearsWindowControls(ofPane: ofPane)) }

    /// What `clearsWindowControls` measures from.
    func measuresWindowControls() -> some View { coordinateSpace(.named(ClearsWindowControls.page)) }
}

private struct ClearsWindowControls: ViewModifier {
    static let page = "kore.page"
    let ofPane: Bool
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility
    @Environment(\.paneID) private var pane
    /// Where the line starts in its page.
    @State private var start: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(.leading, room)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.page)).minX } action: { start = $0 }
    }

    private var room: CGFloat {
        guard session.controlsLieOnPage, visibility.split == ofPane, isInCorner else { return 0 }
        return max(0, session.controlsOnPage + MacTokens.space3 - start)
    }

    /// Only the pane in the window's corner has them on it.
    private var isInCorner: Bool {
        guard visibility.split, let pane, let tab = session.tabs.first(where: { $0.pane(pane) != nil }) else { return true }
        return tab.zoomed == pane || tab.tree.neighbour(of: pane, toward: .left) == nil && tab.tree.neighbour(of: pane, toward: .top) == nil
    }
}
