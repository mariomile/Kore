import AppKit
import SwiftUI

/// A one-line field that takes the keyboard the moment it is in the window.
///
/// SwiftUI's `@FocusState` set from `onAppear` or `task` is dropped for a
/// field inserted into a kept page (KeptPages hosts every page in its own
/// NSHostingView): the table's next row showed its field with no caret, so
/// typed keys went nowhere (end-to-end flow, 2026-12-19). This asks AppKit
/// directly, once the field has a window, and reports Enter, Esc and losing
/// the keyboard.
struct KeyField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var size: CGFloat = 13
    var weight: MacTokens.Weight = .medium
    var accessibilityLabel: String? = nil
    var submit: () -> Void = {}
    /// ⇧Return, where it means something else than Return.
    var submitBack: (() -> Void)? = nil
    /// ⌥Return: what else the lit row can do.
    var submitOption: (() -> Void)? = nil
    /// Esc; without it the key goes on, to the button that answers it.
    var cancel: (() -> Void)? = nil
    var enter: () -> Void = {}
    var leave: () -> Void = {}
    /// Names the field to the page's key watch and the flows.
    var id: String? = nil
    /// Long text runs over as many lines as its frame holds.
    var wraps = false
    /// Takes the keyboard as it lands, else at the first click or request.
    var opens = true
    /// Opens with its text selected, else with the caret at its end.
    var selectsAll = true
    /// A higher number asks for the keyboard again, the text selected or
    /// the caret at its end, as when it opened.
    var focusRequest = 0
    /// ↑ and ↓, for a picker's lit row.
    var keys: ((Arrow) -> Void)? = nil
    /// The vault whose notes and tags `[[`, `@` and `#` suggest, as in a note.
    var suggests: VaultStore? = nil

    enum Arrow { case up, down }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.opens = opens
        field.selectsAll = selectsAll
        field.entered = { [weak coordinator = context.coordinator] in coordinator?.parent.enter() }
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        field.cell?.usesSingleLineMode = !wraps
        field.cell?.wraps = wraps
        field.identifier = id.map { NSUserInterfaceItemIdentifier($0) }
        field.delegate = context.coordinator
        field.suggesting = { [weak coordinator = context.coordinator] in coordinator?.links?.isOpen ?? false }
        field.setAccessibilityLabel(accessibilityLabel)
        field.setAccessibilityPlaceholderValue(placeholder)
        style(field)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text {
            field.stringValue = text
            // Words put in from outside (a saved search picked): typing goes on after them.
            field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
        style(field)
        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            DispatchQueue.main.async { [weak field] in field?.takeKeyboard() }
        }
    }

    static func dismantleNSView(_ field: Field, coordinator: Coordinator) { coordinator.links?.hide() }

    /// A wrapping field fills its frame: at its own size, one line high, the
    /// second line was cut and the first sat lower than the words it covers.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Field, context: Context) -> CGSize? {
        guard wraps, let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }

    private func style(_ field: NSTextField) {
        let font = MacTokens.scaledInter(size, weight)
        field.font = font
        field.textColor = MacTokens.ns(.text)
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .font: font, .foregroundColor: MacTokens.ns(.textMuted),
        ])
    }

    /// Becomes first responder once it lands in a window (and only then:
    /// before, there is no window to ask).
    final class Field: NSTextField {
        private var asked = false
        var opens = true
        var selectsAll = true
        var entered: () -> Void = {}
        /// The suggestion card is open over this field.
        var suggesting: () -> Bool = { false }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard opens, !asked, let window else { return }
            asked = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window === window else { return }
                self.takeKeyboard()
            }
        }

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            entered()
            return true
        }

        func takeKeyboard() {
            if selectsAll { return selectText(nil) }
            window?.makeFirstResponder(self)
            currentEditor()?.selectedRange = NSRange(location: (stringValue as NSString).length, length: 0)
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: KeyField

        /// The note editor's suggestion card, over the field's own editor.
        private(set) var links: MacLinkCompleter?

        /// The last request for the keyboard it answered; a new field takes it by itself.
        var focusRequest: Int

        init(_ parent: KeyField) {
            self.parent = parent
            focusRequest = parent.focusRequest
        }

        private func suggest(in field: NSTextField) {
            guard let store = parent.suggests, let editor = field.currentEditor() as? NSTextView else { return }
            if links == nil {
                let links = MacLinkCompleter(vault: store.vault)
                links.onCreated = { [weak store] in store?.noteChangedOnDisk($0) }
                self.links = links
            }
            if links?.textView !== editor {
                links?.textView = editor
                NotificationCenter.default.addObserver(self, selector: #selector(caretMoved(_:)), name: NSTextView.didChangeSelectionNotification, object: editor)
            }
            links?.update()
        }

        @objc private func caretMoved(_ note: Notification) { links?.update(typed: false) }

        /// The window lends one editor to all its fields: this one is done with it.
        private func stopSuggesting() {
            guard let links, let editor = links.textView else { return }
            NotificationCenter.default.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: editor)
            links.textView = nil
            links.hide()
        }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            parent.text = field.stringValue
            suggest(in: field)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if links?.handle(selector) == true { return true }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)) where parent.submitBack != nil && NSApp.currentEvent?.modifierFlags.contains(.shift) == true:
                parent.submitBack?(); return true
            case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) where parent.submitOption != nil: parent.submitOption?(); return true
            case #selector(NSResponder.insertNewline(_:)): parent.submit(); return true
            case #selector(NSResponder.cancelOperation(_:)) where parent.cancel != nil: parent.cancel?(); return true
            case #selector(NSResponder.moveDown(_:)) where parent.keys != nil: parent.keys?(.down); return true
            case #selector(NSResponder.moveUp(_:)) where parent.keys != nil: parent.keys?(.up); return true
            default: return false
            }
        }

        func controlTextDidEndEditing(_ note: Notification) {
            stopSuggesting()
            parent.leave()
        }
    }
}
