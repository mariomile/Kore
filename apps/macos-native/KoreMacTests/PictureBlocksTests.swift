import AppKit
import XCTest
@testable import Kore_Native

/// Pictures are solid blocks (Tauri's image nodes): several on one line all
/// draw, the caret never stops inside one, Backspace selects before it
/// deletes, and words typed after them start a line of their own.
@MainActor final class PictureBlocksTests: XCTestCase {
    static let note = "### Linear\n\n![[a.png]]![[Pasted image 2.png]]\nwords"

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("kore-pictures-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, size) in [("a.png", CGSize(width: 400, height: 200)), ("Pasted image 2.png", CGSize(width: 1600, height: 900))] {
            try png(size).write(to: folder.appendingPathComponent(name))
        }
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func png(_ size: CGSize) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    private func range(_ needle: String) -> NSRange { (Self.note as NSString).range(of: needle) }

    /// The note in a text view styled as the editor styles it.
    private func view(selected: NSRange) -> (MacNoteTextView, MacMarkdownStyler) {
        let styler = MacMarkdownStyler()
        styler.imageURL = { [folder] in folder?.appendingPathComponent($0) }
        let view = MacNoteTextView(usingTextLayoutManager: true)
        view.isRichText = false
        view.allowsUndo = true
        view.textStorage?.delegate = styler
        view.string = Self.note as String
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        view.setSelectedRange(selected)
        return (view, styler)
    }

