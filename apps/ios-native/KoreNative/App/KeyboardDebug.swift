// [DEBUG-kb1] Throwaway: what the keyboard does, written beside the test vault.
import SwiftUI
import UIKit

enum KeyboardDebug {
    static var on: Bool { UserDefaults.standard.string(forKey: "KBLog") != nil }
    static var fix: Bool { UserDefaults.standard.bool(forKey: "KBFix") }
    private static var tokens: [NSObjectProtocol] = []

    static func log(_ line: String) {
        guard let path = UserDefaults.standard.string(forKey: "KBLog") else { return }
        let text = String(format: "%.3f [DEBUG-kb1] ", CACurrentMediaTime()) + line + "\n"
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile(); handle.write(Data(text.utf8)); try? handle.close()
        } else { try? text.write(toFile: path, atomically: true, encoding: .utf8) }
    }

    static func start() {
        guard on else { return }
        let names: [Notification.Name] = [
            UIResponder.keyboardWillShowNotification, UIResponder.keyboardDidShowNotification,
            UIResponder.keyboardWillHideNotification, UIResponder.keyboardDidHideNotification,
            UIResponder.keyboardWillChangeFrameNotification,
            UITextView.textDidBeginEditingNotification, UITextView.textDidEndEditingNotification,
            UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification,
            UIApplication.willEnterForegroundNotification, UIApplication.didBecomeActiveNotification,
        ]
        for name in names {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect).map { " end=\($0)" } ?? ""
                let state = MainActor.assumeIsolated { UIApplication.shared.applicationState.rawValue }
                log(name.rawValue + end + " state=\(state)")
            })
        }
    }
}

struct KeyboardDebugRoom: View {
    var body: some View {
        GeometryReader { box in
            Color.clear.onChange(of: box.safeAreaInsets.bottom, initial: true) { _, bottom in
                KeyboardDebug.log("swiftui bottom=\(bottom) height=\(box.size.height)")
            }
        }
    }
}
