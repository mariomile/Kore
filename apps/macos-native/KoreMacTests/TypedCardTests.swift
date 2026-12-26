import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// The card a `/` opens stands right under the words being typed, or right
/// over them with no room below, and never on them. With real keys, in a real
/// key window: the words' true place is AppKit's own caret, once all is still.
@MainActor final class TypedCardTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-card-\(UUID().uuidString)")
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
        view.setSelectedRange(NSRange(location: caret, length: 0))
        try await LiveWindow.live(0.3)
        return view
    }

    func testTheSlashMenuNeverStandsOnTheWordsTyped() async throws {
        let blocks = "> [!tip] Early\n> Leave before eight.\n\n| Boat | Berth |\n|---|---|\n| Tern | 4 |"
        for marked in ["Tide\n\n^", "- One\n- ^", "# Tide\n\nWater\n^", "Tide ^\n\nEnd", "\(blocks)\n\n- One bullet\n- ^\n\n> [!note]\n> Bring a rope", "\(blocks)\n\nThe end.\n\n^"] {
            let view = try await editor(marked), window = try XCTUnwrap(view.window), name = marked.suffix(24).debugDescription
            for key in "/tab" {
                try LiveWindow.type(String(key), in: window)
                try await LiveWindow.live(0.25)
                let step = "\(name) at \(key)"
                let card = try XCTUnwrap(window.childWindows?.first { $0.isVisible }, "\(step): the card is open").frame
                let caret = window.convertToScreen(view.convert(try XCTUnwrap(view.caretRect(), step), to: nil))
                let slash = (view.string as NSString).range(of: "/", options: .backwards)
                print("Executed card \(step): card \(card), caret \(caret), slash \(view.glyphRect(for: slash).map { window.convertToScreen(view.convert($0, to: nil)) } ?? .zero)")
                let gap = card.midY < caret.midY ? caret.minY - card.maxY : card.minY - caret.maxY
                XCTAssertGreaterThanOrEqual(gap, 0, "\(step): the card stands on the words")
                XCTAssertLessThanOrEqual(gap, MacTokens.space4, "\(step): the card is by the words")
            }
        }
    }
}
