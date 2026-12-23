import AppKit
import SwiftUI

/// A text or number typed in place: written on Return or when the keyboard
/// leaves, dropped on Esc. A draft nobody changed, or a number that is not
/// one, writes nothing. With the panel's keyboard it is a row of the
/// properties: long text wraps over as many lines as it needs, and Tab and
/// the arrows go on to the other values. A table cell keeps one line.
struct InlineField: View {
    let text: String
    let numeric: Bool
    let label: String
    var keyboard: PropertyKeyboard? = nil
    /// The typed value, nil once it is emptied.
    let commit: (FrontmatterValue?) -> Void
    /// The same, for words still being typed as the row or the app goes away.
    var leave: (FrontmatterValue?) -> Void = { _ in }
    @State private var draft = ""
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        if let keyboard {
            field(wraps: true)
                .propertyTextFace()
                // Over and under the words, still the field.
                .background(Color.clear.contentShape(Rectangle()).onTapGesture(perform: edit))
                .background(PropertyValueTone(hovering: hovering, active: focused))
                .onPointer { hovering = $0 }
                .onChange(of: keyboard.asked) { _, asked in if asked > 0 { focused = true } }
                .onDisappear { send(leave) }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in send(leave) }
        } else {
            field(wraps: false)
        }
    }

    private func field(wraps: Bool) -> some View {
        TextField("Empty", text: $draft, prompt: Text("Empty").foregroundStyle(MacTokens.textMuted), axis: wraps ? .vertical : .horizontal)
            .textFieldStyle(.plain)
            .lineLimit(wraps ? 12 : 1)
            .foregroundStyle(MacTokens.text)
            .monospacedDigit()
            .focused($focused)
            .onSubmit {
                if let keyboard { keyboard.step(.leave) } else { send(commit) }
            }
            .onKeyPress(phases: [.down, .repeat], action: pressed)
            .onChange(of: focused) { _, now in if !now { send(commit) } }
            .onAppear { draft = text }
            .onChange(of: text) { _, now in if !focused { draft = now } }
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

    private func send(_ write: (FrontmatterValue?) -> Void) {
        switch Self.outcome(of: draft, over: text, numeric: numeric) {
        case .keep: draft = text
        case .write(let value): write(value)
        }
    }

    enum Outcome: Equatable { case keep, write(FrontmatterValue?) }

    static func outcome(of draft: String, over text: String, numeric: Bool) -> Outcome {
        let words = oneLine(draft).trimmingCharacters(in: .whitespaces)
        guard draft != text, words != text else { return .keep }
        if words.isEmpty { return .write(nil) }
        guard numeric else { return .write(.string(words)) }
        // As the Mac's language writes numbers too: "3,5" in Italian.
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

/// The text a property is being typed in, in the window under the keyboard.
@MainActor enum PropertyFieldEditor {
    static var current: NSTextView? {
        guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor else { return nil }
        return editor
    }

    /// A click on another value leaves the one being typed, which writes it.
    static func finish() {
        if let current { current.window?.makeFirstResponder(nil) }
    }

    /// Whether the caret is on the first or the last line of the text.
    static func isOnEdgeLine(_ editor: NSTextView, last: Bool) -> Bool {
        let selection = editor.selectedRange(), length = (editor.string as NSString).length
        func middle(_ at: Int) -> CGFloat { editor.firstRect(forCharacterRange: NSRange(location: at, length: 0), actualRange: nil).midY }
        return abs(middle(last ? NSMaxRange(selection) : selection.location) - middle(last ? length : 0)) < 1
    }
}
