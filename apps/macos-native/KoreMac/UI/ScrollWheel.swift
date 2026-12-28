import AppKit
import SwiftUI

/// The scroll wheel over a view, as a local monitor so SwiftUI's own hover
/// and clicks keep working: the delta, where the pointer is (in the view),
/// and whether ⌘ is held (zoom rather than pan).
struct ScrollWheel: NSViewRepresentable {
    let action: (CGSize, CGPoint, Bool) -> Void

    func makeNSView(context: Context) -> WheelView {
        let view = WheelView()
        view.action = action
        return view
    }

    func updateNSView(_ view: WheelView, context: Context) { view.action = action }

    final class WheelView: NSView {
        var action: ((CGSize, CGPoint, Bool) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                let local = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(local) else { return event }
                // SwiftUI's y runs down; AppKit's up unless flipped.
                let at = CGPoint(x: local.x, y: self.isFlipped ? local.y : self.bounds.height - local.y)
                let zooms = event.modifierFlags.contains(.command)
                self.action?(CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY), at, zooms)
                return nil
            }
        }
    }
}
