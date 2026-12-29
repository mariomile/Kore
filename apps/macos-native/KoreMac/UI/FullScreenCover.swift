import AppKit

/// Keeps full screen smooth on a 120 Hz screen (seen on macOS 27.0.1).
///
/// A window alone in full screen on a ProMotion screen, scrolled with the
/// trackpad, reached the screen about twice a second while Kore drew every
/// frame; at 60 Hz, or with any other window over it, it did not happen. So
/// each of Kore's windows in full screen gets one over it: two points wide,
/// all but clear, there for nobody but the window server.
final class FullScreenCover: NSPanel {
    /// Kore's main and note windows have their cover from the moment they are
    /// in full screen until they leave it.
    @MainActor static func install() {
        let center = NotificationCenter.default
        let changes: [(Notification.Name, @MainActor (NSWindow) -> Void)] = [
            (NSWindow.didEnterFullScreenNotification, put(over:)),
            (NSWindow.didResizeNotification, keepOver),
            (NSWindow.willExitFullScreenNotification, remove(from:)),
            (NSWindow.willCloseNotification, remove(from:)),
        ]
        for (name, change) in changes {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                guard let window = note.object as? NSWindow else { return }
                MainActor.assumeIsolated { change(window) }
            }
        }
        // One macOS brought back in full screen before this.
        for window in NSApp.windows where window.styleMask.contains(.fullScreen) { put(over: window) }
    }

    @MainActor private static func put(over window: NSWindow) {
        guard let name = window.identifier?.rawValue, name.hasPrefix("main") || name.hasPrefix("note"), cover(of: window) == nil else { return }
        window.addChildWindow(FullScreenCover(over: window.frame), ordered: .above)
    }

    /// In full screen a window changes size with its screen.
    @MainActor private static func keepOver(_ window: NSWindow) {
        cover(of: window)?.setFrameOrigin(place(in: window.frame))
    }

    @MainActor private static func remove(from window: NSWindow) {
        guard let panel = cover(of: window) else { return }
        window.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    @MainActor private static func cover(of window: NSWindow) -> FullScreenCover? {
        window.childWindows?.lazy.compactMap { $0 as? FullScreenCover }.first
    }

    private static func place(in frame: NSRect) -> NSPoint { NSPoint(x: frame.midX, y: frame.midY) }

    private init(over frame: NSRect) {
        super.init(contentRect: NSRect(origin: Self.place(in: frame), size: NSSize(width: 2, height: 2)),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        // Kore in full screen on one screen, another app in use on the other.
        hidesOnDeactivate = false
        isOpaque = false
        // Not wholly clear: the window server may leave out a window with nothing in it.
        backgroundColor = NSColor.gray.withAlphaComponent(0.02)
        hasShadow = false
        // Out of clicks, Command-`, the Window menu and Mission Control.
        ignoresMouseEvents = true
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle, .transient]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// VoiceOver never lands on it.
    override func isAccessibilityElement() -> Bool { false }
}
