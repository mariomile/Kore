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

    func testAPictureOnTheWebReadsAsTyped() {
        let address = "https://example.org/images/chart.jpg?size=400"
        let note = "See ![Sales chart](\(address)) here"
        let (_, storage) = styled(note)
        XCTAssertEqual(storage.attribute(.macURL, at: at(storage, address), effectiveRange: nil) as? String, address)
        for needle in ["![", "Sales chart"] {
            for key in [NSAttributedString.Key.macURL, .macLink, .macChipLabel, .macMention] {
                XCTAssertNil(storage.attribute(key, at: at(storage, needle), effectiveRange: nil))
            }
            XCTAssertNotEqual(storage.attribute(.foregroundColor, at: at(storage, needle), effectiveRange: nil) as? NSColor, .clear)
        }
        XCTAssertEqual(storage.string, note)
    }

    /// The addresses the rule reads in a line.
    private func addresses(_ line: String) -> [String] {
        InlineLinks.rule.matches(in: line, range: NSRange(line.startIndex..., in: line)).compactMap {
            Range($0.range(at: 3), in: line).map { String(line[$0]) }
        }
    }

    func testAnAddressEndsWhereAReaderExpects() {
        XCTAssertEqual(addresses("[a](https://x.org/Kore_(app)) [b](notes/b)"), ["https://x.org/Kore_(app)", "notes/b"])
        XCTAssertEqual(addresses("[a](https://x.org/foo(bar) and more"), ["https://x.org/foo(bar"])
        XCTAssertEqual(addresses("[a](see (x) and [b](https://x.org))"), ["https://x.org"])
        XCTAssertEqual(addresses("[a](Plan(1) last (2).PDF#page=2)"), ["Plan(1) last (2).PDF#page=2"])
        XCTAssertEqual(addresses("[a](two words) [b]()"), [])
        let picture = "data:image/png;base64," + String(repeating: "A", count: 200_000)
        XCTAssertEqual(addresses("![shot](\(picture)) and [b](https://x.org)"), [picture, "https://x.org"])
    }

    func testAPercentInAPDFsNameIsItsOwn() throws {
        XCTAssertEqual(InlineLinks.pdf("assets/Growth 20% #2.pdf")?.removingPercentEncoding, "assets/Growth 20% #2.pdf")
        XCTAssertEqual(InlineLinks.pdf("assets/Growth%20plan.pdf"), "assets/Growth%20plan.pdf")
        XCTAssertNil(InlineLinks.pdf("https://x.org/plan.pdf"))
    }

    func testAFileElsewhereInTheVaultIsFoundOnceTheNamesAreRead() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Projects"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root.appendingPathComponent("Projects/Report.pdf"))
        let vault = Vault(root: root), read = expectation(description: "names read")
        AttachmentNames.shared.whenRead(root) {
            XCTAssertEqual(vault.attachmentURL("Report.pdf")?.lastPathComponent, "Report.pdf")
            XCTAssertNil(vault.attachmentURL("Missing.pdf"))
            read.fulfill()
        }
        wait(for: [read], timeout: 5)
    }
}
