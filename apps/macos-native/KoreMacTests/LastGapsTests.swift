import AppKit
import XCTest
@testable import Kore_Native

/// The rules behind the last things taken over from Tauri: the pages behind
/// an arrow, the days a carried block can go to, and a tagged line's link.
@MainActor
final class LastGapsTests: XCTestCase {
    func testSeveralPagesBackAtOnceKeepTheOnesBetween() {
        var tab = MacTab(route: .today)
        for route in [MacRoute.chat, .tasks, .note("a.md")] { tab.visit(route) }
        tab.goBack(2)
        XCTAssertEqual(tab.route, .chat)
        XCTAssertEqual(tab.back, [.today])
        XCTAssertEqual(tab.forward, [.note("a.md"), .tasks], "the nearest last")
        tab.goForward(2)
        XCTAssertEqual(tab.route, .note("a.md"))
        XCTAssertEqual(tab.back, [.today, .chat, .tasks])
        tab.goBack(9)
        XCTAssertEqual(tab.route, .note("a.md"), "further than the first page goes nowhere")
    }

    func testTheSidebarOffersThisWeekAndTheFourAfter() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Rome"))
        calendar.firstWeekday = 2
        let wednesday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2031, month: 3, day: 26, hour: 15)))
        let days = SidebarDayDrop.comingWeeks(from: wednesday, calendar: calendar).flatMap { $0 }.map { "\(calendar.component(.month, from: $0))/\(calendar.component(.day, from: $0))" }
        XCTAssertEqual(days.count, 35)
        XCTAssertEqual(days.first, "3/24")
        // Past the night the clocks change, every day is still there once.
        XCTAssertEqual(days[6], "3/30")
        XCTAssertEqual(days[7], "3/31")
        XCTAssertEqual(days.last, "4/27")
    }

    func testTheDayUnderThePointerIsItsShareOfTheGrid() {
        let weeks = SidebarDayDrop.comingWeeks(from: .now, calendar: .current)
        let catcher = DayCatcher.Catcher(frame: NSRect(x: 0, y: 0, width: 210, height: 160))
        catcher.weeks = weeks
        XCTAssertEqual(catcher.day(at: NSPoint(x: 1, y: 1)), weeks[0][0])
        XCTAssertEqual(catcher.day(at: NSPoint(x: 209, y: 33)), weeks[1][6])
        XCTAssertEqual(catcher.day(at: NSPoint(x: 95, y: 159)), weeks[4][3])
        XCTAssertNil(catcher.day(at: NSPoint(x: 95, y: 161)))
    }

    func testABlockStaysOnItsOwnDay() {
        let drop = MacDayDrop(), today = Calendar.current.startOfDay(for: .now)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today
        drop.begin(from: .now)
        XCTAssertFalse(drop.aim(at: today))
        XCTAssertFalse(drop.land())
        XCTAssertNil(drop.end())
        drop.begin(from: .now)
        XCTAssertTrue(drop.aim(at: tomorrow))
        XCTAssertTrue(drop.land())
        XCTAssertEqual(drop.end(), tomorrow)
        XCTAssertFalse(drop.active)
        XCTAssertNil(drop.end(), "told once")
    }

    func testATaskComesDueOnTheDayItGoesTo() throws {
        let day = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2031, month: 3, day: 5)))
        let moved = DayMove.block("\t- [ ] Pay the rent [[2031-03-01]]\n\t\t- by bank\n", for: day)
        XCTAssertEqual(moved, "- [ ] Pay the rent [[2031-03-05]]\n\t- by bank\n")
        XCTAssertEqual(DayMove.block("Just words", for: day), "Just words\n")
        XCTAssertEqual(DayMove.words(of: "- [ ] Pay the rent\n\t- by bank"), "Pay the rent")
    }

    /// The day's own editor is open in the same window: it reloads as the
    /// block lands and leaves, and Undo still brings the block back.
    func testUndoOfADropBringsTheBlockBackWithTheDayOpenBeside() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("day-drop-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        let day = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2031, month: 3, day: 5)))
        let daily = vault.naming.daily.path(for: day)
        try FileManager.default.createDirectory(at: vault.url(for: daily).deletingLastPathComponent(), withIntermediateDirectories: true)
        try "Already here.\n".write(to: vault.url(for: daily), atomically: true, encoding: .utf8)
        try "Pay the rent\n\nStays.\n".write(to: vault.url(for: "Source.md"), atomically: true, encoding: .utf8)

        let source = EditorSession(path: "Source.md", vault: vault), beside = EditorSession(path: daily, vault: vault)
        let editors = NoteEditors([source, beside]), views = editors.views
        settle()

        source.drop((views[0].string as NSString).range(of: "Pay the rent\n"), on: day, copying: false)
        settle()
        XCTAssertFalse(views[0].string.contains("Pay the rent"), "gone from its note")
        XCTAssertTrue(views[1].string.contains("Pay the rent"), "and shown in the day beside")
        views[0].undoManager?.undo()
        settle()
        XCTAssertTrue(views[0].string.contains("Pay the rent"), "Undo brings it back")
        XCTAssertFalse(views[1].string.contains("Pay the rent"), "and takes it out of the day")
        XCTAssertFalse(try vault.read(daily).contains("Pay the rent"))
        XCTAssertEqual(try vault.read("Source.md"), "Pay the rent\n\nStays.\n", "on disk too")
        editors.close()
    }

    /// AppKit says nothing of an undo: the note is saved all the same, with no
    /// key after it.
    func testUndoAndRedoReachTheFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("undo-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "One\n".write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
        let session = EditorSession(path: "Note.md", vault: vault)
        let editors = NoteEditors([session]), view = editors.views[0]
        settle()

        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.insertText(" more", replacementRange: view.selectedRange())
        settle()
        XCTAssertEqual(try vault.read("Note.md"), "One more\n")
        view.undoManager?.undo()
        settle()
        XCTAssertEqual(view.string, "One\n")
        XCTAssertEqual(try vault.read("Note.md"), "One\n", "the undo is saved")
        view.undoManager?.redo()
        settle()
        XCTAssertEqual(try vault.read("Note.md"), "One more\n", "and so is the redo")
        editors.close()
    }

    /// A title already taken got a numbered file: the link opens that one and
    /// reads as the title.
    func testATaggedLineLinksTheNoteItMade() {
        let line = TagLineConversion.convert(line: "- Lunch with Sam #meeting", tag: "meeting")
        XCTAssertEqual(line.link(to: "notes/Lunch with Sam.md").line, "- [[Lunch with Sam]] #meeting")
        XCTAssertEqual(line.link(to: "notes/Lunch with Sam 2.md").line, "- [[Lunch with Sam 2|Lunch with Sam]] #meeting")
        // A second tag stays in the title, which a link can't be written with.
        let food = TagLineConversion.convert(line: "Lunch #meeting #food", tag: "meeting")
        XCTAssertEqual(food.link(to: "notes/Lunch food.md").line, "[[Lunch food|Lunch #food]] #meeting")
    }

    /// A save's delay, the save, and its answer.
    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.6)) }
}

/// Notes open side by side in one window, as splits are: they share its undo.
@MainActor
private final class NoteEditors {
    let views: [MacNoteTextView]
    private let sessions: [EditorSession]
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 400), styleMask: [.titled], backing: .buffered, defer: true)

    init(_ sessions: [EditorSession]) {
        self.sessions = sessions
        views = sessions.map { _ in MacNoteTextView(usingTextLayoutManager: true) }
        window.isReleasedWhenClosed = false
        for (index, (session, view)) in zip(sessions, views).enumerated() {
            view.frame = NSRect(x: index * 400, y: 0, width: 400, height: 400)
            view.allowsUndo = true
            view.delegate = session
            session.textView = view
            view.textLayoutManager?.delegate = session.layout
            session.layout.host = view
            view.textStorage?.delegate = session.styler
            window.contentView?.addSubview(view)
            session.load()
        }
    }

    func close() {
        sessions.forEach { $0.stopWatching() }
        window.close()
    }
}