    func testBothPicturesOfALineAreDrawnAndTheirSyntaxIsHidden() throws {
        let (view, _) = view(selected: NSRange(location: 0, length: 0))
        let storage = try XCTUnwrap(view.textStorage)
        let line = range("![[a.png]]![[Pasted image 2.png]]")
        let embed = try XCTUnwrap(storage.attribute(.macImage, at: line.location, effectiveRange: nil) as? MacImageEmbed)
        XCTAssertTrue(embed.stacked)
        XCTAssertEqual(embed.pictures.map(\.source), ["a.png", "Pasted image 2.png"])
        XCTAssertEqual(embed.pictures[1].offset, range("![[Pasted").location - line.location)
        XCTAssertEqual(embed.pictures[0].size, CGSize(width: 400, height: 200), "a small picture keeps its own size")
        XCTAssertLessThanOrEqual(embed.pictures[1].size.width, MacTokens.readingWidth, "a wide one fits the column")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: line.location + 3, effectiveRange: nil) as? NSColor, .clear, "no raw `![[` text")
    }

    /// The room a source takes, from its first line to the words after it,
    /// opening the note or further down it.
    private func room(_ source: String, below intro: String) throws -> CGFloat {
        let styler = MacMarkdownStyler()
        styler.titleFromFirstHeading = false
        styler.imageURL = { [folder] in folder?.appendingPathComponent($0) }
        let view = MacNoteTextView(usingTextLayoutManager: true)
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 900)
        // The page is laid out only in a window.
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        let layoutDelegate = MacEditorLayout()
        // Both are held weakly by the text.
        defer { withExtendedLifetime((styler, layoutDelegate, window)) {} }
        layoutDelegate.host = view
        view.textLayoutManager?.delegate = layoutDelegate
        view.textStorage?.delegate = styler
        view.string = intro + source + "\n\nafter\n"
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let layout = try XCTUnwrap(view.textLayoutManager), content = try XCTUnwrap(layout.textContentManager)
        layout.ensureLayout(for: layout.documentRange)
        func fragment(_ offset: Int) throws -> NSTextLayoutFragment {
            let place = try XCTUnwrap(content.location(content.documentRange.location, offsetBy: offset))
            return try XCTUnwrap(layout.textLayoutFragment(for: place))
        }
        let opening = try fragment((intro as NSString).length)
        // The text starts lower on the page by the room its first line draws in.
        let page = view.textContainerOrigin.y, top = MacTokens.space6 - 0.5
        XCTAssertGreaterThanOrEqual(page + opening.drawnFrame.minY, top, "nothing is drawn over what is above the text")
        if let picture = (opening as? MacImageFragment)?.boxes.first {
            XCTAssertGreaterThanOrEqual(page + picture.minY + opening.layoutFragmentFrame.minY, top, "the picture is inside the page")
            let middle = CGPoint(x: view.textContainerOrigin.x + picture.midX, y: page + picture.midY + opening.layoutFragmentFrame.minY)
            XCTAssertEqual(view.picture(at: middle)?.source, "a.png", "a click finds the picture")
        }
        return try fragment((view.string as NSString).range(of: "after").location).layoutFragmentFrame.minY - opening.drawnFrame.minY
    }

    /// TextKit drops the space before a first paragraph: a picture there was
    /// drawn over the title, with no room of its own.
    func testABlockTakesTheSameRoomOnTheFirstLine() throws {
        for source in ["![[a.png]]", "> [!note] Title\n> Words.", "```\ncode\n```", "| a | b |\n| --- | --- |\n| 1 | 2 |"] {
            XCTAssertEqual(try room(source, below: ""), try room(source, below: "before\n\n"), accuracy: 1, source)
        }
    }

    func testTheCaretNeverStopsInsideAPicture() {
        let line = range("![[a.png]]![[Pasted image 2.png]]")
        let (view, _) = view(selected: NSRange(location: 0, length: 0))
        // A click inside the hidden syntax lands at the line's one stop.
        view.setSelectedRange(NSRange(location: line.location + 4, length: 0))
        XCTAssertEqual(view.selectedRange(), NSRange(location: NSMaxRange(line), length: 0))
        // ← from that stop selects the last picture whole, and it wears the ring.
        view.setSelectedRange(NSRange(location: NSMaxRange(line) - 1, length: 0))
        XCTAssertEqual(view.selectedRange(), range("![[Pasted image 2.png]]"))
        XCTAssertEqual(view.selectedPicture, range("![[Pasted image 2.png]]"))
        // The ring alone: the text highlight drew a grey strip under it.
        XCTAssertEqual(view.selectedTextAttributes[.backgroundColor] as? NSColor, .clear)
        view.setSelectedRange(range("words"))
        XCTAssertNotEqual(view.selectedTextAttributes[.backgroundColor] as? NSColor, .clear)
    }

    func testBackspaceSelectsThePictureThenDeletesIt() {
        let line = range("![[a.png]]![[Pasted image 2.png]]")
        let (view, _) = view(selected: NSRange(location: NSMaxRange(line), length: 0))
        view.deleteBackward(nil)
        XCTAssertEqual(view.string, Self.note as String, "the first Backspace only selects")
        XCTAssertEqual(view.selectedRange(), range("![[Pasted image 2.png]]"))
        view.deleteBackward(nil)
        XCTAssertEqual(view.string, "### Linear\n\n![[a.png]]\nwords")
    }

    func testWordsTypedAfterThePicturesStartTheirOwnLine() {
        let line = range("![[a.png]]![[Pasted image 2.png]]")
        let (view, _) = view(selected: NSRange(location: NSMaxRange(line), length: 0))
        view.insertText("x", replacementRange: view.selectedRange())
        XCTAssertEqual(view.string, "### Linear\n\n![[a.png]]![[Pasted image 2.png]]\nx\nwords")
    }

    func testReturnOnASelectedPictureOpensIt() {
        let (view, _) = view(selected: range("![[a.png]]"))
        var opened: String?
        view.onOpenPicture = { opened = $0 }
        view.insertNewline(nil)
        XCTAssertEqual(opened, "a.png")
        XCTAssertEqual(view.string, Self.note as String, "Return opens, it does not split the line")
    }

    /// The note in a window 700 points wide, laid out as the editor does.
    private func laidOut(_ note: String, selected: String, _ check: (MacNoteTextView, MacMarkdownStyler) throws -> Void) throws {
        let styler = MacMarkdownStyler(), layoutDelegate = MacEditorLayout()
        styler.imageURL = { [folder] in folder?.appendingPathComponent($0) }
        let view = MacNoteTextView(usingTextLayoutManager: true)
        view.isRichText = false
        view.allowsUndo = true
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 900)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        layoutDelegate.host = view
        view.textLayoutManager?.delegate = layoutDelegate
        view.textStorage?.delegate = styler
        view.string = note
        styler.setColumnWidth(600, in: try XCTUnwrap(view.textStorage))
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        view.setSelectedRange((note as NSString).range(of: selected))
        try withExtendedLifetime((layoutDelegate, window)) { try check(view, styler) }
    }

    private func width(_ source: String, in view: MacNoteTextView) throws -> CGFloat {
        let storage = try XCTUnwrap(view.textStorage), at = (view.string as NSString).range(of: source).location
        let line = (view.string as NSString).paragraphRange(for: NSRange(location: at, length: 0))
        let embed = try XCTUnwrap(storage.attribute(.macImage, at: line.location, effectiveRange: nil) as? MacImageEmbed)
        return try XCTUnwrap(embed.pictures.first { $0.source == source }).size.width
    }

    func testPullingTheEdgeResizesThePictureAndWritesItOnRelease() throws {
        let note = "Title\n\n![[a.png]]![[Pasted image 2.png|The lake]]\nwords"
        try laidOut(note, selected: "![[Pasted image 2.png|The lake]]") { view, styler in
            XCTAssertEqual(try width("Pasted image 2.png", in: view), 600)
            let left = view.textContainerOrigin.x + (view.textContainer?.lineFragmentPadding ?? 0)
            view.pullPicture(to: left + 420)
            XCTAssertEqual(try width("Pasted image 2.png", in: view), 420, "it follows the pointer")
            XCTAssertEqual(try width("a.png", in: view), 400, "the one beside it stays")
            XCTAssertEqual(view.string, note, "the text waits for the release")
            view.pullPicture(to: left + 306)
            XCTAssertEqual(try width("Pasted image 2.png", in: view), 300, "it rests at half the column")
            view.pullPicture(to: nil)
            let sized = "![[Pasted image 2.png|The lake|300]]"
            XCTAssertEqual(view.string, note.replacingOccurrences(of: "![[Pasted image 2.png|The lake]]", with: sized))
            XCTAssertEqual(try width("Pasted image 2.png", in: view), 300)
            XCTAssertNil(styler.stretched)
            XCTAssertEqual(view.selectedPicture, (view.string as NSString).range(of: sized), "it stays selected")
            view.undoManager?.undo()
            XCTAssertEqual(view.string, note, "one step of Undo")
            XCTAssertEqual(try width("Pasted image 2.png", in: view), 600)
        }
    }

    /// The picture is no longer selected when the pointer lets go (the note
    /// changed, a click elsewhere): it is back as its embed says.
    func testAPictureLetGoWhileNotSelectedIsAsItWas() throws {
        let note = "Title\n\n![[a.png]]\nwords"
        try laidOut(note, selected: "![[a.png]]") { view, styler in
            view.pullPicture(to: view.textContainerOrigin.x + 200)
            XCTAssertLessThan(try width("a.png", in: view), 400)
            view.setSelectedRange(NSRange(location: 0, length: 0))
            view.pullPicture(to: nil)
            XCTAssertNil(styler.stretched)
            XCTAssertEqual(try width("a.png", in: view), 400)
            XCTAssertEqual(view.string, note)
        }
    }

    func testAPictureBackAtItsOwnWidthNamesNone() throws {
        try laidOut("Title\n\n![[Pasted image 2.png|200]]\nwords", selected: "![[Pasted image 2.png|200]]") { view, _ in
            view.pullPicture(to: view.textContainerOrigin.x + 900)
            view.pullPicture(to: nil)
            XCTAssertEqual(view.string, "Title\n\n![[Pasted image 2.png]]\nwords")
        }
    }

    func testAPressOnTheHandleWritesNothing() throws {
        try laidOut("Title\n\n![[a.png|900]]\nwords", selected: "![[a.png|900]]") { view, _ in
            view.pullPicture(to: nil)
            XCTAssertEqual(view.string, "Title\n\n![[a.png|900]]\nwords")
            XCTAssertFalse(view.undoManager?.canUndo ?? false)
        }
    }

    func testTheKeysTakeThePictureToItsNextWidth() throws {
        try laidOut("Title\n\n![[a.png]]\nwords", selected: "![[a.png]]") { view, _ in
            for (wider, embed) in [(false, "![[a.png|300]]"), (false, "![[a.png|200]]"), (false, "![[a.png|200]]"), (true, "![[a.png|300]]"), (true, "![[a.png|600]]"), (true, "![[a.png|600]]")] {
                XCTAssertTrue(view.stepPicture(wider: wider))
                XCTAssertEqual(view.string, "Title\n\n\(embed)\nwords")
            }
            view.setSelectedRange(NSRange(location: 0, length: 0))
            XCTAssertFalse(view.stepPicture(wider: false), "the keys are the picture's only while one is selected")
        }
    }

    func testTheThumbnailIsAnnouncedOnceMade() throws {
        let url = folder.appendingPathComponent("a.png")
        let made = expectation(forNotification: MacImages.ready, object: url)
        if MacImages.shared.image(url) != nil { made.fulfill() }
        wait(for: [made], timeout: 5)
        XCTAssertNotNil(MacImages.shared.image(url))
    }
}
