import AppKit
import XCTest
@testable import Kore_Native

/// The slash menu's card on the Mac: every command in its group, what the lit
/// one makes beside it, and the keys that go from one to the next.
@MainActor
final class SlashCardTests: XCTestCase {
    private var window: NSWindow!
    private var session: EditorSession!
    private var view: MacNoteTextView!

    /// A note in a window `width` wide, the caret on its last, empty line.
    private func open(width: CGFloat = 900, templates: [String: String] = [:]) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-slash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("templates"), withIntermediateDirectories: true)
        for (name, text) in templates { try text.write(to: root.appendingPathComponent("templates/\(name).md"), atomically: true, encoding: .utf8) }
        let vault = Vault(root: root)
        try "# Plan\n\n".write(to: vault.url(for: "Plan.md"), atomically: true, encoding: .utf8)
        session = EditorSession(path: "Plan.md", vault: vault)
        view = MacNoteTextView.make()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.delegate = session
        session.textView = view
        session.slash.textView = view
        view.textLayoutManager?.delegate = session.layout
        session.layout.host = view
        view.textStorage?.delegate = session.styler
        session.load()
        window.setFrameOrigin(NSPoint(x: 60, y: 60))
        window.orderBack(nil)
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        addTeardownBlock { @MainActor [session, window] in
            session?.slash.hide()
            session?.stopWatching()
            window?.close()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func type(_ words: String) { view.insertText(words, replacementRange: view.selectedRange()) }
    private var model: SlashModel { session.slash.model }
    private var lit: SlashCommand? { model.litCommand }
    private var card: NSWindow? { window.childWindows?.first }

    func testABareSlashShowsEveryBlock() throws {
        try open()
        type("/")
        XCTAssertEqual(lit, .heading1)
        XCTAssertTrue(SlashCommand.allCases.allSatisfy(model.commands.contains), "all there is")
        XCTAssertEqual(try XCTUnwrap(card).frame.width, SlashList.width + SlashPreview.width)
    }

    func testTheArrowsWalkTheRowsAndWithOptionTheGroups() throws {
        try open()
        type("/")
        XCTAssertTrue(session.slash.handle(#selector(NSResponder.moveDown(_:)), option: false))
        XCTAssertEqual(lit, .heading2)
        XCTAssertTrue(session.slash.handle(#selector(NSResponder.moveForward(_:)), option: true), "the first half of ⌥↓")
        XCTAssertTrue(session.slash.handle(#selector(NSResponder.moveToEndOfParagraph(_:)), option: true))
        XCTAssertEqual(lit, .todo)
        XCTAssertTrue(session.slash.handle(#selector(NSResponder.moveToBeginningOfParagraph(_:)), option: true))
        XCTAssertEqual(lit, .heading1)
        XCTAssertFalse(session.slash.handle(#selector(NSResponder.moveToBeginningOfParagraph(_:)), option: false), "⌃A is the text's")
        XCTAssertFalse(session.slash.handle(#selector(NSResponder.moveLeft(_:)), option: false), "and so are ← and →")
    }

    func testTheCardStaysInTheWindowAndANarrowOneShowsTheListAlone() throws {
        try open(width: 500)
        type("/")
        let card = try XCTUnwrap(card)
        XCTAssertEqual(card.frame.width, SlashList.width)
        XCTAssertGreaterThanOrEqual(card.frame.minX, window.frame.minX)
        XCTAssertLessThanOrEqual(card.frame.maxX, window.frame.maxX)
    }

    func testTemplatesJoinTheOpenListAndShowTheirText() async throws {
        try open(templates: ["Meeting": "# {{title}}\n\n- [ ] Agenda\n"])
        session.slash.title = { "Plan" }
        type("/")
        // Lit under where they come in: the light stays on it.
        session.slash.handle(#selector(NSResponder.moveUp(_:)), option: false)
        let last = lit
        for _ in 0..<100 where !model.commands.contains(.template("templates/Meeting.md", "{{title}}")) { try await Task.sleep(for: .milliseconds(20)) }
        let place = try XCTUnwrap(model.commands.firstIndex { if case .template = $0 { true } else { false } }, "the templates are listed")
        XCTAssertEqual(lit, last)
        model.lit.light(place)
        XCTAssertEqual(model.templates["templates/Meeting.md"], "# Plan\n\n- [ ] Agenda\n")
    }

    func testATemplateNamedBeforeTheListComesIsFound() throws {
        try open(templates: ["Standup": "# Standup notes\n"])
        type("/")
        type("standup")
        XCTAssertEqual(model.commands, [.template("templates/Standup.md", "Standup notes")])
        XCTAssertNotNil(card)
    }

    func testTheCardKeepsToWhatShowsOfAWindowPastTheScreensEdge() throws {
        try open()
        let screen = try XCTUnwrap(window.screen?.visibleFrame, "needs a screen")
        window.setFrameOrigin(NSPoint(x: screen.maxX - 400, y: window.frame.minY))
        let whole = SlashList.width + SlashPreview.width
        XCTAssertLessThan(whole, window.frame.width)
        XCTAssertFalse(TypedCard.fits(width: whole, in: window), "the window shows 400 points of its \(window.frame.width)")
        XCTAssertTrue(TypedCard.fits(width: 300, in: window))
    }

    /// Without the margins a page leaves around its words.
    func testASampleStartsAtTheCornerAndTakesTheWholeWidth() throws {
        try open()
        let page = SampleText.Page()
        page.frame = NSRect(x: 0, y: 0, width: 220, height: 200)
        view.addSubview(page)
        page.note.string = "See the plan before you start."
        for _ in 0..<5 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let words = try XCTUnwrap(page.note.glyphRect(for: NSRange(location: 0, length: 3))), shown = page.convert(words, from: page.note)
        XCTAssertEqual(shown.minX, 0, accuracy: 1)
        XCTAssertLessThan(shown.minY, 8)
        XCTAssertEqual(page.note.textContainer?.size.width ?? 0, 220, accuracy: 1)
    }

    func testEachCommandSaysWhatItIsForAndShowsIt() {
        for command in SlashCommand.allCases {
            XCTAssertFalse(command.about.isEmpty, "\(command)")
            switch command {
            case .page, .image, .embedLink, .embedHTML: XCTAssertTrue(command.sample.isEmpty, "\(command) is drawn")
            default: XCTAssertFalse(command.sample.isEmpty, "\(command)")
            }
        }
    }
}
