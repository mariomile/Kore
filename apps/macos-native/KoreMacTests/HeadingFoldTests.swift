import AppKit
import XCTest
@testable import Kore_Native

/// A heading folds from its arrow, at the margin, under an item, or as an
/// item's own words (`- ## Plan`), and looks the same in each place.
@MainActor final class HeadingFoldTests: XCTestCase {
    private let styler = MacMarkdownStyler()
    private var root: URL?
    private var editors: NoteEditors?

    override func tearDownWithError() throws {
        editors?.close()
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func styled(_ note: String) -> NSTextStorage {
        styler.titleFromFirstHeading = true
        let storage = NSTextStorage(string: note)
        storage.delegate = styler
        // In one edit, as the editor does: AppKit gives a paragraph the style
        // of its first character after each, here the spaces that nest a line.
        storage.beginEditing()
        styler.restyleAll(storage)
        storage.endEditing()
        return storage
    }

    private func place(_ words: String, _ storage: NSTextStorage) -> Int { (storage.string as NSString).range(of: words).location }

    private func font(_ words: String, _ storage: NSTextStorage) -> NSFont? {
        storage.attribute(.font, at: place(words, storage), effectiveRange: nil) as? NSFont
    }

    private func style(_ words: String, _ storage: NSTextStorage) -> NSParagraphStyle? {
        storage.attribute(.paragraphStyle, at: place(words, storage), effectiveRange: nil) as? NSParagraphStyle
    }

    private func isHidden(_ words: String, _ storage: NSTextStorage) -> Bool {
        let height = style(words, storage)?.maximumLineHeight ?? 0
        return height > 0 && height < 1
    }

    /// Whether the arrow on the line of `words` is shut; nil without one.
    private func arrow(_ words: String, _ storage: NSTextStorage) -> Bool? {
        let line = (storage.string as NSString).lineRange(for: NSRange(location: place(words, storage), length: 0))
        return (storage.attribute(.macFold, at: line.location, effectiveRange: nil) as? MacFoldMark)?.isShut
    }

    private static let note = "# T\n\n## Margin\n\nwords\n\n- item\n\n  ## Inside\n\n  under it\n\n  ### Lower\n\n  deep\n\n- ## Plan\n\n  held\n\n- last\n\n## Alone"

    func testAHeadingLooksTheSameInEveryPlace() {
        let storage = styled(Self.note)
        XCTAssertNotNil(font("Margin", storage))
        XCTAssertEqual(font("Inside", storage), font("Margin", storage))
        XCTAssertEqual(font("Plan", storage), font("Margin", storage))
        XCTAssertEqual(style("Inside", storage)?.headIndent, style("under it", storage)?.headIndent)
        XCTAssertGreaterThan(style("Inside", storage)?.headIndent ?? 0, style("Margin", storage)?.headIndent ?? 0)
        XCTAssertEqual(style("Plan", storage)?.headIndent, style("last", storage)?.headIndent)
    }

    func testOnlyAHeadingWithSomethingUnderItHasAnArrow() {
        let storage = styled(Self.note)
        for words in ["Margin", "Inside", "Lower", "Plan"] { XCTAssertEqual(arrow(words, storage), false, words) }
        for words in ["# T", "item", "last", "Alone"] { XCTAssertNil(arrow(words, storage), words) }
    }

    /// Its arrow comes with the first words that go in under it and leaves
    /// with the last, though only the words change and an empty line stands between.
    func testAHeadingsArrowFollowsWhatGoesInUnderIt() {
        let storage = styled("# T\n\n- item\n\n  ## Inside\n\nwords\n\n> quote")
        XCTAssertNil(arrow("Inside", storage), "it holds nothing yet")
        storage.replaceCharacters(in: NSRange(location: place("words", storage), length: 0), with: "  ")
        XCTAssertEqual(arrow("Inside", storage), false)
        storage.replaceCharacters(in: NSRange(location: place("  words", storage), length: 2), with: "")
        XCTAssertNil(arrow("Inside", storage))
    }

    /// So does a bullet's dot, which folds what it holds.
    func testABulletsDotFollowsWhatGoesInUnderIt() {
        let storage = styled("# T\n\n- item\n\nwords")
        func folds() -> Bool? { (storage.attribute(.macMarker, at: place("- item", storage), effectiveRange: nil) as? MacListMarker)?.foldable }
        XCTAssertEqual(folds(), false)
        storage.replaceCharacters(in: NSRange(location: place("words", storage), length: 0), with: "  ")
        XCTAssertEqual(folds(), true)
        storage.replaceCharacters(in: NSRange(location: place("  words", storage), length: 2), with: "")
        XCTAssertEqual(folds(), false)
    }

    func testAShutHeadingInAnItemEndsWithTheItem() {
        styler.foldedHeadings = ["## Inside"]
        let storage = styled(Self.note)
        XCTAssertEqual(arrow("Inside", storage), true)
        XCTAssertTrue(isHidden("under it", storage) && isHidden("deep", storage))
        XCTAssertFalse(isHidden("Plan", storage) || isHidden("last", storage))
    }

    /// The note in an editor.
    private func editor(_ note: String) throws -> (EditorSession, MacNoteTextView) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("heading-fold-\(UUID().uuidString)")
        self.root = root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let vault = Vault(root: root)
        try note.write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
        let session = EditorSession(path: "Note.md", vault: vault)
        let editors = NoteEditors([session])
        self.editors = editors
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return (session, editors.views[0])
    }

