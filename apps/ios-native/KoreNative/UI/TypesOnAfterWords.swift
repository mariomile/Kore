import SwiftUI

extension View {
    /// Typing goes on after `words` already in the field: a field given its
    /// words from outside takes the keyboard with its caret before them. The
    /// caret moves on the next turn, because iOS puts it back at the start right
    /// after editing begins. One put among the words stays there.
    func typesOn(after words: String) -> some View {
        onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) { began in
            guard let field = began.object as? UITextView, !words.isEmpty, field.text == words else { return }
            DispatchQueue.main.async {
                guard field.text == words, field.selectedRange == NSRange(location: 0, length: 0) else { return }
                field.selectedRange = NSRange(location: field.textStorage.length, length: 0)
            }
        }
    }
}
