import AppKit
import SwiftUI

extension View {
    /// Inside a card a value opens (a calendar, a picker): the card takes the
    /// keyboard and Esc closes it. A popover leaves the window behind it the
    /// key one when that window's focus moves as it opens, and Esc then acted
    /// on the row under the card, which stayed open.
    func cardKeys(close: @escaping () -> Void) -> some View {
        background(CardKeys(close: close))
    }
}

private struct CardKeys: NSViewRepresentable {
    let close: () -> Void

    func makeNSView(context: Context) -> Watch { Watch() }
    func updateNSView(_ view: Watch, context: Context) { view.close = close }
    static func dismantleNSView(_ view: Watch, coordinator: ()) { view.stop() }

    final class Watch: NSView {
        var close: () -> Void = {}
        private var keys: Any?
        private var shown: NSObjectProtocol?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.closes(on: event) else { return event }
                self.close()
                return nil
            }
            // Once now, for the first keys, and once more when the card is up.
            DispatchQueue.main.async { [weak self] in self?.takeKeyboard() }
            shown = NotificationCenter.default.addObserver(forName: NSPopover.didShowNotification, object: nil, queue: .main) { [weak self] note in
                guard let self, let window = self.window, (note.object as? NSPopover)?.contentViewController?.view.window === window else { return }
                self.takeKeyboard()
            }
        }

        func stop() {
            if let keys { NSEvent.removeMonitor(keys) }
            if let shown { NotificationCenter.default.removeObserver(shown) }
            keys = nil
            shown = nil
        }

        private func takeKeyboard() {
            guard let window, window.isVisible, !window.isKeyWindow else { return }
            window.makeKey()
        }

        /// A plain Esc in the card or in the window under it, unless it ends a
        /// word being composed.
        private func closes(on event: NSEvent) -> Bool {
            guard event.keyCode == 53, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
                  let window, let target = event.window, target === window || target === window.parent else { return false }
            return (target.firstResponder as? NSTextView)?.hasMarkedText() != true
        }
    }
}
