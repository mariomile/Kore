import XCTest
@testable import Kore_Native

/// The words of a hold on +: which are sure while they come, and how they go
/// into today's note.
final class SpokenWordsTests: XCTestCase {
    private func heard(_ results: String...) -> SpokenWords {
        results.reduce(into: SpokenWords()) { $0.hear($1) }
    }

    /// Asked before the microphone is: what can't be read counts as private.
    func testAPrivateDayIsKnownBeforeItsNoteIsWritten() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "spoken-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileManager.default, vault = Vault(root: root)
        for folder in [".obsidian", "daily", "Templates"] { try files.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true) }
        let note = root.appending(path: "daily/today.md")
        XCTAssertFalse(SpokenWords.isPrivate("daily/today.md", in: vault), "nothing there, no template")
        try #"{"folder":"daily","template":"Templates/Day"}"#.write(to: root.appending(path: ".obsidian/daily-notes.json"), atomically: true, encoding: .utf8)
        try "---\nprivate: true\n---\nMorning\n".write(to: root.appending(path: "Templates/Day.md"), atomically: true, encoding: .utf8)
        XCTAssertTrue(SpokenWords.isPrivate("daily/today.md", in: vault), "its template makes it private")
        try "Open to all.\n".write(to: note, atomically: true, encoding: .utf8)
        XCTAssertFalse(SpokenWords.isPrivate("daily/today.md", in: vault))
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: note.path)
        XCTAssertTrue(SpokenWords.isPrivate("daily/today.md", in: vault), "one that can't be read")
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

    /// Held just before midnight and let go after it: the words are the day's whose note was open.
    /// Leaving the app right then loses none: they are written before anything moves on screen.
    @MainActor
    func testWordsAreTheDaysTheHoldBeganAndWrittenAtOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "spoken-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let script = UserDefaults.standard.string(forKey: "KoreDictationScript")
        UserDefaults.standard.set("Call the plumber about the kitchen tap", forKey: "KoreDictationScript")
        defer {
            UserDefaults.standard.set(script, forKey: "KoreDictationScript")
            VaultIndex.forget(root)
            try? FileManager.default.removeItem(at: root)
        }
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        let yesterday = Date.now.addingTimeInterval(-86_400), spoken = SpokenNote()
        spoken.begin(in: store, on: yesterday) {}
        XCTAssertEqual(spoken.phase, .listening)
        while spoken.heard.words.count < 7 { try await Task.sleep(for: .milliseconds(20)) }
        spoken.end()
        var sure = Set<Int>()
        while spoken.phase == .closing {
            sure.insert(spoken.heard.words.count { $0.isSure })
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertFalse(sure.contains(6), "the note waits for no word to settle on screen")
        let note = root.appending(path: store.daily.path(for: yesterday))
        XCTAssertTrue(try String(contentsOf: note, encoding: .utf8).contains("Call the plumber about the kitchen tap\n"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: store.daily.path(for: .now)).path))
    }

    func testNothingSaidWritesNothing() {
        XCTAssertNil(SpokenWords().paragraph(after: "Morning walk.\n"))
        XCTAssertNil(heard("Call", " ").paragraph(after: nil))
    }
}
