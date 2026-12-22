import XCTest
@testable import Kore_Native

/// The commands and settings Tauri had and the Mac took over last
/// (scripts/tauri-retirement): panes by key, theme toggle, Flat, saved
/// searches and the log folder.
@MainActor
final class TauriCommandsTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "kore-tests-\(UUID().uuidString)"

    override func setUp() async throws { defaults = UserDefaults(suiteName: suite) }
    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    // MARK: Panes

    func testTheFocusMovesToThePaneOnThatSideAndStopsAtTheEdge() {
        var tab = MacTab(route: .today)
        let left = tab.focus
        let right = tab.split(left, side: .right, route: .chat)
        let under = tab.split(right, side: .bottom, route: .tasks)
        XCTAssertEqual(tab.focusNeighbour(toward: .top), right)
        XCTAssertEqual(tab.focusNeighbour(toward: .left), left)
        XCTAssertEqual(tab.focus, left)
        XCTAssertNil(tab.focusNeighbour(toward: .left), "nothing further left: the key steps the day there")
        XCTAssertEqual(tab.focus, left)
        XCTAssertEqual(tab.focusNeighbour(toward: .right), right, "of two that share as much, the upper one, as Tauri's")
        tab.focus(right)
        XCTAssertEqual(tab.focusNeighbour(toward: .bottom), under)
    }

    func testMovingToAPaneShowsAllOfThemAgain() {
        var tab = MacTab(route: .today)
        let left = tab.focus
        let right = tab.split(left, side: .right, route: .chat)
        tab.toggleZoom(right)
        XCTAssertEqual(tab.shown, [right])
        tab.focusNeighbour(toward: .left)
        XCTAssertEqual(tab.shown, [left, right])
    }

    func testALonePaneHasNoNeighbour() {
        let tab = MacTab(route: .today)
        for side in PaneTree.Side.allCases { XCTAssertNil(tab.neighbour(toward: side)) }
    }

    // MARK: Look

    func testToggleThemeGoesToTheOtherFamily() {
        XCTAssertEqual(KoreTheme.midnight.toggled(systemDark: false), .light)
        XCTAssertEqual(KoreTheme.paper.toggled(systemDark: true), .dark)
        XCTAssertEqual(KoreTheme.system.toggled(systemDark: true), .light)
        XCTAssertEqual(KoreTheme.system.toggled(systemDark: false), .dark)
    }

    func testTheOldGlassSwitchBecomesTheLook() {
        defaults.set(true, forKey: "kore.mac.glass")
        MacLook.migrate(defaults)
        XCTAssertEqual(defaults.string(forKey: "kore.mac.look"), "liquid-glass")
        XCTAssertNil(defaults.object(forKey: "kore.mac.glass"))
        defaults.removeObject(forKey: "kore.mac.look")
        defaults.set(false, forKey: "kore.mac.glass")
        MacLook.migrate(defaults)
        XCTAssertEqual(defaults.string(forKey: "kore.mac.look"), "default", "off by hand stays off")
        // A look picked since stays, whatever an old switch says.
        defaults.set("flat", forKey: "kore.mac.look")
        defaults.set(true, forKey: "kore.mac.glass")
        MacLook.migrate(defaults)
        XCTAssertEqual(defaults.string(forKey: "kore.mac.look"), "flat")
    }

    // MARK: Saved searches

    func testOnlyAFilteredSearchNotYetSavedIsOffered() {
        XCTAssertTrue(SavedSearches.offers("#book is:pinned", saved: []))
        XCTAssertFalse(SavedSearches.offers("compass", saved: []))
        XCTAssertFalse(SavedSearches.offers("", saved: []))
        XCTAssertFalse(SavedSearches.offers("#book is:pinned", saved: [SavedSearch(id: "s1", query: "#book is:pinned")]))
    }

    func testADamagedSavedSearchIsDroppedAndTheOthersLoad() {
        defaults.set(Data(##"[{"id":"s1","query":"#book"},{"id":7},"x",{"id":"s2","query":"is:daily"}]"##.utf8), forKey: SavedSearches.key)
        XCTAssertEqual(SavedSearches.load(defaults).map(\.query), ["#book", "is:daily"])
        SavedSearches.store([SavedSearch(id: "s3", query: "path:Active")], in: defaults)
        XCTAssertEqual(SavedSearches.load(defaults), [SavedSearch(id: "s3", query: "path:Active")])
    }

    // MARK: Logs

    func testTheLogKeepsSevenDaysOfFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kore-logs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = AppLog(folder: folder)
        let noon = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12)))
        for day in 0..<9 { log.write("[kore-mac] day \(day)", at: try XCTUnwrap(Calendar.current.date(byAdding: .day, value: day, to: noon))) }
        log.flush()
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(files.count, 7)
        XCTAssertEqual(files.first, "kore.2026-12-03.log")
        XCTAssertEqual(files.last, "kore.2026-12-09.log")
        let last = try String(contentsOf: folder.appendingPathComponent("kore.2026-12-09.log"), encoding: .utf8)
        XCTAssertTrue(last.hasPrefix("2026-12-09T12:00:00.000"), last)
        XCTAssertTrue(last.hasSuffix("[kore-mac] day 8\n"), last)
    }

    func testOnlyKoresDiagnosticLinesReachTheLog() {
        XCTAssertTrue(AppLog.isDiagnostic("[kore-native] save 3.20"))
        XCTAssertFalse(AppLog.isDiagnostic("a note's own words"))
    }
}
