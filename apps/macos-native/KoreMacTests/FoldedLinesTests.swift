import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// Lines under a folded bullet or heading are drawn with no height. Whatever
/// a person presses, the caret never stands on one, and none stays that way
/// once nothing folded is over it. In a real window: heights as drawn.
@MainActor final class FoldedLinesTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-folds-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    /// `marked` in the note's editor, the caret at its `|`.
    private func editor(_ marked: String) async throws -> MacNoteTextView {
        let text = marked.replacingOccurrences(of: "|", with: "")
        let vault = Vault(root: root), path = "\(UUID().uuidString).md"
        try text.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
        let window = LiveWindow.make(MacEditor(path: path, vault: vault, header: Color.clear.frame(height: 24)), size: NSSize(width: 760, height: 520), in: self)
        try await LiveWindow.live(0.4)
        let view = try XCTUnwrap(MacSession.descendants(of: XCTUnwrap(window.contentView)).compactMap { $0 as? MacNoteTextView }.first)
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: (marked as NSString).range(of: "|").location, length: 0))
        return view
    }

    /// How tall the line of `words` is drawn, once the editor has settled.
    private func height(_ words: String, in view: MacNoteTextView) async throws -> CGFloat {
        try await LiveWindow.live(0.1)
        view.textLayoutManager.map { $0.ensureLayout(for: $0.documentRange) }
        let range = (view.string as NSString).range(of: words)
        XCTAssertNotEqual(range.location, NSNotFound, words)
        return try XCTUnwrap(view.glyphRect(for: range)).height
    }

    private func assert(_ words: String, shown: Bool, in view: MacNoteTextView, _ step: String, line: UInt = #line) async throws {
        let height = try await self.height(words, in: view)
        XCTAssertTrue(shown ? height > 10 : height < 1, "\(step): \(words) is \(height) pt high", line: line)
    }

    private func marked(_ view: MacNoteTextView) -> String {
        (view.string as NSString).replacingCharacters(in: NSRange(location: view.selectedRange().location, length: 0), with: "|")
    }

    /// Nested under a folded bullet, a line opens it (Tauri's indentList).
    func testTabUnderAFoldedBulletOpensIt() async throws {
        for (before, after) in [("+ Tide\n\t- Kelp\n- Reef|", "- Tide\n\t- Kelp\n\t- Reef|"), ("+ Tide\n- Reef|", "- Tide\n  - Reef|"),
                                ("+ Tide\n\t- Kelp\n\n- |Reef", "- Tide\n\t- Kelp\n\n\t- |Reef")] {
            for byKey in [false, true] {
                let view = try await editor(before), session = try XCTUnwrap(view.session), step = before.debugDescription + (byKey ? " ⌘]" : " Tab")
                if byKey { XCTAssertTrue(session.run(.nest(1)), step) } else { view.doCommand(by: #selector(NSResponder.insertTab(_:))) }
                XCTAssertEqual(marked(view), after, step)
                for words in ["Kelp", "Reef"] where view.string.contains(words) { try await assert(words, shown: true, in: view, step) }
                XCTAssertGreaterThan(try XCTUnwrap(view.caretRect(), step).height, 14, step)
                view.setSelectedRange(NSRange(location: 2, length: 0))
                try await assert("Reef", shown: true, in: view, step + ", the caret gone")
                view.undoManager?.undo()
                XCTAssertEqual(view.string, before.replacingOccurrences(of: "|", with: ""), step + ", undone in one step")
                try await assert("Reef", shown: true, in: view, step + ", undone")
            }
        }
    }

    /// A folded bullet that becomes something else has nothing left to open
    /// its lines with: they show.
    func testAFoldedBulletThatIsNoMoreShowsItsLines() async throws {
        let turns: [(String, (MacNoteTextView, EditorSession) -> Void)] = [
            ("checklist", { _, session in _ = session.run(.checklist) }), ("numbers", { _, session in _ = session.run(.numbers) }),
            ("no bullet", { _, session in _ = session.run(.bullets) }),
            ("backspace", { view, _ in view.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }),
        ]
        for (name, turn) in turns {
            let view = try await editor("+ |Tide\n\t- Kelp\n\t- Reef\n\nShore"), session = try XCTUnwrap(view.session)
            try await assert("Kelp", shown: false, in: view, name + ", before")
            turn(view, session)
            XCTAssertFalse(view.string.hasPrefix("+ "), name)
            for words in ["Kelp", "Reef", "Shore"] { try await assert(words, shown: true, in: view, name) }
        }
    }

    /// A folded bullet made a heading is still that bullet, folded as it was.
    func testAFoldedBulletMadeAHeadingStaysShut() async throws {
        let view = try await editor("+ |Tide\n\t- Kelp\n\nShore"), session = try XCTUnwrap(view.session)
        XCTAssertTrue(session.run(.heading(2)))
        XCTAssertEqual(view.string, "+ ## Tide\n\t- Kelp\n\nShore")
        try await assert("Kelp", shown: false, in: view, "still shut")
        try await assert("Shore", shown: true, in: view, "nothing past it")
    }

    /// The arrows go from a folded title past its lines, which stay folded.
    func testTheArrowsPassAFoldedSection() async throws {
        let down = #selector(NSResponder.moveDown(_:)), up = #selector(NSResponder.moveUp(_:))
        let right = #selector(NSResponder.moveRight(_:)), left = #selector(NSResponder.moveLeft(_:))
        for (before, key, line) in [
            ("+ Tide|\n\t- Kelp\n\t- Foam\n- Reef", down, "- Reef"), ("+ Tide|\n\t- Kelp\n\t- Foam\n- Reef", right, "- Reef"),
            ("+ Tide\n\t- Kelp\n\t- Foam\n- Re|ef", up, "+ Tide"), ("+ Tide\n\t- Kelp\n\t- Foam\n|- Reef", left, "+ Tide"),
            ("+ Tide\n\t- Kelp\n\t- Foam\n- |Reef", left, "+ Tide"),
            ("+ Tide\n\t- Kelp\n\nRe|ef", up, "+ Tide"), ("+ Tide|\n\t- Kelp", down, "+ Tide"), ("+ Tide|\n\t- Kelp", right, "+ Tide"),
        ] {
            let view = try await editor(before), step = "\(key) on \(before.debugDescription)"
            try await assert("Kelp", shown: false, in: view, step + ", before")
            view.doCommand(by: key)
            let text = view.string as NSString
            XCTAssertEqual(text.substring(with: text.lineRange(for: view.selectedRange())).trimmingCharacters(in: .newlines), line, step)
            try await assert("Kelp", shown: false, in: view, step)
        }
    }

    /// So does Shift with them: a selection never ends in a folded section,
    /// which would open under it.
    func testShiftPassesAFoldedSection() async throws {
        let shiftRight = #selector(NSResponder.moveRightAndModifySelection(_:)), shiftLeft = #selector(NSResponder.moveLeftAndModifySelection(_:))
        for (before, key) in [("+ Tide\n\t- Kelp\n- |Reef", shiftLeft), ("+ Tide|\n\t- Kelp\n- Reef", shiftRight)] {
            let view = try await editor(before), step = "\(key) on \(before.debugDescription)"
            view.doCommand(by: key)
            XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: (view.string as NSString).length), step)
            try await assert("Kelp", shown: false, in: view, step)
        }
    }

    /// A caret put in a folded section (a link to it, an undo) shows it, and
    /// leaving folds it again; a section folded in there still folds.
    func testTheCaretInAFoldedSectionShowsIt() async throws {
        let view = try await editor("|Shore\n\n+ Tide\n\t- Kelp\n\t+ Foam\n\t\t- Reef"), text = view.string as NSString
        for (caret, kelp, reef) in [("Kelp", true, false), ("Shore", false, false), ("Reef", true, true), ("Shore", false, false)] {
            view.setSelectedRange(NSRange(location: text.range(of: caret).location, length: 0))
            try await assert("Kelp", shown: kelp, in: view, "on " + caret)
            try await assert("Reef", shown: reef, in: view, "on " + caret)
            XCTAssertGreaterThan(try XCTUnwrap(view.caretRect()).height, 14, "on " + caret)
        }
    }

    /// The bullet under a folded section deleted key by key: the caret goes up
    /// onto the section's last line, which shows.
    func testDeletingUpIntoAFoldedSectionShowsIt() async throws {
        for before in ["+ Tide\n\t- Kelp\n- |", "+ Tide\n\t- Kelp\n\n|", "+ Tide\n\t- Kelp\n\t- |"] {
            let view = try await editor(before)
            for press in 1...5 where !marked(view).hasSuffix("Kelp|") {
                view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
                try await LiveWindow.live(0.1)
                XCTAssertGreaterThan(try XCTUnwrap(view.caretRect()).height, 14, "\(before.debugDescription), Backspace \(press): \(marked(view).debugDescription)")
            }
            XCTAssertTrue(marked(view).hasSuffix("Kelp|"), "the caret reaches the hidden line: \(marked(view).debugDescription)")
            try await assert("Kelp", shown: true, in: view, before.debugDescription)
        }
    }

    /// ⌥⌘[ from inside a section folds it and takes the caret to its title;
    /// ⌥⌘] opens it.
    func testFoldingFromInsideASection() async throws {
        for (before, title) in [("+ Tide\n\t- Ke|lp\n- Reef", "+ Tide"), ("## Tide\n\nKe|lp\n\n## Reef", "## Tide")] {
            let view = try await editor(before), session = try XCTUnwrap(view.session), step = before.debugDescription
            if title.hasPrefix("+") {
                // On the child ⌥⌘[ is the child's own: the parent folds by its dot.
                XCTAssertTrue(session.foldBullet(line: (view.string as NSString).lineRange(for: NSRange(location: 0, length: 0)), open: nil), step)
            } else {
                session.fold(at: view.selectedRange().location, open: false)
            }
            XCTAssertEqual(view.selectedRange(), NSRange(location: (title as NSString).length, length: 0), step)
            try await assert("Kelp", shown: false, in: view, step)
            try await assert("Reef", shown: true, in: view, step)
            session.fold(at: 0, open: true)
            try await assert("Kelp", shown: true, in: view, step + ", open")
        }
    }

    /// A folded heading keeps its fold while its words are typed, and shows
    /// its lines once it is no heading.
    func testAFoldedHeadingRenamedOrTurnedIntoText() async throws {
        let view = try await editor("Shore\n\n## Tide|\n\nKelp\n\n## Reef\n\nFoam"), session = try XCTUnwrap(view.session)
        session.fold(at: view.selectedRange().location, open: false)
        try await assert("Kelp", shown: false, in: view, "folded")
        view.insertText("s", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await assert("Kelp", shown: false, in: view, "renamed")
        XCTAssertTrue(session.run(.heading(0)))
        for words in ["Kelp", "Reef", "Foam"] { try await assert(words, shown: true, in: view, "plain text") }
    }

    /// A word marked as misspelt, then folded away or zoomed past: its red
    /// line goes with it, and comes back with it.
    func testAMisspeltWordLeavesNoRedDotWhenItsLineIsHidden() async throws {
        let ways: [(String, String, (EditorSession, Bool) -> Void)] = [
            ("fold", "- Tide|\n\t- Kelpp\n\nShore", { session, hides in session.fold(at: 0, open: !hides) }),
            ("zoom", "- Tide|\n\n- Kelpp\n\nShore", { session, hides in session.zoom(in: hides) }),
        ]
        for (name, before, turn) in ways {
            let view = try await editor(before), session = try XCTUnwrap(view.session)
            view.setSpellingState(NSAttributedString.SpellingState.spelling.rawValue, range: (view.string as NSString).range(of: "Kelpp"))
            try await LiveWindow.live(0.2)
            XCTAssertGreaterThan(try redPixels(under: view), 4, "\(name): the word has its red line")
            turn(session, true)
            try await LiveWindow.live(0.4)
            XCTAssertEqual(try redPixels(under: view), 0, "\(name): nothing red is left on the page")
            turn(session, false)
            try await LiveWindow.live(0.4)
            XCTAssertGreaterThan(try redPixels(under: view), 4, "\(name): shown again, the word has its red line")
        }
    }

    private func redPixels(under view: MacNoteTextView) throws -> Int {
        let page = try XCTUnwrap(view.window?.contentView), picture = try XCTUnwrap(page.bitmapImageRepForCachingDisplay(in: page.bounds))
        page.cacheDisplay(in: page.bounds, to: picture)
        let image = try XCTUnwrap(picture.cgImage), space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let inks = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return stride(from: 0, to: image.width * image.height * 4, by: 4).count { inks[$0] > 150 && inks[$0 + 1] < 140 && inks[$0 + 2] < 140 }
    }
}
