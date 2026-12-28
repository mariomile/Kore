import AppKit
import SwiftUI

/// Marks where a menu opens, for one a key opens as well as a click.
struct MenuAnchor: NSViewRepresentable {
    final class Spot {
        fileprivate(set) weak var view: NSView?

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

        /// Opens `menu` to the left of the anchor, level with it, as a menu's
        /// own submenu; `closed` once it is put away or something is picked.
        @MainActor func popBeside(_ menu: NSMenu, closed: @escaping @MainActor () -> Void) {
            DispatchQueue.main.async { [weak view] in
                if let view, view.window != nil {
                    _ = menu.popUp(positioning: nil, at: NSPoint(x: -menu.size.width, y: view.isFlipped ? 0 : view.bounds.maxY), in: view)
                }
                closed()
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
