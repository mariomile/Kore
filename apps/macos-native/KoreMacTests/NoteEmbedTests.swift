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
