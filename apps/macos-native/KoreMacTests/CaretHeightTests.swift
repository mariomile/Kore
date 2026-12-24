import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// A line that is only hidden marks (a heading or a quote with no words yet,
/// a table's row with empty cells) stands as tall as its first letter will:
/// the caret shows there, and the letter moves nothing. In a real key window,
/// where AppKit has its caret.
@MainActor final class CaretHeightTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-caret-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    /// `marked` in the note's editor, the caret at its `^`.
    private func editor(_ marked: String) async throws -> MacNoteTextView {
        let text = marked.replacingOccurrences(of: "^", with: ""), caret = (marked as NSString).range(of: "^").location
        let vault = Vault(root: root), path = "\(UUID().uuidString).md"
        try text.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
        let window = LiveWindow.make(MacEditor(path: path, vault: vault, header: Color.clear.frame(height: 24)), size: NSSize(width: 760, height: 520), in: self)
        try await LiveWindow.live(0.5)
        let view = try XCTUnwrap(MacSession.descendants(of: XCTUnwrap(window.contentView)).compactMap { $0 as? MacNoteTextView }.first)
        window.makeFirstResponder(view)
        // From another line, as a person comes to it.
        view.setSelectedRange(NSRange(location: 0, length: 0))
        try await LiveWindow.live(0.1)
        view.setSelectedRange(NSRange(location: caret, length: 0))
        try await LiveWindow.live(0.3)
        return view
    }

    /// Where the caret stands, with what AppKit and the gliding bar say of it.
    private func caret(in view: MacNoteTextView, _ step: String) throws -> NSRect {
        let rect = try XCTUnwrap(view.caretRect(), step)
        let system = MacSession.descendants(of: view).compactMap { $0 as? NSTextInsertionIndicator }.map { view.convert($0.frame, from: $0.superview) }
        print("Executed caret \(step): \(rect), AppKit's \(system), the bar \(view.smoothCaret.map { "\($0.frame) hidden \($0.isHidden)" } ?? "none"), key \(view.window?.isKeyWindow == true)")
        return rect
    }

    private func bottom(of view: MacNoteTextView) -> CGFloat {
        view.textLayoutManager.map { $0.ensureLayout(for: $0.documentRange); return $0.usageBoundsForTextContainer.maxY } ?? 0
    }

    func testTheCaretIsAsTallAsTheFirstLetterWillBe() async throws {
        for marked in ["Tide\n\n# ^\n\nEnd", "Tide\n\n## ^\n\nEnd", "Tide\n\n### ^", "Tide\n\n> ^\n\nEnd", "Tide\n\n> ^", "Tide\n\n- ^\n\nEnd",
                       "| a | b |\n|---|---|\n|^ |\n\nEnd", "| a | b |\n|---|---|\n| ^ | |", "|^ | |\n|---|---|\n| 1 | 2 |"] {
            let view = try await editor(marked), name = marked.debugDescription
            let empty = try caret(in: view, name), page = bottom(of: view)
            view.insertText("M", replacementRange: NSRange(location: NSNotFound, length: 0))
            try await LiveWindow.live(0.3)
            let typed = try caret(in: view, name + ", a letter")
            XCTAssertGreaterThan(typed.height, 14, "\(name): a letter's caret")
            XCTAssertEqual(empty.height, typed.height, accuracy: 1, "\(name): the caret's height")
            XCTAssertEqual(empty.minY, typed.minY, accuracy: 1, "\(name): the caret's place")
            XCTAssertEqual(page, bottom(of: view), accuracy: 1, "\(name): the lines under it stay")
        }
    }

    /// Every cell of a row emptied at once (random keys, seed 1908496).
    func testTheCaretStaysInARowWhoseCellsAreEmptied() async throws {
        let view = try await editor("| a | b |\n|---|---|\n| ^1 | 2 |"), full = try caret(in: view, "a row with words")
        view.setSelectedRange((view.string as NSString).range(of: "1 | 2 "))
        view.deleteBackward(nil)
        try await LiveWindow.live(0.3)
        XCTAssertEqual(view.string, "| a | b |\n|---|---|\n| |")
        let empty = try caret(in: view, "the row emptied")
        XCTAssertEqual(empty.height, full.height, accuracy: 1)
        XCTAssertEqual(empty.minY, full.minY, accuracy: 1)
    }
}
