import SwiftUI
import UIKit

/// Focus mode, as Kore's (lib/focus-mode.ts): the header and the tab bar step
/// away, every block but the caret's recedes to the muted ink, and a small bar
/// top right keeps the note's word count and the way out. One flag for the
/// session, never saved.
@MainActor
@Observable
final class FocusMode {
    static let shared = FocusMode()
    private(set) var active = false
    /// Words in the note being written; nil before the editor reports.
    private(set) var words: Int?

    static let changed = Notification.Name("kore.focusModeChanged")

    func set(_ on: Bool) {
        guard on != active else { return }
        active = on
        if !on { words = nil }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    func report(_ text: String) { words = Self.count(text) }

    /// Words as Kore counts them: runs of letters or digits.
    nonisolated static func count(_ text: String) -> Int {
        var count = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in count += 1 }
        return count
    }

    /// Dims every block of `view` but the one holding the caret (colour, not
    /// opacity); undone when focus mode ends or the editor lets go.
    static func light(_ view: UITextView, active: Bool) {
        guard let layout = view.textLayoutManager, let content = layout.textContentManager else { return }
        let all = content.documentRange
        layout.removeRenderingAttribute(.foregroundColor, for: all)
        guard active, view.isFirstResponder else { return }
        let ns = view.textStorage.string as NSString
        let caret = min(view.selectedRange.location, ns.length)
        let block = ns.paragraphRange(for: NSRange(location: caret, length: 0))
        let muted = Tokens.textMuted
        func range(_ r: NSRange) -> NSTextRange? {
            guard r.length > 0, let start = content.location(all.location, offsetBy: r.location),
                  let end = content.location(start, offsetBy: r.length) else { return nil }
            return NSTextRange(location: start, end: end)
        }
        if let before = range(NSRange(location: 0, length: block.location)) { layout.addRenderingAttribute(.foregroundColor, value: muted, for: before) }
        if let after = range(NSRange(location: NSMaxRange(block), length: ns.length - NSMaxRange(block))) { layout.addRenderingAttribute(.foregroundColor, value: muted, for: after) }
    }
}

/// The only chrome focus mode keeps, top right under the safe area.
struct FocusModeBar: View {
    @State private var focus = FocusMode.shared
    @State private var blocks = BlockSelectionModel.shared

    var body: some View {
        if focus.active, blocks.active {
            // The header is away: how many and Done stand here instead.
            HStack(spacing: Tokens.space3) {
                BlockSelectionCount()
                BlockSelectionDone()
                    .frame(minHeight: KoreLayout.target)
            }
            .padding(.horizontal, Tokens.space4)
            .padding(.vertical, Tokens.space1)
            .background(Capsule().fill(Color(token: Tokens.surface)))
            .transition(.opacity)
        } else if focus.active {
            HStack(spacing: Tokens.space1) {
                Text(focus.words.map { "\($0.formatted()) \($0 == 1 ? "word" : "words")" } ?? "Focus")
                    .font(.inter(14))
                    .monospacedDigit()
                    .padding(.leading, Tokens.space3)
                    .accessibilityIdentifier("focus-words")
                Button { withAnimation(.koreSnappy) { focus.set(false) } } label: {
                    KoreIcon(name: "Close", size: 16)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Exit focus mode")
            }
            .foregroundStyle(Color(token: Tokens.textMuted))
            .padding(Tokens.space1)
            .background(Capsule().fill(Color(token: Tokens.surface)))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Focus mode")
            .transition(.opacity)
        }
    }
}
