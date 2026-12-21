import AppKit
import XCTest
@testable import Kore_Native

/// Callouts as Tauri draws them (Mario 2026-12-20, "da migliorare
/// visualizzazione Callout"): a `- ` line inside one is a bullet, not a dash.
final class CalloutTests: XCTestCase {
    private static let note = "> [!summary] What's in it\n> Some words.\n>\n> - 401 means who are you\n> - 403 means not allowed\n> 1. First\n"

    func testABulletInsideACalloutDrawsAsABullet() {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage(string: Self.note)
        storage.delegate = styler
        styler.restyleAll(storage)
        let text = storage.string as NSString
        let line = text.lineRange(for: text.range(of: "401"))
        let marker = storage.attribute(.macMarker, at: line.location, effectiveRange: nil) as? MacListMarker
        XCTAssertEqual(marker?.kind, .bullet, "the line draws a bullet")
        XCTAssertNotNil(storage.attribute(.macBlock, at: line.location, effectiveRange: nil), "still inside the callout's block")
        let dash = text.range(of: "- 401")
        let style = storage.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertGreaterThan(style?.headIndent ?? 0, MacBlock.padding, "the item sits in the list column")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: dash.location, effectiveRange: nil) as? NSColor, NSColor.clear,
                       "the dash itself is not drawn")
        let ordered = text.lineRange(for: text.range(of: "First"))
        XCTAssertNil(storage.attribute(.macMarker, at: ordered.location, effectiveRange: nil), "a number stays as typed")
    }
}
