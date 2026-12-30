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
        private(set) var calls: [(way: String, type: Int)] = []
        var asked: [String] { calls.filter { $0.type == NSSpellChecker.CorrectionIndicatorType.guesses.rawValue }.map { $0.way } }
        private var ways: [(method: Method, system: IMP)] = []

        init() {
            var count: UInt32 = 0
            guard let methods = class_copyMethodList(NSSpellChecker.self, &count) else { return }
            defer { free(methods) }
            for method in UnsafeBufferPointer(start: methods, count: Int(count)) {
                let name = NSStringFromSelector(method_getName(method))
                guard name.hasPrefix("showCorrectionIndicatorOfType:") else { continue }
                let counts: @convention(block) (AnyObject, Int) -> Void = { [weak self] _, type in
                    self?.calls.append((name, type))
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

    /// Runs `test` with the bar counted and the guesses held back.
    private func counted(_ test: (Bar) throws -> Void) rethrows {
        XCTAssertTrue(SpellingGuesses.areHeld, "Kore holds them back from its launch on")
        SpellingGuesses.release()
        let bar = Bar()
        defer {
            SpellingGuesses.release()
            bar.putBack()
            SpellingGuesses.hold()
        }
        SpellingGuesses.hold()
        try test(bar)
    }

    /// Asked for as AppKit asks, whether or not this Mac has guesses today: they
    /// stop at Kore, and a word corrected as it is typed still gets its bar.
    func testGuessesStopAndCorrectionsGoOn() {
        typealias Longer = @convention(c) (NSSpellChecker, Selector, Int, NSRange, NSString, NSArray, NSRect, NSView, AnyObject?, AnyObject?, AnyObject?) -> Void
        let longer = "showCorrectionIndicatorOfType:range:primaryString:alternativeStrings:forStringInRect:view:auxiliaryButtonImage:auxiliaryButtonHandler:completionHandler:"
        let selector = NSSelectorFromString(longer), view = NSView(), checker = NSSpellChecker.shared
        counted { bar in
            func ask(_ type: NSSpellChecker.CorrectionIndicatorType) -> [String] {
                let before = bar.calls.count
                checker.showCorrectionIndicator(of: type, primaryString: "spelling", alternativeStrings: ["spieling"], forStringIn: .zero, view: view) { _ in }
                if let method = class_getInstanceMethod(NSSpellChecker.self, selector) {
                    unsafeBitCast(method_getImplementation(method), to: Longer.self)(checker, selector, type.rawValue, NSRange(location: 0, length: 7), "spelling", ["spieling"], .zero, view, nil, nil, nil)
                }
                return bar.calls.dropFirst(before).filter { $0.type == type.rawValue }.map { $0.way }
            }
            let system = ["showCorrectionIndicatorOfType:primaryString:alternativeStrings:forStringInRect:view:completionHandler:", longer]
                .filter { class_getInstanceMethod(NSSpellChecker.self, NSSelectorFromString($0)) != nil }
            print("[e2e] ways to the bar called on macOS \(ProcessInfo.processInfo.operatingSystemVersionString): \(system.count)")
            XCTAssertEqual(ask(.guesses), [])
            XCTAssertEqual(ask(.default).count, system.count)
            SpellingGuesses.release()
            XCTAssertEqual(ask(.guesses).count, system.count, "without the hold the bar would open")
        }
    }

    func testTheCaretInAMisspelledWordOpensNoGuesses() throws {
        try counted { bar in
            XCTAssertEqual(walkIntoAMisspelledWord(), 0)
            XCTAssertEqual(bar.asked, [], "held back, no way to the bar is left")
            SpellingGuesses.release()
            XCTAssertEqual(walkIntoAMisspelledWord(), 0)
            print("[e2e] guesses asked for on macOS \(ProcessInfo.processInfo.operatingSystemVersionString): \(bar.asked)")
            try XCTSkipIf(bar.asked.isEmpty, "macOS asks for no guesses on this Mac: the hold is not proven here")
        }
    }
}
