import AppKit
import SwiftUI

extension View {
    /// Inside a card a value opens (a calendar, a picker): while it is up the
    /// keys are the card's. Its window is the key one, its field holds the
    /// caret, `press` sees each key first and Esc closes it. AppKit and
    /// SwiftUI promise none of that for a popover: the window behind keeps
    /// the keys when its own focus moves as the card opens, and a card made
    /// key can forget the field that had taken the keyboard before.
    func cardKeys(press: @escaping (NSEvent) -> Bool = { _ in false }, close: @escaping () -> Void) -> some View {
        background(CardKeys(press: press, close: close))
    }
}

private struct CardKeys: NSViewRepresentable {
    let press: (NSEvent) -> Bool
    let close: () -> Void

    func makeNSView(context: Context) -> Watch { Watch() }
    func updateNSView(_ view: Watch, context: Context) {
        view.press = press
        view.close = close
    }
    static func dismantleNSView(_ view: Watch, coordinator: ()) { view.stop() }

    final class Watch: NSView {
        var press: (NSEvent) -> Bool = { _ in false }
        var close: () -> Void = {}
        private var keys: Any?
        private var moments: [NSObjectProtocol] = []

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return self.take(event) ? nil : event
            }
            // As soon as it can, again once the card is up, and each time its
            // window becomes the key one, after what AppKit and SwiftUI do then.
            holdSoon()
            let center = NotificationCenter.default
            moments = [
                center.addObserver(forName: NSPopover.didShowNotification, object: nil, queue: .main) { [weak self] note in
                    guard let self, let shown = (note.object as? NSPopover)?.contentViewController?.view.window, shown === self.window else { return }
                    self.holdSoon()
                },
                center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in self?.holdSoon() },
            ]
        }

        func stop() {
            if let keys { NSEvent.removeMonitor(keys) }
            moments.forEach { NotificationCenter.default.removeObserver($0) }
            keys = nil
            moments = []
        }

        private func holdSoon() { DispatchQueue.main.async { [weak self] in self?.hold() } }

        /// The card's window takes the keys, and its field the caret.
        private func hold() {
            guard let window, window.isVisible else { return }
            if !window.isKeyWindow { window.makeKey() }
            guard let field, field.currentEditor() == nil, window.makeFirstResponder(field) else { return }
            // Words typed before it lost the caret are typed on, not over.
            let end = (field.stringValue as NSString).length
            if end > 0 { field.currentEditor()?.selectedRange = NSRange(location: end, length: 0) }
        }

        /// The one a card is typed in, if it has one.
        private var field: NSTextField? {
            func find(_ view: NSView) -> NSTextField? {
                if let field = view as? NSTextField, field.isEditable { return field }
                for sub in view.subviews { if let found = find(sub) { return found } }
                return nil
            }
            return window?.contentView.flatMap(find)
        }

        /// Whether the card used a key pressed in it or in the window under
        /// it, unless the key belongs to a word being composed.
        private func take(_ event: NSEvent) -> Bool {
            guard let window, let target = event.window, target === window || target === window.parent,
                  (target.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 53, flags.isEmpty {
                close()
                return true
            }
            // The Return that opened the card, held a moment too long, picks nothing.
            if event.isARepeat, event.specialKey == .carriageReturn || event.specialKey == .enter { return true }
            if press(event) { return true }
            // Pressed before the card had the keys: it is typed in the card, not on the row under it.
            guard target !== window, flags.isDisjoint(with: [.command, .control]) else { return false }
            hold()
            if field?.currentEditor() != nil { window.sendEvent(event) }
            return true
        }
    }
}
