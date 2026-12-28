import AppKit
import XCTest
@testable import Kore_Native

/// Settings > Appearance > Text size: what each step sets, and what follows it.
@MainActor
final class TextSizeTests: XCTestCase {
    private let kept = MacAppearance.textScale

    override func tearDown() async throws {
        MacAppearance.textScale = kept
    }

    func testStepsOfNotesAndChat() {
        let notes = NoteTextSize.allCases.map { step -> [CGFloat] in
            MacAppearance.textScale = step.scale
            return [MacMarkdownStyler.bodySize, MacMarkdownStyler.smallSize, MacTokens.titleSize]
        }
        XCTAssertEqual(notes, [[16, 14, 28], [18, 15.75, 32], [20, 17.5, 35]])
        XCTAssertEqual(ChatTextSize.allCases.map(\.size), [14, 16, 18])
    }

    /// Code, footnotes and task circles once kept one size at every step.
    func testCodeFootnotesAndCirclesFollowTheText() throws {
        for step in NoteTextSize.allCases {
            MacAppearance.textScale = step.scale
            let styler = MacMarkdownStyler()
            let storage = NSTextStorage()
            storage.delegate = styler
            storage.replaceCharacters(in: NSRange(), with: "Words[^1].\n\n```\nlet code = 1\n```\n\n[^1]: Source here.\n\nLast.\n")
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let text = storage.string as NSString
            for words in ["let code", "Source here"] {
                let font = try XCTUnwrap(storage.attribute(.font, at: text.range(of: words).location, effectiveRange: nil) as? NSFont)
                XCTAssertEqual(font.pointSize, MacMarkdownStyler.smallSize, accuracy: 0.01, "\(step): \(words)")
            }
            XCTAssertEqual(MacMarkerFragment.box, MacMarkdownStyler.bodySize, "\(step)")
        }
    }
}
