import AppKit
import XCTest
@testable import Kore_Native

/// What the window's pages become when their note, file or folder moves, or
/// when another device or app takes it: no page stays on a path with nothing
/// there, and no word typed is lost.
@MainActor
final class MovedPagesTests: XCTestCase {
    private let old = MacRoute.note("Notes/Old.md")
    private let new = MacRoute.note("Notes/New.md")

    func testEveryPageGoesOnWithWhatMoved() {
        let place = { (route: MacRoute) in route.after([Departure(path: "Notes", movedTo: "Work/Notes")]) }
        XCTAssertEqual(place(.folder("Notes")), .folder("Work/Notes"))
        XCTAssertEqual(place(.note("Notes/Old.md")), .note("Work/Notes/Old.md"))
        XCTAssertEqual(place(.base("Notes/Plan.base", "Board")), .base("Work/Notes/Plan.base", "Board"))
        XCTAssertEqual(place(.similar("Notes/Old.md")), .similar("Work/Notes/Old.md"))
        XCTAssertEqual(place(.note("Notes two/Kept.md")), .note("Notes two/Kept.md"))
        XCTAssertEqual(place(.tasks), .tasks)
    }

    func testBackForwardPanesAndClosedTabsLeadToTheNewPlace() {
        let session = MacSession()
        session.go(old)
        session.go(.tasks)
        session.newTab(old)
        session.newTab(old)
        session.tabs.close(session.tabs.all[2].id)
        session.follow(from: "Notes/Old.md", to: "Notes/New.md")
        XCTAssertEqual(session.tabs.all[0].back, [.today, new])
        XCTAssertEqual(session.tabs.all[0].route, .tasks, "the page in front of it stays")
        XCTAssertEqual(session.tabs.all[1].route, new)
        XCTAssertEqual(session.tabs.closed.map(\.tab.route), [new])
        XCTAssertEqual(session.departures, [Departure(path: "Notes/Old.md", movedTo: "Notes/New.md")])
    }

    func testARenameIsNoStepBack() {
        let session = MacSession()
        session.go(old)
        session.follow(from: "Notes/Old.md", to: "Notes/New.md")
        XCTAssertEqual(session.route, new)
        XCTAssertEqual(session.tabs.all[0].back, [.today], "Back never leads to the old name")
    }

    func testAPageFollowsANoteThatMovesTwiceAndGoes() {
        let twice = [Departure(path: "Notes/Old.md", movedTo: "Notes/New.md"), Departure(path: "Notes", movedTo: "Work")]
        XCTAssertEqual(old.after(twice), .note("Work/New.md"))
        XCTAssertNil(old.after(twice + [Departure(path: "Work/New.md")]))
    }

    func testANoteTakenElsewhereClosesAndOneThatMovedIsFollowed() async throws {
        let store = try store(with: ["Notes/New.md": "# New\n"])
        let left = await store.gone(among: [
            Departure(path: "Gone.md"), Departure(path: "Notes/Old.md", movedTo: "Notes/New.md"),
            Departure(path: "Lost.md", movedTo: "Nowhere.md"), Departure(path: "Notes/New.md"),
        ])
        XCTAssertEqual(left, [Departure(path: "Gone.md"), Departure(path: "Notes/Old.md", movedTo: "Notes/New.md"), Departure(path: "Lost.md")],
                       "a note that is there stays, and one that moved to nothing is gone")
        let session = MacSession()
        session.go(.note("Gone.md"))
        session.newTab(old)
        session.apply(left)
        XCTAssertEqual(session.tabs.all.map(\.route), [.today, new])
    }

