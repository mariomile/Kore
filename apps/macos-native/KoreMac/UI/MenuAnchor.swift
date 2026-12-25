import AppKit
import SwiftUI

/// Marks where a menu opens, for one a key opens as well as a click.
struct MenuAnchor: NSViewRepresentable {
    final class Spot {
        fileprivate weak var view: NSView?

        /// Opens `menu` under the anchor, or at the pointer while the anchor
        /// is off screen (a toolbar folded for width). After the event that
        /// asked for it, so the menu's tracking never runs inside it.
        @MainActor func pop(_ menu: NSMenu) {
            DispatchQueue.main.async { [weak view] in
                if let view, view.window != nil {
                    _ = menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -MacTokens.space1), in: view)
                } else {
                    _ = menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                }
            }
        }
    }

    let spot: Spot

    func makeNSView(context: Context) -> NSView { Mark(spot: spot) }

    func updateNSView(_ view: NSView, context: Context) {}

    /// The spot is the mark on screen: among rows that come and go, one on
    /// its way out never takes the menu with it.
    private final class Mark: NSView {
        private let spot: Spot

        init(spot: Spot) {
            self.spot = spot
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { spot.view = self }
        }
    }
}
