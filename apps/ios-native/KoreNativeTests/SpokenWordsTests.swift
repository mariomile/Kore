import XCTest
@testable import Kore_Native

/// The words of a hold on +: which are sure while they come, and how they go
/// into today's note.
final class SpokenWordsTests: XCTestCase {
    private func heard(_ results: String...) -> SpokenWords {
        results.reduce(into: SpokenWords()) { $0.hear($1) }
    }

    /// Asked before the microphone is: what can't be read counts as private.
    @MainActor func testAPrivateDayIsKnownBeforeItsNoteIsWritten() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "spoken-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileManager.default, vault = Vault(root: root)
        for folder in [".obsidian", "daily", "Templates"] { try files.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true) }
        let note = root.appending(path: "daily/today.md")
        XCTAssertFalse(SpokenNote.isPrivate("daily/today.md", in: vault), "nothing there, no template")
        try #"{"folder":"daily","template":"Templates/Day"}"#.write(to: root.appending(path: ".obsidian/daily-notes.json"), atomically: true, encoding: .utf8)
        try "---\nprivate: true\n---\nMorning\n".write(to: root.appending(path: "Templates/Day.md"), atomically: true, encoding: .utf8)
        XCTAssertTrue(SpokenNote.isPrivate("daily/today.md", in: vault), "its template makes it private")
        try "Open to all.\n".write(to: note, atomically: true, encoding: .utf8)
        XCTAssertFalse(SpokenNote.isPrivate("daily/today.md", in: vault))
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: note.path)
        XCTAssertTrue(SpokenNote.isPrivate("daily/today.md", in: vault), "one that can't be read")
    }

    private func sure(_ words: SpokenWords) -> [String] { words.words.filter(\.isSure).map(\.text) }

    func testAWordIsSureOnceTwoLaterResultsLeftIt() {
        XCTAssertEqual(sure(heard("Call")), [])
        XCTAssertEqual(sure(heard("Call", "Call the")), [])
        XCTAssertEqual(sure(heard("Call", "Call the", "Call the plumber")), ["Call"])
        XCTAssertEqual(sure(heard("Call", "Call the", "Call the plumber", "Call the plumber about")), ["Call", "the"])
    }

    func testAChangedWordAndAllAfterItAreInDoubtAgain() {
        let words = heard("Book", "Book the", "Book the den", "Book the den is", "Book a dentist")
        XCTAssertEqual(words.words.map(\.text), ["Book", "a", "dentist"])
        XCTAssertEqual(sure(words), ["Book"])
    }

    func testTheSameResultAgainSaysNothingNew() {
        XCTAssertEqual(heard("Call the plumber", "Call the plumber", "Call the plumber"), heard("Call the plumber"))
    }

    func testAtTheEndEveryWordSettlesInOrder() {
        var words = heard("Call the plumber")
        XCTAssertTrue(words.settleNext())
        XCTAssertEqual(sure(words), ["Call"])
        while words.settleNext() {}
        XCTAssertEqual(sure(words), ["Call", "the", "plumber"])
        XCTAssertFalse(words.settleNext())
    }

    func testItIsAParagraphOfItsOwnAtTheEndOfTheNote() {
        let words = heard(" Call the plumber. ")
        XCTAssertEqual(words.paragraph(after: "Morning walk.\n"), "\nCall the plumber.\n")
        XCTAssertEqual(words.paragraph(after: "Morning walk.\n\n"), "Call the plumber.\n")
        XCTAssertEqual(words.paragraph(after: nil), "Call the plumber.\n")
        XCTAssertEqual(words.paragraph(after: "\n"), "Call the plumber.\n")
    }

    func testNothingSaidWritesNothing() {
        XCTAssertNil(SpokenWords().paragraph(after: "Morning walk.\n"))
        XCTAssertNil(heard("Call", " ").paragraph(after: nil))
    }
}
