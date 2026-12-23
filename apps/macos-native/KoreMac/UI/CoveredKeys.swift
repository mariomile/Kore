import AppKit
import SwiftUI

/// While Settings or a dialog lies over the pages, the note under it gives the
/// keys up: Escape closes what is on top, and nothing typed lands in a note
/// nobody is looking at. They go back to the note once it is uncovered.
struct CoveredKeys: NSViewRepresentable {
    let covered: Bool

    @MainActor final class Keeper {
        var covered = false
        weak var note: MacNoteTextView?

        func follow(in window: NSWindow?) {
            guard let window else { return }
            if covered {
                // A dialog's own field keeps the keys it took.
                guard let text = window.firstResponder as? MacNoteTextView else { return }
                note = text
                window.makeFirstResponder(nil)
            } else if let text = note {
                note = nil
                guard window.firstResponder === window, text.window === window, !text.isHiddenOrHasHiddenAncestor else { return }
                window.makeFirstResponder(text)
            }
        }
    }

    func makeCoordinator() -> Keeper { Keeper() }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let keeper = context.coordinator
        guard keeper.covered != covered else { return }
        keeper.covered = covered
        // Not during this view update: a note that loses the keys saves.
        DispatchQueue.main.async { [weak view] in keeper.follow(in: view?.window) }
    }
}
