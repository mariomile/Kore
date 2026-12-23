import AppKit
import SwiftUI

/// A text or number typed in place: written on Return or when the keyboard
/// leaves, dropped on Esc. A draft nobody changed writes nothing, and nor
/// does a number that is not one: a typo never costs the stored value. With the panel's keyboard it is a row of the
/// properties: long text wraps over as many lines as it needs, and Tab and
/// the arrows go on to the other values. A table cell keeps one line.
struct InlineField: View {
    let text: String
    let numeric: Bool
    let label: String
    var keyboard: PropertyKeyboard? = nil
    /// The typed value, nil once it is emptied.
    let commit: (FrontmatterValue?) -> Void
    @State private var draft = ""
    @State private var hovering = false
    @State private var id = UUID()
    @FocusState private var focused: Bool

    var body: some View {
        if let keyboard {
            field(wraps: true)
                .propertyTextFace()
                // Over and under the words, still the field.
                .background(Color.clear.contentShape(Rectangle()).onTapGesture(perform: edit))
                .background(PropertyValueTone(hovering: hovering && !focused))
                .onPointer { hovering = $0 }
                .onChange(of: keyboard.asked) { _, asked in if asked > 0 { focused = true } }
        } else {
            field(wraps: false)
        }
    }

    private func field(wraps: Bool) -> some View {
        TextField("", text: $draft, axis: wraps ? .vertical : .horizontal)
            .textFieldStyle(.plain)
            // Not the field's own prompt: AppKit draws that one in its own grey.
            .overlay(alignment: .leading) {
                if draft.isEmpty { PropertyEmpty().allowsHitTesting(false).accessibilityHidden(true) }
            }
            .lineLimit(wraps ? 12 : 1)
            .foregroundStyle(MacTokens.text)
            .monospacedDigit()
            .focused($focused)
            .onSubmit {
                if let keyboard { keyboard.step(.leave) } else { send() }
            }
            .onKeyPress(phases: [.down, .repeat], action: pressed)
            .onChange(of: focused) { _, now in
                if now { hold() } else { release(); send() }
            }
            .onAppear { draft = text }
            // A value changed elsewhere shows at once, unless words are being typed over it.
            .onChange(of: text) { old, now in
                if !focused || draft == old { draft = now }
                if focused { hold() }
            }
            // Its note closes, or its row goes, with the keyboard still in it.
            .onDisappear { release(); send() }
            // Frontmatter text is one line: a pasted break is a space.
            .onChange(of: draft) { _, now in if now.contains(where: \.isNewline) { draft = Self.oneLine(now) } }
            .accessibilityLabel(label)
    }

    private func edit() {
        focused = true
        DispatchQueue.main.async { PropertyFieldEditor.current?.moveToEndOfDocument(nil) }
    }

    private func pressed(_ press: KeyPress) -> KeyPress.Result {
        // A word being composed (Japanese, an accent) keeps its keys.
        guard let editor = PropertyFieldEditor.current, !editor.hasMarkedText() else { return .ignored }
        if press.key == .escape {
            draft = text
            if let keyboard { keyboard.step(.leave) } else { focused = false }
            return .handled
        }
        guard let keyboard else { return .ignored }
        // ⇧Tab arrives as its own character.
        let back = press.characters == "\u{19}"
        let plain = press.modifiers.isDisjoint(with: [.shift, .option, .command, .control])
        if press.key == .tab || back {
            keyboard.step(back || press.modifiers.contains(.shift) ? .previous : .next)
        } else if plain, press.key == .upArrow, PropertyFieldEditor.isOnEdgeLine(editor, last: false) {
            keyboard.step(.previous)
        } else if plain, press.key == .downArrow, PropertyFieldEditor.isOnEdgeLine(editor, last: true) {
            keyboard.step(.next)
        } else {
            return .ignored
        }
        return .handled
    }

    private func hold() { PropertyDraft.open = PropertyDraft(id: id, write: send, drop: { draft = text }) }
    private func release() { if PropertyDraft.open?.id == id { PropertyDraft.open = nil } }

    private func send() {
        switch Self.outcome(of: draft, over: text, numeric: numeric) {
        case .keep: draft = text
        case .write(let value): commit(value)
        }
    }

    enum Outcome: Equatable { case keep, write(FrontmatterValue?) }

    static func outcome(of draft: String, over text: String, numeric: Bool) -> Outcome {
        let words = oneLine(draft).trimmingCharacters(in: .whitespaces)
        guard draft != text, words != text else { return .keep }
        if words.isEmpty { return .write(nil) }
        guard numeric else { return .write(.string(words)) }
        // As the field shows it ("3.5"), else as the Mac's language writes it ("3,5" in Italian).
        guard let number = Double(words) ?? NumberFormatter.localized.number(from: words)?.doubleValue, number.isFinite else { return .keep }
        return .write(.number(number))
    }

    static func oneLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: " ").components(separatedBy: .newlines).joined(separator: " ")
    }
}

private extension NumberFormatter {
    static let localized: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter
    }()
}

/// The value being typed, for what doesn't take the keyboard from its field:
/// quitting writes it, clearing or removing the property drops it.
@MainActor struct PropertyDraft {
    static var open: PropertyDraft?

    let id: UUID
    let write: () -> Void
    let drop: () -> Void
}

/// The text a property is being typed in, in the window under the keyboard.
@MainActor enum PropertyFieldEditor {
    static var current: NSTextView? {
        guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor else { return nil }
        return editor
    }

    /// Whether the caret is on the first or the last line of the text.
    static func isOnEdgeLine(_ editor: NSTextView, last: Bool) -> Bool {
        let selection = editor.selectedRange(), length = (editor.string as NSString).length
        func middle(_ at: Int) -> CGFloat { editor.firstRect(forCharacterRange: NSRange(location: at, length: 0), actualRange: nil).midY }
        return abs(middle(last ? NSMaxRange(selection) : selection.location) - middle(last ? length : 0)) < 1
    }
}
