import SwiftUI
import XCTest
@testable import Kore_Native

/// Another device moves the note that is open here, being typed in: the words
/// go to its new place, nothing stays at the old one, and the page there goes
/// on from the same caret with the keyboard up.
@MainActor
final class MovedPagesTests: XCTestCase {
    private let new = "work/Case.md"

    private func note(_ text: String, path: String = "notes/Case.md", page: Bool = true) -> EditorHarness {
        EditorHarness(raw: text, selection: NSRange(location: (text as NSString).length, length: 0), path: path, page: page)
    }

    /// What sync does on this disk, then what it tells the store.
    private func move(_ harness: EditorHarness, in store: VaultStore, during: () -> Void = {}) throws {
        let to = harness.vault.url(for: new)
        try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: harness.vault.url(for: harness.path), to: to)
        var isOver = false
        Task { @MainActor in
            await store.follow([Departure(path: harness.path, movedTo: new)])
            isOver = true
        }
        EditorHarness.spin(0.05)
        during()
        let deadline = Date().addingTimeInterval(10)
        while !isOver, Date() < deadline { EditorHarness.spin(0.01) }
        XCTAssertTrue(isOver)
    }

    private func read(_ path: String, in harness: EditorHarness) -> String? { try? harness.vault.read(path) }

    func testWordsNotSavedYetGoWithTheNote() throws {
        let harness = note("# Case\n\none")
        defer { harness.tearDown() }
        let store = VaultStore(vault: harness.vault, id: "moved-pages")
        harness.type(" two")
        try move(harness, in: store)
        XCTAssertEqual(read(new, in: harness), "# Case\n\none two")
        XCTAssertNil(read(harness.path, in: harness), "no copy at the old path")
        XCTAssertEqual(store.place(of: harness.path, since: 0), new, "its page goes there")
    }

    /// The save was on its way as the note left: it makes the old file again,
    /// and the words still end where the note is.
    func testASaveUnderWayGoesWithTheNote() throws {
        let harness = note("# Case\n\none")
        defer { harness.tearDown() }
        let store = VaultStore(vault: harness.vault, id: "moved-pages")
        harness.type(" two")
        harness.coordinator.io.suspend()
        harness.coordinator.flush()
        try move(harness, in: store) { harness.coordinator.io.resume() }
        XCTAssertEqual(read(new, in: harness), "# Case\n\none two")
        XCTAssertNil(read(harness.path, in: harness), "no copy at the old path")
    }

    func testThePageThereGoesOnFromTheSameCaret() throws {
        let harness = note("# Case\n\none\n\nlast")
        defer { harness.tearDown() }
        let store = VaultStore(vault: harness.vault, id: "moved-pages")
        harness.caret(11)
        harness.type(" two")
        try move(harness, in: store)
        // Typed after the move, before the new page is up.
        harness.type("!")

        let host = UIHostingController(rootView: NoteEditor(path: new, vault: harness.vault, folder: "work", backlinks: [], onSaved: { _, _ in }))
        harness.window.rootViewController = host
        host.view.layoutIfNeeded()
        EditorHarness.spin(0.3)
        let view = try XCTUnwrap(EditorHarness.find(in: host.view))
        XCTAssertEqual(view.textStorage.string, "# Case\n\none two!\n\nlast")
        XCTAssertEqual(view.selectedRange, NSRange(location: 16, length: 0))
        XCTAssertTrue(view.isFirstResponder, "the keyboard stays")
        XCTAssertEqual(read(new, in: harness), "# Case\n\none two!\n\nlast")
    }

    /// A day's page is about the day: its note went, so it is empty again.
    func testADayThatMovesLeavesItsPageEmpty() throws {
        let harness = note("one", path: "daily/2026-12-24.md", page: false)
        defer { harness.tearDown() }
        let store = VaultStore(vault: harness.vault, id: "moved-pages")
        harness.type(" two")
        try move(harness, in: store)
        EditorHarness.spin(0.3)
        XCTAssertEqual(read(new, in: harness), "one two")
        XCTAssertEqual(NoteEditor.Coordinator.unseeded(harness.text), "")
        harness.type("next")
        harness.save()
        XCTAssertTrue(harness.file.contains("next"), "the day is written again")
        XCTAssertEqual(read(new, in: harness), "one two")
    }

    /// The new page can't be reached by the words: the editor keeps them and tries again.
    func testAPageWhoseWordsAreNotOnDiskStays() throws {
        let harness = note("# Case\n\none")
        let store = VaultStore(vault: harness.vault, id: "moved-pages")
        let folder = harness.vault.url(for: "work").path
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
            harness.tearDown()
        }
        harness.type(" two")
        harness.coordinator.io.suspend()
        try move(harness, in: store) {
            try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
            harness.coordinator.io.resume()
        }
        XCTAssertEqual(store.place(of: harness.path, since: 0), harness.path)
        XCTAssertEqual(harness.text, "# Case\n\none two")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
        harness.coordinator.flush()
        let deadline = Date().addingTimeInterval(5)
        while read(new, in: harness) != "# Case\n\none two", Date() < deadline { EditorHarness.spin(0.02) }
        XCTAssertEqual(read(new, in: harness), "# Case\n\none two")
    }
}
