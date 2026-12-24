import AppKit
import XCTest
@testable import Kore_Native

@MainActor final class AttachmentLinkTests: XCTestCase {
    private func styled(_ note: String) -> (MacMarkdownStyler, NSTextStorage) {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage(string: note)
        storage.delegate = styler
        styler.restyleAll(storage)
        return (styler, storage)
    }

    private func at(_ storage: NSTextStorage, _ needle: String) -> Int {
        (storage.string as NSString).range(of: needle).location
    }

    func testImportedAndEscapedPDFPathsOpenTheSameFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("assets"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        let file = root.appendingPathComponent("assets/Design brief #2 (final).pdf")
        try Data().write(to: file)
        let note = "📎 [Brief](assets/Design brief #2 (final).pdf) and [Copy](assets/Design%20brief%20%232%20%28final%29.pdf#page=2)."
        let (_, storage) = styled(note)
        for label in ["Brief", "Copy"] {
            let target = try XCTUnwrap(storage.attribute(.macLink, at: at(storage, label), effectiveRange: nil) as? String)
            let path = MacSession.linkName(target).bare
            XCTAssertEqual(vault.attachmentURL(path)?.standardizedFileURL, file.standardizedFileURL)
        }
        XCTAssertEqual(storage.attribute(.foregroundColor, at: at(storage, "assets/"), effectiveRange: nil) as? NSColor, .clear)
        XCTAssertEqual(storage.string, note)
    }

    func testCardAndPeekKeepOnlyTheNameOfThePDF() {
        let line = "📎 [Brief](assets/Design brief (2).pdf) and [Map](assets/Site plan.pdf)"
        XCTAssertEqual(String(CardWords.shared.styled(line).characters), "📎 Brief and Map")
        XCTAssertEqual(LinkPeek.plain(line), "📎 Brief and Map")
        XCTAssertEqual(String(CardWords.shared.styled("`" + line + "`").characters), line)
    }

    func testEmbeddedFilesAndCodeDoNotBecomeNoteLinks() {
        let note = "![Embedded](assets/Plan.pdf)\n![Photo](assets/My photo.jpg)\n`[Example](assets/A plan.pdf)`"
        let (_, storage) = styled(note)
        for label in ["Embedded", "Photo", "Example"] {
            XCTAssertNil(storage.attribute(.macLink, at: at(storage, label), effectiveRange: nil))
        }
    }

    func testRemotePicturesInAPrivateNoteAreLinksWithoutPreviews() {
        let address = "https://example.org/images/chart%20one.jpg?size=400"
        let note = "---\nprivate: true\n---\n![rw-book-cover](\(address))\n- ![](\(address))\nSee ![Sales chart](\(address))"
        let (styler, storage) = styled(note)
        XCTAssertFalse(styler.previewsAllowed)
        for label in ["![rw-book-cover]", "![]", "Sales chart"] {
            let start = at(storage, label)
            XCTAssertEqual(storage.attribute(.macURL, at: start, effectiveRange: nil) as? String, address)
            for key in [NSAttributedString.Key.macMention, .macCard, .macImage, .macEmbed] {
                XCTAssertNil(storage.attribute(key, at: start, effectiveRange: nil))
            }
        }
        let cover = at(storage, "![rw-book-cover]")
        XCTAssertEqual(storage.attribute(.macChipLabel, at: cover, effectiveRange: nil) as? String, "Cover image")
        XCTAssertEqual(storage.attribute(.macChipLabel, at: at(storage, "![]"), effectiveRange: nil) as? String, "Image")
        let destination = at(storage, address)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: destination, effectiveRange: nil) as? NSColor, .clear)
        styler.moveCaret(to: destination, in: storage)
        XCTAssertNil(storage.attribute(.macChipLabel, at: cover, effectiveRange: nil))
        XCTAssertNotEqual(storage.attribute(.foregroundColor, at: destination, effectiveRange: nil) as? NSColor, .clear)
        styler.moveCaret(to: nil, in: storage)
        XCTAssertEqual(storage.attribute(.macChipLabel, at: cover, effectiveRange: nil) as? String, "Cover image")
        XCTAssertEqual(storage.string, note)
    }
}
