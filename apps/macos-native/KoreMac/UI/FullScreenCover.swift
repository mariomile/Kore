import AppKit

/// Keeps full screen smooth on a 120 Hz screen (seen on macOS 27.0.1).
///
/// A window alone in full screen on a ProMotion screen, scrolled with the
/// trackpad, reached the screen about twice a second while Kore drew every
/// frame; at 60 Hz, or with any other window over it, it did not happen. So
/// each window in full screen gets one over it: two points wide, all but
/// clear, there for nobody but the window server.
final class FullScreenCover: NSPanel {
    /// Every window of the app has its cover from the moment it is in full screen until it leaves.
    @MainActor static func install() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? NSWindow else { return }
            MainActor.assumeIsolated {
                remove(from: window)
                window.addChildWindow(FullScreenCover(over: window.frame), ordered: .above)
            }
        }
        for name in [NSWindow.willExitFullScreenNotification, NSWindow.willCloseNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                guard let window = note.object as? NSWindow else { return }
                MainActor.assumeIsolated { remove(from: window) }
            }
        }
    }

    @MainActor private static func remove(from window: NSWindow) {
        for case let cover as FullScreenCover in window.childWindows ?? [] {
            window.removeChildWindow(cover)
            cover.orderOut(nil)
        }
    }

    private init(over frame: NSRect) {
        super.init(contentRect: NSRect(x: frame.midX, y: frame.midY, width: 2, height: 2),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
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
