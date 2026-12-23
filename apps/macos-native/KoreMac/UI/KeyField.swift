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
    var cancel: () -> Void = {}
    var leave: () -> Void = {}
    /// Names the field to the page's key watch and the flows.
    var id: String? = nil
    /// Long text runs over as many lines as its frame holds.
    var wraps = false
    /// Opens with its text selected, else with the caret at its end.
    var selectsAll = true
    /// ↑ and ↓, for a picker's lit row.
    var keys: ((Arrow) -> Void)? = nil

    enum Arrow { case up, down }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.selectsAll = selectsAll
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        field.cell?.usesSingleLineMode = !wraps
        field.cell?.wraps = wraps
        field.identifier = id.map { NSUserInterfaceItemIdentifier($0) }
        field.delegate = context.coordinator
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
        var selectsAll = true

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard !asked, let window else { return }
            asked = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window === window else { return }
                window.makeFirstResponder(self)
                if !self.selectsAll { self.currentEditor()?.selectedRange = NSRange(location: (self.stringValue as NSString).length, length: 0) }
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: KeyField

        init(_ parent: KeyField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): parent.submit(); return true
            case #selector(NSResponder.cancelOperation(_:)): parent.cancel(); return true
            case #selector(NSResponder.moveDown(_:)) where parent.keys != nil: parent.keys?(.down); return true
            case #selector(NSResponder.moveUp(_:)) where parent.keys != nil: parent.keys?(.up); return true
            default: return false
            }
        }

        func controlTextDidEndEditing(_ note: Notification) { parent.leave() }
    }
}
