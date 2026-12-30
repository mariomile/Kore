import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// A click anywhere on a note's page leaves the caret on words a person sees,
/// near the click: never in the margin, between two blocks or on empty paper.
@MainActor final class CaretClickTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-click-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private static func post(_ name: String) -> String {
        "- **\(name)** [@\(name.lowercased())](https://x.com/\(name.lowercased())) [8 Dec 2026](https://x.com/\(name.lowercased())/status/2001) [[X posts]]\n\n  > First words of \(name).\n  >\n  > Second words, after an empty line."
    }
    private static let names = ["Ada", "Grace", "Hedy"]
    private static let day = "- The harbour opens at nine\n- \n\n## Links\n\n\(names.map(post).joined(separator: "\n"))\n\n## Meetings\n\n- The harbour meeting\n- The tide meeting\n"

    private func editor(_ text: String) async throws -> MacNoteTextView {
        let vault = Vault(root: root), path = "\(UUID().uuidString).md"
        try text.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
        let page = MacEditor(path: path, vault: vault, header: Color.clear.frame(height: 24),
                             footer: AnyView(Color.clear.frame(height: 84)), titleAccessory: AnyView(Color.clear.frame(height: 90)))
        let window = LiveWindow.make(page, size: NSSize(width: 1100, height: 860), isAlwaysKey: true, in: self)
        try await LiveWindow.live(0.6)
        let view = try XCTUnwrap(MacSession.descendants(of: XCTUnwrap(window.contentView)).compactMap { $0 as? MacNoteTextView }.first)
        window.makeFirstResponder(view)
        return view
    }

    private func click(_ view: MacNoteTextView, _ x: CGFloat, _ y: CGFloat) async throws {
        try LiveWindow.click(view, at: NSPoint(x: x, y: y))
        try await LiveWindow.live(0.16)
    }

    /// The caret went past every post in a row, to where an arrow would go: it
    /// stood in an empty line that opened over or under them.
    func testAClickBesideAPostSelectsIt() async throws {
        let view = try await editor(Self.day), text = view.string as NSString
        let left = view.textContainerOrigin.x, right = left + (view.textContainer?.size.width ?? 0)
        for name in Self.names {
            let post = try XCTUnwrap(PostBlock.at(text.range(of: "First words of \(name)").location, in: text))
            for from in ["opens at nine", "The tide meeting"] {
                for x in [left - 60, right + 60] {
                    view.setSelectedRange(NSRange(location: text.range(of: from).location, length: 0))
                    // The room the caret opened closes behind it, and the page follows it.
                    try await LiveWindow.live(0.4)
                    let card = try XCTUnwrap(view.postCard(post))
                    try await click(view, x, card.midY)
                    XCTAssertEqual(view.selectedRange(), post.range, "\(name) from \(from.debugDescription), clicked at \(x)")
                    XCTAssertEqual(view.smoothCaret?.isHidden, true, "a selected post has no caret")
                }
            }
        }
        XCTAssertEqual(view.string, Self.day, "a click writes nothing")
    }

    /// The caret stands by the click, on the row of its line, wherever on the
    /// page the click is.
    func testAClickLeavesTheCaretByIt() async throws {
        let view = try await editor(Self.day), column = view.textContainerOrigin.x, width = view.textContainer?.size.width ?? 600
        let end = column + width, manager = try XCTUnwrap(view.textLayoutManager)
        manager.ensureLayout(for: manager.documentRange)
        let bottom = view.textContainerOrigin.y + manager.usageBoundsForTextContainer.maxY
        var shown = 0
        // In the column last: a click between two posts opens a line there.
        for x in [column - 60, end + 60, column + 120] {
            for y in stride(from: view.textContainerOrigin.y + 6, to: bottom, by: 21) {
                let point = NSPoint(x: x, y: y)
                // A card and the room between two act on a click: not the caret's.
                guard view.post(at: point) == nil, view.string == Self.day else { continue }
                try await click(view, x, y)
                guard let bar = view.smoothCaret, !bar.isHidden else { continue }
                shown += 1
                XCTAssertEqual(bar.frame.midY, y, accuracy: 45, "clicked at \(point), the caret at \(view.selectedRange().location)")
                XCTAssertGreaterThan(bar.frame.height, 12, "clicked at \(point)")
            }
        }
        XCTAssertGreaterThan(shown, 10, "the caret was seen")
    }
}