    /// A page about a file or a folder closes too, unless a note in the
    /// folder still had words to save: they make it again.
    func testAFolderTakenElsewhereClosesUnlessItsNoteHasWordsLeft() async throws {
        let store = try store(with: ["Trips/Typed.md": "# Typed\n", "Boards/Plan.canvas": "{}", "Kept.canvas": "{}"])
        let typed = editor(on: "Trips/Typed.md", in: store.vault)
        try beforeAnySave {
            typed.text.insertText("Late words\n", replacementRange: NSRange(location: 8, length: 0))
            for name in ["Trips", "Boards"] { try FileManager.default.removeItem(at: store.vault.url(for: name)) }
        }

        let gone = await store.gone(among: ["Trips", "Boards", "Boards/Plan.canvas", "Kept.canvas"].map { Departure(path: $0) })
        XCTAssertEqual(gone.map(\.path), ["Boards", "Boards/Plan.canvas"])
        XCTAssertEqual(try store.vault.read("Trips/Typed.md"), "# Typed\nLate words\n")
        withExtendedLifetime(typed) {}
    }

    /// The note was deleted by another device in the moment between a key and
    /// its save: the words are written, and the note is not gone.
    func testWordsNotSavedYetBringADeletedNoteBack() async throws {
        let store = try store(with: ["Typed.md": "# Typed\n", "Read.md": "# Read\n"])
        let typed = editor(on: "Typed.md", in: store.vault), read = editor(on: "Read.md", in: store.vault)
        try beforeAnySave {
            typed.text.insertText("Late words\n", replacementRange: NSRange(location: 8, length: 0))
            for name in ["Typed.md", "Read.md"] { try FileManager.default.removeItem(at: store.vault.url(for: name)) }
        }

        let gone = await store.gone(among: [Departure(path: "Typed.md"), Departure(path: "Read.md")])
        XCTAssertEqual(gone, [Departure(path: "Read.md")], "only the note with nothing left to save")
        XCTAssertEqual(try store.vault.read("Typed.md"), "# Typed\nLate words\n")
        withExtendedLifetime((typed, read)) {}
    }

    /// Typed while this app renames the note, or after another device moved
    /// it: the words are in the note where it is now, and nothing is written
    /// at the old name.
    func testWordsTypedWhileANoteMovesGoWithIt() async throws {
        let store = try store(with: ["Old.md": "# Trip\n", "Far.md": "# Far\n"])
        let here = editor(on: "Old.md", in: store.vault), far = editor(on: "Far.md", in: store.vault)
        NotificationCenter.default.post(name: .koreRetireEditor, object: "Old.md")
        try beforeAnySave {
            here.text.insertText("Typed meanwhile\n", replacementRange: NSRange(location: 7, length: 0))
            far.text.insertText("Typed too\n", replacementRange: NSRange(location: 6, length: 0))
            try FileManager.default.moveItem(at: store.vault.url(for: "Old.md"), to: store.vault.url(for: "New.md"))
            try FileManager.default.moveItem(at: store.vault.url(for: "Far.md"), to: store.vault.url(for: "Near.md"))
        }

        MacSession().apply([Departure(path: "Old.md", movedTo: "New.md"), Departure(path: "Far.md", movedTo: "Near.md")])
        for name in ["New.md", "Near.md"] { _ = await store.settle(name) }
        XCTAssertEqual(try store.vault.read("New.md"), "# Trip\nTyped meanwhile\n")
        XCTAssertEqual(try store.vault.read("Near.md"), "# Far\nTyped too\n")
        XCTAssertFalse(store.exists("Old.md") || store.exists("Far.md"))
        withExtendedLifetime((here, far)) {}
    }

    /// A save was on its way as another device moved the note, and changed
    /// it: it makes the old file again, its words go on to the note where it
    /// is now, and no copy stays behind.
    func testASaveUnderWayAsItsNoteMovesGoesWithIt() async throws {
        let store = try store(with: ["Far.md": "# Far\n"])
        let far = editor(on: "Far.md", in: store.vault)
        try beforeAnySave {
            far.text.insertText("Typed too\n", replacementRange: NSRange(location: 6, length: 0))
            far.session.flush()
            XCTAssertGreaterThan(far.session.saving, 0)
            try FileManager.default.removeItem(at: store.vault.url(for: "Far.md"))
            try "Theirs\n# Far\n".write(to: store.vault.url(for: "Near.md"), atomically: true, encoding: .utf8)
        }

        let left = [Departure(path: "Far.md", movedTo: "Near.md")]
        let gone = await store.gone(among: left)
        XCTAssertTrue(store.exists("Far.md"), "its words are on disk all the while")
        XCTAssertEqual(gone, left, "the page follows all the same")
        MacSession().apply(gone)
        _ = await store.settle("Near.md")
        XCTAssertEqual(try store.vault.read("Near.md"), "Theirs\n# Far\nTyped too\n")
        XCTAssertFalse(store.exists("Far.md"))
        withExtendedLifetime(far) {}
    }

