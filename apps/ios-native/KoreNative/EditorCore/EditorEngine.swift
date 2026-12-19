#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Which text engine a note opens with, while there are two: TextKit 2, or
/// Kore's own on TextKit 1 with `-KoreTK1 YES`.
enum EditorEngine {
    /// Read once, at the first note; the tests set it to open either engine.
    /// `KoreTK1=1` in the environment does it too (a test run: xcodebuild
    /// passes `TEST_RUNNER_KoreTK1` on as `KoreTK1`).
    static var usesTextKit1 = UserDefaults.standard.bool(forKey: "KoreTK1")
        || ProcessInfo.processInfo.environment["KoreTK1"] == "1"

    /// The TextKit 1 text system, for a text view or for measuring. The
    /// storage holds the rest: keep it.
    static func stack() -> (storage: NSTextStorage, layout: KoreLayoutManager, container: NSTextContainer) {
        let storage = NSTextStorage()
        let layout = KoreLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        return (storage, layout, container)
    }
}

/// What an engine draws beyond text and list markers. TextKit 2 draws it
/// all; TextKit 1 gains each kind in its slice (tk1-plan.md). A kind it does
/// not draw reads as its text, never hidden.
struct EditorDrawing: OptionSet {
    let rawValue: Int
    /// Folded sections' bodies taken out of the page.
    static let folds = EditorDrawing(rawValue: 1 << 0)
    /// Blocks drawn by a widget (collections, bases).
    static let widgets = EditorDrawing(rawValue: 1 << 1)
    /// X posts and web pages as cards.
    static let cards = EditorDrawing(rawValue: 1 << 2)
    static let callouts = EditorDrawing(rawValue: 1 << 3)
    static let tables = EditorDrawing(rawValue: 1 << 4)
    /// The title's own glyph before a note's H1.
    static let titleGlyph = EditorDrawing(rawValue: 1 << 5)
    /// Dates, properties and web links as pills.
    static let chips = EditorDrawing(rawValue: 1 << 6)
    /// Pictures, videos and embeds.
    static let media = EditorDrawing(rawValue: 1 << 7)

    static let all: EditorDrawing = [.folds, .widgets, .cards, .callouts, .tables, .titleGlyph, .chips, .media]
    /// Slice 1: text, headings, bullets, tasks.
    static let textKit1: EditorDrawing = []
}
