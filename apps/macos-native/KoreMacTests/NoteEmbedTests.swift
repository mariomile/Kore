import AppKit
import XCTest
@testable import Kore_Native

/// The `![[Note]]` embeds a note draws under its editor (EmbedSyntax.noteEmbeds),
/// as core's parseNoteTransclusions finds them for Tauri.
final class NoteEmbedTests: XCTestCase {
    private typealias Embed = EmbedSyntax.NoteEmbed

    func testFindsNotesSectionsAndBlocksInOrder() {
        let body = "Intro ![[Plan]] inline\n\n![[Project Alpha#Goals|the goals]]\n- ![[Log#^abc123]]\n"
        XCTAssertEqual(EmbedSyntax.noteEmbeds(in: body), [
            Embed(target: "Plan", heading: nil),
            Embed(target: "Project Alpha", heading: "Goals"),
            Embed(target: "Log", heading: "^abc123"),
        ])
    }

    func testSkipsPicturesFilesAndCode() {
        let body = "![[photo.png]] ![[report.pdf]]\n`![[Inline]]`\n```\n![[Fenced]]\n```\n![[Kept]]"
        XCTAssertEqual(EmbedSyntax.noteEmbeds(in: body), [Embed(target: "Kept", heading: nil)])
        XCTAssertEqual(EmbedSyntax.noteEmbeds(in: "no embeds, [[a link]] only"), [])
    }

    func testCardShowsTheSectionUnderItsHeading() {
        let source = "---\ntype: plan\n---\n# Plan\n\n## Goals\nShip it ^g1\n\n## Later\nRest"
        XCTAssertEqual(EmbedSyntax.transclusion(source, heading: "goals"), "## Goals\nShip it")
        XCTAssertEqual(EmbedSyntax.transclusion(source, heading: "^g1"), "Ship it")
        XCTAssertNil(EmbedSyntax.transclusion(source, heading: "Missing"))
    }
}

/// A line that is one `![[Note]]` reads as the note in place (the iPhone's
/// styleEmbedLine): the line keeps the card's room with its text hidden; the
/// caret on it shows the line as typed, small and muted, over the card.
@MainActor final class NoteEmbedInPlaceTests: XCTestCase {
    private let note = "# Atlas\n\nWho runs design:\n![[Ada Lovelace]]\n\nNext steps by Friday.\n\nInline ![[Ada Lovelace]] stays text.\n"

    private func styled(_ text: String) -> (MacMarkdownStyler, NSTextStorage) {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage()
        storage.delegate = styler
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: text)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return (styler, storage)
    }

    private func at(_ storage: NSTextStorage, _ needle: String) -> Int { (storage.string as NSString).range(of: needle).location }

    private func block(_ storage: NSTextStorage, at needle: String) -> MacEmbedBlock? {
        storage.attribute(.macEmbed, at: at(storage, needle), effectiveRange: nil) as? MacEmbedBlock
    }

    func testAnEmbedLineIsANoteCardWithItsTextHidden() throws {
        let (_, storage) = styled(note)
        let card = try XCTUnwrap(block(storage, at: "![[Ada"))
        guard case .note(let embed) = card.kind else { return XCTFail("a note card") }
        XCTAssertEqual(embed, EmbedSyntax.NoteEmbed(target: "Ada Lovelace", heading: nil))
        let style = try XCTUnwrap(storage.attribute(.paragraphStyle, at: at(storage, "![[Ada"), effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(style.minimumLineHeight, card.height, "the line keeps the card's room")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: at(storage, "![[Ada"), effectiveRange: nil) as? NSColor, .clear)
        XCTAssertNil(block(storage, at: "Inline"), "an embed inside a sentence stays text")
        XCTAssertNil(block(storage, at: "Next steps"))
    }

    func testTheSameNoteEmbeddedTwiceIsTwoCards() throws {
        let (_, storage) = styled("# Atlas\n\n![[Ada Lovelace]]\n\nbetween\n\n![[Ada Lovelace|her]]\n")
        let first = try XCTUnwrap(block(storage, at: "![[Ada Lovelace]]"))
        let second = try XCTUnwrap(block(storage, at: "![[Ada Lovelace|her]]"))
        XCTAssertFalse(first === second, "each line keeps its own card")
        // One more, above both: still a card each.
        storage.replaceCharacters(in: NSRange(location: at(storage, "\n![[Ada"), length: 0), with: "\n![[Ada Lovelace]]\n")
        var cards: Set<ObjectIdentifier> = []
        storage.enumerateAttribute(.macEmbed, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if let card = value as? MacEmbedBlock { cards.insert(ObjectIdentifier(card)) }
        }
        XCTAssertEqual(cards.count, 3)
    }

    func testTheCaretOnTheLineShowsItsTextOverTheCard() throws {
        let (styler, storage) = styled(note)
        styler.moveCaret(to: at(storage, "![[Ada") + 3, in: storage)
        let card = try XCTUnwrap(block(storage, at: "![[Ada"), "the card stays, under the line")
        let style = try XCTUnwrap(storage.attribute(.paragraphStyle, at: at(storage, "![[Ada"), effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertLessThan(style.minimumLineHeight, card.height, "the line is a line of text again")
        XCTAssertGreaterThanOrEqual(style.paragraphSpacing, card.height, "with the card's room under it")
        XCTAssertNotEqual(storage.attribute(.foregroundColor, at: at(storage, "![[Ada"), effectiveRange: nil) as? NSColor, .clear)
    }

    func testAMeasuredCardGrowsItsLineKeepingItsCard() throws {
        let (styler, storage) = styled(note)
        let card = try XCTUnwrap(block(storage, at: "![[Ada"))
        styler.embedMeasured(card, height: 187, in: storage)
        XCTAssertTrue(try XCTUnwrap(block(storage, at: "![[Ada")) === card, "the card on screen stays")
        let style = try XCTUnwrap(storage.attribute(.paragraphStyle, at: at(storage, "![[Ada"), effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(style.minimumLineHeight, 187)
    }

    func testPicturesFilesAndBasesAreNotNoteCards() {
        let (_, storage) = styled("# P\n\n![[photo.png]]\n\n![[report.pdf]]\n\n![[Projects.base]]\n")
        for needle in ["![[photo", "![[report", "![[Projects"] {
            if let card = block(storage, at: needle), case .note = card.kind { XCTFail("\(needle) is no note card") }
        }
    }
}
