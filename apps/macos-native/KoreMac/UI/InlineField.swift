import AppKit
import SwiftUI

/// A text or number typed in place: written on Return or when the keyboard
/// leaves, dropped on Esc. A draft nobody changed writes nothing, and nor
/// does a number that is not one: a typo never costs the stored value. With the
/// panel's keyboard it is a row of the properties: long text wraps over as
/// many lines as it needs, and Tab and the arrows go on to the other values.
/// A table cell keeps one line.
struct InlineField: View {
    let text: String
    let numeric: Bool
    let label: String
    var keyboard: PropertyKeyboard? = nil
    /// The typed value, nil once it is emptied.
    let commit: (FrontmatterValue?) -> Void
    @State private var draft: String
    @State private var isTyping = false
    @State private var hovering = false
    @State private var id = UUID()
    @FocusState private var focused: Bool

    init(text: String, numeric: Bool, label: String, keyboard: PropertyKeyboard? = nil, commit: @escaping (FrontmatterValue?) -> Void) {
        self.text = text
        self.numeric = numeric
        self.label = label
        self.keyboard = keyboard
        self.commit = commit
        _draft = State(initialValue: text)
    }

    var body: some View {
        Group {
            if let keyboard { row(keyboard) } else { cell }
        }
        .onChange(of: isTyping) { _, now in
            if now { hold() } else { release(); send() }
        }
        // A value changed elsewhere shows at once, unless words are being typed over it.
        .onChange(of: text) { old, now in
            if !isTyping || draft == old { draft = now }
            if isTyping { hold() }
        }
        // Its note closes, or its row goes, with the keyboard still in it.
        .onDisappear { release(); send() }
    }

    private func row(_ keyboard: PropertyKeyboard) -> some View {
        PropertyTextField(text: $draft, label: label, keyboard: keyboard, typing: { isTyping = $0 }, cancel: { draft = text })
            .frame(maxWidth: .infinity, minHeight: PropertyRowMetrics.height, alignment: .leading)
            .overlay(alignment: .topLeading) {
                if draft.isEmpty { PropertyEmpty().propertyTextFace().allowsHitTesting(false).accessibilityHidden(true) }
            }
            .background(PropertyValueTone(hovering: hovering && !isTyping && !keyboard.leads))
            .onPointerMove { place in
                hovering = place != nil
                if place != nil { keyboard.point() }
            }
    }

    private var cell: some View {
        TextField("", text: $draft)
            .textFieldStyle(.plain)
            // Not the field's own prompt: AppKit draws that one in its own grey.
            .overlay(alignment: .leading) {
                if draft.isEmpty { PropertyEmpty().allowsHitTesting(false).accessibilityHidden(true) }
            }
            .lineLimit(1)
            .foregroundStyle(MacTokens.text)
            .monospacedDigit()
            .focused($focused)
            .onChange(of: focused) { _, now in isTyping = now }
            .onSubmit(send)
            .onKeyPress(.escape) {
                // A word being composed (Japanese, an accent) keeps its keys.
                guard (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return .ignored }
                draft = text
                focused = false
                return .handled
            }
            // Frontmatter text is one line: a pasted break is a space.
            .onChange(of: draft) { _, now in if now.contains(where: \.isNewline) { draft = Self.oneLine(now) } }
            .accessibilityLabel(label)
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
