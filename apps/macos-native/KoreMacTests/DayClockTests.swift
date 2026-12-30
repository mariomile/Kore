import XCTest
@testable import Kore_Native

/// Daily notes left open across midnight.
@MainActor
final class DayClockTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("day-clock-\(UUID().uuidString)")
    private var session: MacSession!
    private var evening: Date!
    private var morning: Date!
    private var editors: NoteEditors?

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        session = MacSession()
        session.open(folder, remember: false)
        session.tabs.close(session.tabs.closable)
        session.go(.today)
        evening = session.clock.today
        morning = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: evening))
    }

    override func tearDown() async throws {
        editors?.close()
        (editors, page) = (nil, nil)
        session = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func path(_ day: Date) throws -> String { try XCTUnwrap(session.store?.daily.path(for: day)) }

    /// The evening's day in front, its editor open.
    private func openEvening() throws {
        let note = EditorSession(path: try path(evening), vault: Vault(root: folder))
        let opened = NoteEditors([note]), handle = EditorHandle()
        handle.session = note
        (editors, page) = (opened, handle)
        session.setLive(note.path, opened.views[0].string, handle)
    }
    private var page: EditorHandle?

    private func type(_ words: String) {
        editors?.views[0].insertText(words, replacementRange: NSRange(location: 0, length: 0))
    }

    func testADayOpenedAndOnlyReadGivesWay() throws {
        try openEvening()
        session.clock.read(now: morning)
        XCTAssertEqual(session.route, .today, "opening a page is not writing in it")
    }

    func testDailyNotesMovesToTheNewDay() throws {
        session.clock.read(now: morning)
        XCTAssertEqual(session.route, .today)
        XCTAssertEqual(session.notePath(of: .today), try path(morning))
    }

    func testADayBeingWrittenStaysOnScreen() throws {
        try openEvening()
        type("Half a sent")
        session.clock.read(now: morning)
        XCTAssertEqual(session.route, .day(evening), "the page stays on the day being written")
        session.go(.today)
        XCTAssertEqual(session.notePath(of: session.route), try path(morning), "⌘D opens the new one")
    }

    func testADayWrittenEarlierInTheEveningGivesWay() throws {
        try openEvening()
        type("Done")
        session.dayEnded(evening, now: Date(timeIntervalSinceNow: 11 * 60))
        XCTAssertEqual(session.route, .today)
    }

    func testAnotherPageIsLeftAlone() throws {
        try openEvening()
        type("Half a sent")
        session.go(.tasks)
        session.clock.read(now: morning)
        XCTAssertEqual(session.route, .tasks)
    }
}
