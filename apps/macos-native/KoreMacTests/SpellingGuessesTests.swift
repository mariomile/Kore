import AppKit
import ObjectiveC
import XCTest
@testable import Kore_Native

/// The caret in a misspelled word opens no bar of guesses: the next click or
/// arrow key would put the first one in the note.
@MainActor final class SpellingGuessesTests: XCTestCase {
    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// Stands in for every way this macOS has to open the bar, and only counts:
    /// the bar itself waits for a key or a click, for ever in a test.
    private final class Bar {
        private(set) var asked: [String] = []
        private var ways: [(method: Method, system: IMP)] = []

        init() {
            var count: UInt32 = 0
            guard let methods = class_copyMethodList(NSSpellChecker.self, &count) else { return }
            defer { free(methods) }
            for method in UnsafeBufferPointer(start: methods, count: Int(count)) {
                let name = NSStringFromSelector(method_getName(method))
                guard name.hasPrefix("showCorrectionIndicatorOfType:") else { continue }
                let counts: @convention(block) (AnyObject, Int) -> Void = { [weak self] _, type in
                    if type == NSSpellChecker.CorrectionIndicatorType.guesses.rawValue { self?.asked.append(name) }
                }
                ways.append((method, method_setImplementation(method, imp_implementationWithBlock(counts))))
                print("[e2e] a way to the bar: \(name) \(method_getTypeEncoding(method).map { String(cString: $0) } ?? "")")
            }
        }

        func putBack() {
            for way in ways { imp_removeBlock(method_setImplementation(way.method, way.system)) }
            ways = []
        }
    }

    /// The caret walks into a misspelled word: how many windows AppKit opens.
    private func walkIntoAMisspelledWord() -> Int {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let text = NSTextView(usingTextLayoutManager: true)
        text.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
        text.isContinuousSpellCheckingEnabled = true
        window.contentView = text
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(text)
        text.insertText("speling words ", replacementRange: NSRange(location: NSNotFound, length: 0))
        wait(1.5)
        let before = NSApp.windows.filter(\.isVisible).count
        text.setSelectedRange(NSRange(location: 0, length: 0))
        for _ in 0..<3 { text.moveRight(nil); wait(0.2) }
        wait(1.5)
        let opened = NSApp.windows.filter(\.isVisible).count - before
        NSSpellChecker.shared.dismissCorrectionIndicator(for: text)
        return opened
    }

    func testTheCaretInAMisspelledWordOpensNoGuesses() throws {
        XCTAssertTrue(SpellingGuesses.areHeld, "Kore holds them back from its launch on")
        SpellingGuesses.release()
        let bar = Bar()
        defer {
            SpellingGuesses.release()
            bar.putBack()
            SpellingGuesses.hold()
        }
        SpellingGuesses.hold()
        XCTAssertEqual(walkIntoAMisspelledWord(), 0)
        XCTAssertEqual(bar.asked, [], "held back, no way to the bar is left")
        SpellingGuesses.release()
        XCTAssertEqual(walkIntoAMisspelledWord(), 0)
        print("[e2e] guesses asked for on macOS \(ProcessInfo.processInfo.operatingSystemVersionString): \(bar.asked)")
        try XCTSkipIf(bar.asked.isEmpty, "macOS asks for no guesses on this Mac: the hold is not proven here")
    }
}
