import SwiftUI

extension View {
    /// TRACE BUILD, never released: the cure of chat-words-iphone-cure-2, with
    /// what the field holds written to /tmp/kore-caret-trace.txt.
    func typesOn(after words: String) -> some View {
        onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) { began in
            guard let field = began.object as? UITextView else { return CaretTrace.write("began, not a UITextView: \(type(of: began.object))") }
            CaretTrace.write("began", field, words)
            DispatchQueue.main.async {
                CaretTrace.write("next turn", field, words)
                if !words.isEmpty, field.text == words, field.selectedRange == NSRange(location: 0, length: 0) {
                    field.selectedRange = NSRange(location: field.textStorage.length, length: 0)
                    CaretTrace.write("next turn, moved", field, words)
                }
                DispatchQueue.main.async { CaretTrace.write("second turn", field, words) }
            }
            for milliseconds in [50, 300, 1000] {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(milliseconds))
                    CaretTrace.write("after \(milliseconds) ms", field, words)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification)) { changed in
            if let field = changed.object as? UITextView { CaretTrace.write("typed", field, words) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { _ in
            CaretTrace.write("began in a UITextField")
        }
    }
}

/// The simulator's apps share the Mac's /tmp, so the test reads it back.
@MainActor
enum CaretTrace {
    static func write(_ step: String, _ field: UITextView, _ words: String) {
        write("\(step): \(type(of: field)) text='\(field.text ?? "nil")' words='\(words)' caret=\(field.selectedRange) first=\(field.isFirstResponder)")
    }

    static func write(_ line: String) {
        let path = "/tmp/kore-caret-trace.txt"
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        guard let file = FileHandle(forWritingAtPath: path) else { return NSLog("[caret] %@", line) }
        file.seekToEndOfFile()
        file.write(Data("\(line)\n".utf8))
        try? file.close()
        NSLog("[caret] %@", line)
    }
}
