import AppKit
import XCTest
@testable import Kore_Native

/// The caret in a misspelled word opens no bar of guesses: the next click or
/// arrow key would put the first one in the note.
@MainActor final class SpellingGuessesTests: XCTestCase {
    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// How many windows AppKit opens as the caret walks into a misspelled word.
    private func windowsOpenedInAMisspelledWord() -> Int {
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
        let system = windowsOpenedInAMisspelledWord()
        SpellingGuesses.hold()
        XCTAssertEqual(windowsOpenedInAMisspelledWord(), 0)
        try XCTSkipIf(system == 0, "macOS opens no guesses on this Mac: the hold is not proven here")
    }
}
