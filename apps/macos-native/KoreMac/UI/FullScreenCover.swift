import AppKit

/// Keeps full screen smooth on a 120 Hz screen (macOS 27).
///
/// A window alone on a ProMotion screen can be shown by a shorter way, without
/// the window server putting it together with others. Scrolled with the
/// trackpad there, a note reached the screen about twice a second while Kore
/// drew every frame; at 60 Hz, or with any other window over it, it did not
/// happen. So each window in full screen gets a neighbour over it: two points
/// wide, all but clear, there for nobody but the window server.
@MainActor
final class FullScreenCover {
    static let shared = FullScreenCover()

    private var covers: [ObjectIdentifier: NSPanel] = [:]
    private var watchers: [NSObjectProtocol] = []

    /// Follows every window of the app in and out of full screen.
    func start() {
        guard watchers.isEmpty else { return }
        let center = NotificationCenter.default
        for (name, covers) in [(NSWindow.didEnterFullScreenNotification, true), (NSWindow.willExitFullScreenNotification, false), (NSWindow.willCloseNotification, false)] {
            watchers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let window = note.object as? NSWindow else { return }
                MainActor.assumeIsolated { covers ? self?.cover(window) : self?.uncover(window) }
            })
        }
    }

    private func cover(_ window: NSWindow) {
        uncover(window)
        let panel = Self.panel(over: window.frame)
        window.addChildWindow(panel, ordered: .above)
        covers[ObjectIdentifier(window)] = panel
    }

    private func uncover(_ window: NSWindow) {
        guard let panel = covers.removeValue(forKey: ObjectIdentifier(window)) else { return }
        window.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    private static func panel(over frame: NSRect) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: frame.midX, y: frame.midY, width: 2, height: 2),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.setAccessibilityElement(false)
        panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        // Not wholly clear: the window server may leave out a window with nothing in it.
        panel.backgroundColor = NSColor.gray.withAlphaComponent(0.02)
        return panel
    }
}
