import AppKit
import SwiftUI

/// While the month lies over its day the keys are the month's: Esc closes it
/// and nothing is typed in the note underneath, which has them again after.
/// A tab that comes back to the front hands the keys to its note, so they are
/// taken at the key itself, not once as the month opens.
struct MonthKeys: NSViewRepresentable {
    let close: () -> Void
    @Environment(MacSession.self) private var session

    func makeNSView(context: Context) -> Watch { Watch() }

    func updateNSView(_ view: Watch, context: Context) {
        let session = session
        view.close = close
        // No longer while it fades out.
        view.active = { [weak session] in session.map { $0.showsMonth && !$0.keysAreCovered } ?? false }
    }

    static func dismantleNSView(_ view: Watch, coordinator: ()) { view.giveBack() }

    final class Watch: NSView {
        var close: () -> Void = {}
        var active: () -> Bool = { false }
        private weak var note: NSTextView?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.take(event) == true ? nil : event
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var acceptsFirstResponder: Bool { true }
        /// Tab never stops here.
        override var canBecomeKeyView: Bool { false }
        /// Letters mean nothing to the month: no beep either.
        override func keyDown(with event: NSEvent) {}

        /// Whether the month used the key: Esc, unless something else has the keys.
        func take(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, active(), pane?.dimmed != true else { return false }
            if let text = window.firstResponder as? NSTextView {
                guard let pane, text.isDescendant(of: pane) else { return false }
                note = text
                window.makeFirstResponder(self)
            }
            guard event.keyCode == 53, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
            giveBack()
            close()
            return true
        }

        /// The note goes on where it was, unless the keys went elsewhere meanwhile.
        func giveBack() {
            defer { note = nil }
            guard let note, let window = note.window, window.firstResponder === self || window.firstResponder === window else { return }
            window.makeFirstResponder(note)
        }

        private var pane: PaneBox? {
            sequence(first: self as NSView, next: \.superview).first { $0 is PaneBox } as? PaneBox
        }
    }
}
