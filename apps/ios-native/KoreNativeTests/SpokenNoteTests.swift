import XCTest
@testable import Kore_Native

/// A hold on + from its first word to the note it is written in.
final class SpokenNoteTests: XCTestCase {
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
}