    /// A property's value is typed in a field of its own, not in the text: it
    /// goes into its note, and into no other, before the page gives way.
    func testAPropertyBeingTypedGoesWithItsNote() async throws {
        let store = try store(with: ["Trip.md": "# Trip\n", "Far.md": "# Far\n"])
        let trip = editor(on: "Trip.md", in: store.vault), far = editor(on: "Far.md", in: store.vault)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        trip.text.addSubview(field)
        window.contentView = trip.text
        XCTAssertTrue(window.makeFirstResponder(field))
        var city = "Rome"
        PropertyDraft.open = PropertyDraft(id: UUID(), write: { trip.session.rewrite { NoteText.settingFrontmatter($0, key: "city", value: city) } }, drop: {})
        defer { PropertyDraft.open = nil }

        _ = await store.settle("Far.md")
        XCTAssertFalse(trip.text.string.contains("city"), "another note's page leaves the field alone")
        _ = await store.settle("Trip.md")
        XCTAssertTrue(try store.vault.read("Trip.md").contains("city: Rome"), "on disk once it settled")

        city = "Lisbon"
        try FileManager.default.moveItem(at: store.vault.url(for: "Trip.md"), to: store.vault.url(for: "Away.md"))
        MacSession().apply([Departure(path: "Trip.md", movedTo: "Away.md")])
        _ = await store.settle("Away.md")
        XCTAssertTrue(try store.vault.read("Away.md").contains("city: Lisbon"), "where the note is now")
        XCTAssertFalse(store.exists("Trip.md"), "nothing is written at the old name")
        withExtendedLifetime((window, far)) {}
    }

    /// The daily stream stays when one of its days is deleted: that day is
    /// empty and saves again, and the day being typed in keeps its words.
    func testADeletedDayIsEmptyAndSavesAgain() async throws {
        let store = try store(with: ["One.md": "Old day\n", "Two.md": ""])
        let one = editor(on: "One.md", in: store.vault), two = editor(on: "Two.md", in: store.vault)
        two.text.insertText("Still typing", replacementRange: NSRange(location: 0, length: (two.text.string as NSString).length))
        try FileManager.default.removeItem(at: store.vault.url(for: "One.md"))
        EditorSession.apply([Departure(path: "One.md")]) { _ in true }
        XCTAssertFalse(one.text.string.contains("Old day"))
        XCTAssertEqual(two.text.string, "Still typing")

        one.text.insertText("New day", replacementRange: NSRange(location: 0, length: (one.text.string as NSString).length))
        _ = await store.settle("One.md")
        XCTAssertEqual(try store.vault.read("One.md"), "New day")
        withExtendedLifetime(two) {}
    }

    /// Runs `body` with the disk's side of every save held back, so what it
    /// types is not saved before it moves or deletes the file.
    private func beforeAnySave(_ body: () throws -> Void) rethrows {
        EditorSession.saves.suspend()
        defer { EditorSession.saves.resume() }
        try body()
    }

    private func editor(on path: String, in vault: Vault) -> (session: EditorSession, text: MacNoteTextView) {
        let session = EditorSession(path: path, vault: vault)
        let text = MacNoteTextView(usingTextLayoutManager: true)
        text.delegate = session
        session.textView = text
        session.load()
        return (session, text)
    }

    private func store(with files: [String: String]) throws -> VaultStore {
        let root = FileManager.default.temporaryDirectory.appending(path: "moved-pages-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for (name, text) in files {
            let file = root.appending(path: name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        return VaultStore(vault: Vault(root: root), id: UUID().uuidString)
    }
}
