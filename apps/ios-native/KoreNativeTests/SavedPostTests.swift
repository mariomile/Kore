import XCTest
@testable import Kore_Native

/// A post saved from X: one card that ends under its last line whatever
/// ends it, its headings read as headings however long it is.
@MainActor
final class SavedPostTests: XCTestCase {
    private let byline = "- ![|40](assets/face.png) **Ada** [@ada](https://x.com/ada) [8 Dec 2026](https://x.com/ada/status/2001) [[X posts]]\n\n"

    /// A vault with one tall picture, and an editor on `text`.
    private func editor(_ text: String) throws -> EditorHarness {
        let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0))
        let assets = h.root.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 700), format: format).pngData { UIColor.white.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 600, height: 700)) }
        try png.write(to: assets.appendingPathComponent("page.png"))
        try png.write(to: assets.appendingPathComponent("face.png"))
        // Found now that they are in the vault.
        NotificationCenter.default.post(name: AttachmentNames.built, object: nil)
        EditorHarness.spin(0.1)
        h.view.fill?.styleAll()
        h.view.layoutIfNeeded()
        h.view.textLayoutManager!.ensureLayout(for: h.view.textLayoutManager!.documentRange)
        return h
    }

    private func fragments(_ h: EditorHarness) -> [MarkerFragment] {
        var out: [MarkerFragment] = []
        let layout = h.view.textLayoutManager!
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout, .ensuresExtraLineFragment]) {
            if let f = $0 as? MarkerFragment { out.append(f) }
            return true
        }
        return out
    }

    func testTheCardEndsUnderItsLastPicture() throws {
        for tail in ["", "\n", "\n\n", "\nAfter it.\n"] {
            let h = try editor(byline + "  > Words of the post.\n  >\n  > ![](assets/page.png)" + tail)
            let last = try XCTUnwrap(fragments(h).last { $0.card?.last == true }, "a card, ending \(tail.debugDescription)")
            let picture = try XCTUnwrap(last.imageFrames.first?.rect, "its picture, ending \(tail.debugDescription)")
            let bottom = last.cardHeight(last.card!)
            XCTAssertGreaterThanOrEqual(bottom, picture.maxY + Tokens.space4 - 1, "the picture sits inside, ending \(tail.debugDescription)")
            XCTAssertLessThanOrEqual(bottom, picture.maxY + Tokens.space4 * 2 + Tokens.space2, "no empty room under it, ending \(tail.debugDescription)")
            h.tearDown()
        }
    }

    /// Sync writes a note before its photos: the open page draws them as they land.
    func testPhotosThatLandAfterTheirNoteDraw() throws {
        let photos = (1...8).map { "x-2133555315786576171-\($0).png" }
        let h = try editor(byline + "  > Words.\n  >\n" + photos.map { "  > ![](assets/\($0))" }.joined(separator: "\n  >\n") + "\n")
        defer { h.tearDown() }
        XCTAssertEqual(fragments(h).filter { $0.card != nil }.flatMap(\.imageFrames).count, 0, "none is here yet")
        let assets = h.root.appendingPathComponent("assets")
        for photo in photos { try FileManager.default.copyItem(at: assets.appendingPathComponent("page.png"), to: assets.appendingPathComponent(photo)) }
        NotificationCenter.default.post(name: .koreFilesChangedOnDisk, object: photos.map { "assets/" + $0 })
        EditorHarness.spin(0.2)
        h.view.fill?.styleAll()
        h.view.textLayoutManager!.ensureLayout(for: h.view.textLayoutManager!.documentRange)
        XCTAssertEqual(fragments(h).filter { $0.card != nil }.flatMap(\.imageFrames).count, 8)
        XCTAssertTrue(h.view.isHidden((h.text as NSString).range(of: "![](assets/x-2133555315786576171-8.png)")), "and no Markdown shows")
    }

    func testHeadingsInALongPost() throws {
        let part = ["  > Words right above.", "  > ### Phase (Grounded Audit)", "  > More words.", "  > #### Shape the Codebase", "  > - one", "  >"]
        let text = byline + Array(repeating: part, count: 150).joined().joined(separator: "\n") + "\n"
        let h = try editor(text)
        let ns = text as NSString, storage = h.view.textStorage
        var found = NSRange(location: 0, length: 0), headings = 0
        while true {
            found = ns.range(of: "###", range: NSRange(location: NSMaxRange(found), length: ns.length - NSMaxRange(found)))
            guard found.location != NSNotFound else { break }
            let line = ns.lineRange(for: found)
            let words = NSMaxRange(line) - 3
            XCTAssertTrue(h.view.isHidden(found), "the marker at \(found.location)")
            let font = try XCTUnwrap(storage.attribute(.font, at: words, effectiveRange: nil) as? UIFont)
            XCTAssertTrue(MarkdownStyler.isHeavy(font), "a heading's face at \(words)")
            XCTAssertNotNil(storage.attribute(.koreCard, at: words, effectiveRange: nil), "in the post's card at \(words)")
            headings += 1
            found = line
        }
        XCTAssertEqual(headings, 300)
        h.tearDown()
    }

    func testHeadingsInAQuoteAndACallout() throws {
        for text in ["> Words\n> ### Inside\n> more\n", "> [!note] Title\n> ### Inside\n> more\n"] {
            let h = try editor(text)
            let at = (text as NSString).range(of: "###").location
            XCTAssertTrue(h.view.isHidden(NSRange(location: at, length: 3)), text)
            XCTAssertTrue(MarkdownStyler.isHeavy(h.view.textStorage.attribute(.font, at: at + 5, effectiveRange: nil) as! UIFont), text)
            h.tearDown()
        }
    }
}
