import AppKit
import ObjectiveC

/// macOS opens a bar of guesses under a misspelled word as soon as the caret
/// stands in it, with the first one picked: the next click or arrow key put
/// that guess in the note, and renamed a note whose title is a name no
/// dictionary has. AppKit only has a switch for the red underlines and the
/// bar together, so the bar alone is held back here. The guesses stay one
/// right-click away, and a typo is still corrected as it is typed.
@MainActor enum SpellingGuesses {
    private(set) static var areHeld = false

    static func hold() { if !areHeld { exchange() } }

    /// macOS's own bar again, for the test that shows what `hold` stops.
    static func release() { if areHeld { exchange() } }

    private static func exchange() {
        guard let system = class_getInstanceMethod(NSSpellChecker.self, NSSelectorFromString("showCorrectionIndicatorOfType:primaryString:alternativeStrings:forStringInRect:view:completionHandler:")),
              let kore = class_getInstanceMethod(NSSpellChecker.self, #selector(NSSpellChecker.koreShowIndicator(_:primary:others:rect:view:done:))) else { return }
        method_exchangeImplementations(system, kore)
        areHeld.toggle()
    }
}

extension NSSpellChecker {
    /// Stands in for `showCorrectionIndicator`: once exchanged, the call
    /// inside is AppKit's own.
    @objc fileprivate func koreShowIndicator(_ type: NSSpellChecker.CorrectionIndicatorType, primary: String, others: [String],
                                             rect: NSRect, view: NSView, done: ((String?) -> Void)?) {
        guard type != .guesses else { return }
        koreShowIndicator(type, primary: primary, others: others, rect: rect, view: view, done: done)
    }
}
