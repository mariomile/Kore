import XCTest
@testable import Kore_Native

/// Daily notes left open across midnight.
@MainActor
final class DayClockTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("day-clock-\(UUID().uuidString)")
    private var session: MacSession!
    private var evening: Date!
    private var morning: Date!

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        session = MacSession()
        session.open(folder, remember: false)
        session.close(session.closable)
        session.go(.today)
        evening = session.clock.today
        morning = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: evening))
    }

    override func tearDown() async throws {
        session = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func path(_ day: Date) throws -> String { try XCTUnwrap(session.store?.daily.path(for: day)) }

    func testDailyNotesMovesToTheNewDay() throws {
        session.clock.read(now: morning)
        XCTAssertEqual(session.route, .today)
        XCTAssertEqual(session.notePath(of: .today), try path(morning))
    }

    func testADayBeingWrittenStaysOnScreen() throws {
        session.setLive(try path(evening), "Half a sent", EditorHandle())
        session.clock.read(now: morning)
        XCTAssertEqual(session.route, .day(evening), "the page stays on the day being written")
        session.go(.today)
        XCTAssertEqual(session.notePath(of: session.route), try path(morning), "⌘D opens the new one")
    }

    func testADayWrittenEarlierInTheEveningGivesWay() throws {
        session.setLive(try path(evening), "Done", EditorHandle())
        session.dayEnded(evening, now: Date(timeIntervalSinceNow: 11 * 60))
        XCTAssertEqual(session.route, .today)
    }

    func testAnotherPageIsLeftAlone() throws {
        session.setLive(try path(evening), "Half a sent", EditorHandle())
        session.go(.tasks)
        session.clock.read(now: morning)
        XCTAssertEqual(session.route, .tasks)
    }
}
