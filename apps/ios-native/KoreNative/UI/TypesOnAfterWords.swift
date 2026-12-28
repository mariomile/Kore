import SwiftUI

extension View {
    /// Typing goes on after `words` already in the field: a field given its
    /// words from outside takes the keyboard with its caret before them. A tap
    /// among the words still chooses its own place, right after.
    func typesOn(after words: String) -> some View {
        onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) { began in
            guard let field = began.object as? UITextView, field.text == words, field.selectedRange == NSRange(location: 0, length: 0) else { return }
            field.selectedRange = NSRange(location: field.textStorage.length, length: 0)
        }
    }
}