    private func at(_ words: String, _ view: MacNoteTextView) -> Int { (view.string as NSString).range(of: words).location }

    func testTheArrowFoldsAndOpensWhatItIsOn() throws {
        let (_, view) = try editor(Self.note)
        let storage = try XCTUnwrap(view.textStorage)
        view.onToggleFold?(at("  ## Inside", view))
        XCTAssertTrue(isHidden("under it", storage))
        XCTAssertEqual(view.string, Self.note, "a fold is no edit")
        view.onToggleFold?(at("  ## Inside", view))
        XCTAssertFalse(isHidden("under it", storage))
        view.onToggleFold?(at("- ## Plan", view))
        XCTAssertTrue(isHidden("held", storage), "the bullet's own fold")
        XCTAssertTrue(view.string.contains("+ ## Plan"))
    }

    /// Picked with its section shut, a heading takes along what is out of
    /// sight, opens the folded bullet it goes under, and all of it can go back.
    func testAShutHeadingGoesUnderAFoldedBulletWithItsSection() throws {
        let note = "# T\n\n+ item\n\n  held\n\n## Shut\n\nunder it\n\n## Next"
        let (session, view) = try editor(note)
        let storage = try XCTUnwrap(view.textStorage)
        view.onToggleFold?(at("## Shut", view))
        XCTAssertTrue(isHidden("under it", storage))
        view.setSelectedRange(NSRange(location: at("## Shut", view), length: "## Shut\n".utf16.count))
        session.blockMode = true
        view.doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertEqual(view.string.debugDescription, "# T\n\n- item\n\n  held\n\n  ## Shut\n\n  under it\n\n## Next".debugDescription)
        view.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        XCTAssertEqual(view.string.debugDescription, note.replacingOccurrences(of: "+ item", with: "- item").debugDescription)
        view.undoManager?.undo()
        view.undoManager?.undo()
        XCTAssertEqual(view.string.debugDescription, note.debugDescription, "a step each")
    }

    /// What was under a title in the item comes out with it and stays picked.
    func testWhatComesOutStaysPicked() throws {
        let inside = "# T\n\n- item\n\n  ## One\n\n  words\n\n  ## Two\n\nafter"
        let (session, view) = try editor(inside)
        view.setSelectedRange((inside as NSString).range(of: "  ## One\n"))
        session.blockMode = true
        view.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        XCTAssertEqual(view.string.debugDescription, "# T\n\n- item\n\n## One\n\nwords\n\n## Two\n\nafter".debugDescription)
        view.doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertEqual(view.string.debugDescription, inside.debugDescription)
    }
}
