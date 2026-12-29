import SwiftUI

extension View {
    /// Typing goes on after `words` the field was given: AppKit selects them
    /// all as the field takes the keyboard, and the first key would replace
    /// them. `arrivals` counts the times words came in without being typed.
    func typesOn(after words: String, arrivals: Int) -> some View {
        modifier(TypesOnAfterWords(words: words, arrivals: arrivals))
    }
}

private struct TypesOnAfterWords: ViewModifier {
    let words: String
    let arrivals: Int
    /// Words came in, and the caret is not after them yet.
    @State private var arrived = false

    func body(content: Content) -> some View {
        content
            .onAppear(perform: arrive)
            .onChange(of: arrivals) { arrive() }
            .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)) { moved in
                guard arrived, (moved.object as? NSTextView)?.isFieldEditor == true else { return }
                // Once the field has done taking the keyboard.
                DispatchQueue.main.async { settle(onlyIfAllSelected: true) }
            }
    }

    private func arrive() {
        arrived = !words.isEmpty
        // A field that has the keyboard already gets them without a selection.
        DispatchQueue.main.async { settle(onlyIfAllSelected: false) }
    }

    private func settle(onlyIfAllSelected: Bool) {
        guard arrived, let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor,
              editor.string == words, !editor.hasMarkedText() else { return }
        let end = (editor.string as NSString).length
        // A click chose its own place.
        guard !onlyIfAllSelected || editor.selectedRange() == NSRange(location: 0, length: end) else { return }
        arrived = false
        editor.setSelectedRange(NSRange(location: end, length: 0))
    }
}
