import AppKit
import SwiftUI

/// What a key does in Tasks (use-task-keyboard.ts), told apart by where the
/// keys are: on the list, or in the selected row's own field, where letters
/// are typed and only the row's commands are taken.
enum TaskKey: Equatable {
    case move(Int, extending: Bool)
    case selectAll, clear
    case complete, remove, removeEmpty, convertToBullet, cyclePriority
    case schedule, moveTo
    /// Return: the next task, beside the active one.
    case add
    case quickAdd
    /// Opens the page's filters.
    case filters
    /// Space, or ⇧⌘D while its words are typed: the selected task opens on
    /// its details and what was said, or closes.
    case open
    /// `g`, then a view's letter (Todoist's "go to").
    case awaitView, show(TaskView)

    struct Context {
        /// The keys are in the selected row's field.
        var editing = false
        var selected = 0
        /// The one selected task has no words left.
        var emptied = false
        /// `g` was just typed.
        var awaitsView = false
        /// The keys are on a button of the opened task, which Space and Return press.
        var onControls = false
    }

    /// nil: the key is not ours and goes on.
    init?(keyCode: UInt16, letter: String, flags: NSEvent.ModifierFlags, context: Context) {
        let flags = flags.intersection([.command, .option, .control, .shift])
        let picked = context.selected > 0
        if context.onControls, flags.isEmpty, [36, 49, 76].contains(keyCode) { return nil }
        switch (Int(keyCode), flags) {
        case (125, []), (126, []), (125, .shift), (126, .shift): self = .move(keyCode == 125 ? 1 : -1, extending: flags == .shift)
        case (53, []): self = .clear
        case (36, []), (76, []), (36, .shift), (76, .shift): self = .add
        case (49, []) where !context.editing && context.selected == 1: self = .open
        case (36, .command), (76, .command): self = .complete
        case (51, .command) where picked: self = .remove
        case (51, []) where context.emptied: self = .removeEmpty
        default:
            switch (letter.lowercased(), flags) {
            case ("k", [.command, .shift]) where picked: self = .convertToBullet
            case ("p", [.command, .shift]) where picked: self = .cyclePriority
            case ("s", [.command, .shift]) where picked: self = .schedule
            case ("m", [.command, .shift]) where picked: self = .moveTo
            case ("e", [.command, .shift]): self = .filters
            case ("d", [.command, .shift]) where context.selected == 1: self = .open
            case ("a", .command) where !context.editing: self = .selectAll
            case (let key, []) where !context.editing:
                if context.awaitsView, let view = Self.views[key] { self = .show(view); return }
                switch key {
                case "g": self = .awaitView
                case "q": self = .quickAdd
                case "m" where picked: self = .moveTo
                default: return nil
                }
            default: return nil
            }
        }
    }

    private static let views: [String: TaskView] = ["i": .inbox, "t": .today, "u": .upcoming, "p": .projects, "a": .all]
}

/// Hands the page its keys, before the menus and the responders see them:
/// only while the page is in front in the focused pane, with nothing over
/// it and the keys on the list or in a task row's field.
struct TaskKeyWatch: NSViewRepresentable {
    /// Lets the page hold the keys itself.
    var seat: KeySeat? = nil
    /// Answers true when it took the key. `editing`: the keys are in a row's field.
    let handle: (_ event: NSEvent, _ editing: Bool) -> Bool
    @Environment(MacSession.self) private var session

    func makeNSView(context: Context) -> Watch {
        let view = Watch()
        seat?.view = view
        return view
    }

    func updateNSView(_ view: Watch, context: Context) {
        view.handle = handle
        let session = session
        view.covered = { [weak session] in session?.keysAreCovered ?? true }
    }

    final class Watch: NSView {
        var handle: ((NSEvent, Bool) -> Bool)?
        var covered: () -> Bool = { false }
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let editing = self.editing(for: event) else { return event }
                return self.handle?(event, editing) == true ? nil : event
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var acceptsFirstResponder: Bool { true }
        /// Tab never stops here.
        override var canBecomeKeyView: Bool { false }

        /// Whether the keys are in a row's field; nil when they belong to
        /// something else (another pane, a search field, a dialog, a popover).
        private func editing(for event: NSEvent) -> Bool? {
            guard let window, event.window === window, !covered() else { return nil }
            let pane = sequence(first: self as NSView, next: \.superview).first { $0 is PaneBox } as? PaneBox
            guard pane?.dimmed != true, let responder = window.firstResponder else { return nil }
            if let text = responder as? NSTextView {
                // The filters open from any field of the page (the search, a new task).
                if TaskKey(keyCode: event.keyCode, letter: event.charactersIgnoringModifiers ?? "", flags: event.modifierFlags, context: .init(editing: true)) == .filters,
                   let field = text.delegate as? NSView, let pane, field.isDescendant(of: pane) { return true }
                guard let field = text.delegate as? KeyField.Field, field.identifier?.rawValue == TaskRow.fieldID,
                      pane.map(field.isDescendant(of:)) ?? true, !text.hasMarkedText() else { return nil }
                // An open suggestion card moves, picks and closes with these.
                if field.suggesting(), MacLinkCompleter.takes(keyCode: event.keyCode, flags: event.modifierFlags) { return nil }
                return true
            }
            guard let view = responder as? NSView, let pane else { return false }
            return view.isDescendant(of: pane) || pane.isDescendant(of: view) ? false : nil
        }
    }
}

/// Where a page with no text field keeps the keys. Left with the window, they
/// go to the sidebar's first button once a popover over the page closes.
@MainActor final class KeySeat {
    fileprivate(set) weak var view: NSView?

    func take() {
        if let view { view.window?.makeFirstResponder(view) }
    }
}
