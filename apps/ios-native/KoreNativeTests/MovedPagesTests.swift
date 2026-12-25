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
        try move(harness.path, of: harness.vault, in: store, during: during)
    }

    private func move(_ path: String, of vault: Vault, in store: VaultStore, during: () -> Void = {}) throws {
        let to = vault.url(for: new)
        try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: vault.url(for: path), to: to)
        var isOver = false
        Task { @MainActor in
            await store.follow([Departure(path: path, movedTo: new)])
            isOver = true
        }
        EditorHarness.spin(0.05)
        during()
        let deadline = Date().addingTimeInterval(10)
        while !isOver, Date() < deadline { EditorHarness.spin(0.01) }
        XCTAssertTrue(isOver)
    }

    private func editors(in view: UIView) -> [NoteTextView] {
        (view as? NoteTextView).map { [$0] } ?? view.subviews.flatMap { editors(in: $0) }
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

    /// The page follows as `NoteDestination` has it: another editor, by its
    /// path, in the place of the first.
    func testThePageThereGoesOnFromTheSameCaret() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("moved-pages-\(UUID().uuidString)", isDirectory: true)
        let vault = Vault(root: root), store = VaultStore(vault: vault, id: "moved-pages")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("notes"), withIntermediateDirectories: true)
        try "# Case\n\none\n\nlast".write(to: vault.url(for: "notes/Case.md"), atomically: true, encoding: .utf8)
        let place = PagePlace(path: "notes/Case.md")
        let host = UIHostingController(rootView: FollowingPage(place: place, vault: vault))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            try? FileManager.default.removeItem(at: root)
        }
        host.view.layoutIfNeeded()
        EditorHarness.spin(0.1)
        let first = try XCTUnwrap(EditorHarness.find(in: host.view))
        XCTAssertTrue(first.becomeFirstResponder())
        first.selectedRange = NSRange(location: 11, length: 0)
        first.insertText(" two")
        try move(place.path, of: vault, in: store)
        // Typed after the move, before the new page is up.
        first.insertText("!")

        place.path = new
        let deadline = Date().addingTimeInterval(5)
        var pages: [NoteTextView] = []
        repeat {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            EditorHarness.spin(0.05)
            pages = editors(in: host.view)
        } while !pages.contains { $0 !== first } && Date() < deadline
        // The first may still be leaving: what counts is the page that came.
        let view = try XCTUnwrap(pages.first { $0 !== first }, "no other page: \(pages.count) here, the first has the keyboard: \(first.isFirstResponder)")
        EditorHarness.spin(0.5)
        XCTAssertEqual(editors(in: host.view).count, 1, "the first page is gone")
        XCTAssertEqual(view.textStorage.string, "# Case\n\none two!\n\nlast")
        XCTAssertEqual(view.selectedRange, NSRange(location: 16, length: 0))
        XCTAssertTrue(view.isFirstResponder, "the keyboard stays")
        XCTAssertEqual(try? vault.read(new), "# Case\n\none two!\n\nlast")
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

@MainActor @Observable
private final class PagePlace {
    var path: String
    init(path: String) { self.path = path }
}

private struct FollowingPage: View {
    let place: PagePlace
    let vault: Vault

    var body: some View {
        NoteEditor(path: place.path, vault: vault, folder: "notes", backlinks: [], onSaved: { _, _ in })
            .id(place.path)
    }
}
