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

    /// The ways AppKit asks for the bar, each with what stands in for it. A
    /// Mac can lack the second, which is AppKit's own: macOS 27.0 opens the
    /// guesses with it.
    private static let ways: [(system: Selector, kore: Selector)] = [
        (NSSelectorFromString("showCorrectionIndicatorOfType:primaryString:alternativeStrings:forStringInRect:view:completionHandler:"),
         #selector(NSSpellChecker.koreShowIndicator(_:primary:others:rect:view:done:))),
        (NSSelectorFromString("showCorrectionIndicatorOfType:range:primaryString:alternativeStrings:forStringInRect:view:auxiliaryButtonImage:auxiliaryButtonHandler:completionHandler:"),
         #selector(NSSpellChecker.koreShowIndicator(_:range:primary:others:rect:view:image:press:done:))),
    ]

    private static func exchange() {
        for way in ways {
            guard let system = class_getInstanceMethod(NSSpellChecker.self, way.system),
                  let kore = class_getInstanceMethod(NSSpellChecker.self, way.kore), shape(of: system) == shape(of: kore) else { continue }
            method_exchangeImplementations(system, kore)
        }
        areHeld.toggle()
    }

    /// What a method takes and gives back, a letter each: one that changed in
    /// a later macOS is left alone.
    private static func shape(of method: Method) -> String {
        let given = method_copyReturnType(method)
        defer { free(given) }
        return (0..<method_getNumberOfArguments(method)).reduce(into: String(UnicodeScalar(UInt8(bitPattern: given.pointee)))) { shape, index in
            guard let type = method_copyArgumentType(method, index) else { return }
            defer { free(type) }
            shape.unicodeScalars.append(UnicodeScalar(UInt8(bitPattern: type.pointee)))
        }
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

    /// The same for AppKit's longer one, which hands on what it was given.
    @objc fileprivate func koreShowIndicator(_ type: NSSpellChecker.CorrectionIndicatorType, range: NSRange, primary: AnyObject?, others: AnyObject?,
                                             rect: NSRect, view: AnyObject?, image: AnyObject?, press: AnyObject?, done: AnyObject?) {
        guard type != .guesses else { return }
        koreShowIndicator(type, range: range, primary: primary, others: others, rect: rect, view: view, image: image, press: press, done: done)
    }
}
