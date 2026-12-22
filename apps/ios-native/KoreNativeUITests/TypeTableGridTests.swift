import XCTest

/// The type table and list on a type with enough notes to scroll: the header
/// and Title stay, the header's menu sorts, filters and groups, a status is
/// picked in place, groups fold and take new notes, and a long press opens
/// the row's menu.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/TypeTableGridTests
final class TypeTableGridTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private static let statuses = ["Planned", "In progress", "Blocked", "Done"]
    private static let subjects = ["Paper boats", "Night garden", "A long walk along the river with everyone from the old school", "Tin roof", "Blue door", "Salt and rope", "Window seat"]

    override func setUpWithError() throws {
        continueAfterFailure = false
        try writeEpisodes()
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        app.buttons["Notes"].firstMatch.tap()
        pause(1.2)
        element("Types").tap()
        pause(0.8)
        element("Episode").tap()
        pause(1.5)
    }

    override func tearDownWithError() throws {
        app.terminate()
        try? FileManager.default.removeItem(atPath: vault + "/Episodes")
        try? FileManager.default.removeItem(atPath: vault + "/tags/episode.md")
    }

    /// 42 made-up notes of a made-up type.
    private func writeEpisodes() throws {
        let files = FileManager.default
        try? files.removeItem(atPath: vault + "/Episodes")
        try files.createDirectory(atPath: vault + "/Episodes", withIntermediateDirectories: true)
        try files.createDirectory(atPath: vault + "/tags", withIntermediateDirectories: true)
        try """
        ---
        kore: tag
        icon: icon:rocket
        folder: Episodes
        properties:
          - name: Status
            key: status
            type: status
            options: [Planned, In progress, Blocked, Done]
          - name: Priority
            key: priority
            type: select
            options: [Low, Medium, High]
          - name: Due
            key: due
            type: date
          - name: Aired
            key: aired
            type: checkbox
          - name: Minutes
            key: minutes
            type: number
          - name: About
            key: about
            type: text
        ---
        # Episode
        """.write(toFile: vault + "/tags/episode.md", atomically: true, encoding: .utf8)
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        for number in 1...42 {
            let due = day.string(from: Date(timeIntervalSinceNow: Double(number * 2 - 9) * 86_400))
            let title = Self.subjects[number % Self.subjects.count] + String(format: " %02d", number)
            try """
            ---
            tags: [episode]
            status: \(Self.statuses[number % 4])
            priority: \(["Low", "Medium", "High"][number % 3])
            due: \(due)
            aired: \(number % 4 == 3)
            minutes: \(12 + number)
            about: A made up summary that runs long enough to need more than one line in the list, number \(number).
            ---
            # \(title)
            """.write(toFile: vault + "/Episodes/\(title).md", atomically: true, encoding: .utf8)
        }
    }

    private func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    private func element(_ label: String) -> XCUIElement {
        let found = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, "\(label), ")).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 5), "no \(label)")
        return found
    }

    private func column(_ key: String) -> XCUIElement { app.buttons["column-\(key)"].firstMatch }

    private func cell(_ title: String, _ key: String) -> XCUIElement { app.buttons["cell-\(title)-\(key)"].firstMatch }

    /// Picks an item of a column's menu.
    private func pick(_ item: String, from key: String) {
        XCTAssertTrue(column(key).waitForExistence(timeout: 5), "no \(key) column")
        column(key).tap()
        pause(0.6)
        element(item).tap()
        pause(1)
    }

    private func showList() {
        app.buttons["type-views"].firstMatch.tap()
        pause(0.8)
        app.buttons["views-new"].firstMatch.tap()
        pause(0.8)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'List'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["View: List"].firstMatch.waitForExistence(timeout: 4), "the list is a view")
        pause(0.8)
    }

    private func file(_ title: String) -> String {
        (try? String(contentsOfFile: vault + "/Episodes/\(title).md", encoding: .utf8)) ?? ""
    }

    func testTheHeaderAndTitleStayWhileTheTableMoves() {
        shot("table-1-rest")
        column("due").tap()
        pause(0.6)
        shot("table-2-column-menu")
        element("Earliest first").tap()
        pause(1)
        XCTAssertEqual(column("due").value as? String, "Earliest first")
        let first = element("Night garden 01")
        XCTAssertTrue(first.isHittable, "the earliest is on top")
        let left = first.frame.minX, below = column("title").frame.maxY
        XCTAssertGreaterThanOrEqual(first.frame.minY, below - 1)
        cell("Night garden 01", "status").swipeLeft(velocity: .slow)
        pause(1)
        XCTAssertEqual(first.frame.minX, left, accuracy: 1, "Title stays")
        XCTAssertEqual(column("title").frame.minX, left, accuracy: 1, "with its header")
        shot("table-3-sideways")
        app.swipeUp()
        app.swipeUp()
        pause(1.2)
        XCTAssertTrue(column("title").isHittable, "the header stays")
        XCTAssertGreaterThan(column("title").frame.minY, 40, "under the status bar")
        XCTAssertLessThan(column("title").frame.minY, 160, "at the top")
        XCTAssertFalse(first.isHittable, "the first row went up")
        shot("table-4-scrolled")
        for _ in 0..<8 { app.swipeUp() }
        pause(1)
        XCTAssertTrue(element("Night garden 36").exists || app.buttons["table-new"].firstMatch.exists, "the last rows are drawn")
        shot("table-5-end")
    }

    func testAStatusIsPickedInPlace() {
        pick("Earliest first", from: "due")
        let status = cell("Night garden 01", "status")
        XCTAssertEqual(status.value as? String, "In progress")
        status.tap()
        pause(0.6)
        shot("table-6-status-menu")
        element("Blocked").tap()
        XCTAssertTrue(status.waitForExistence(timeout: 2))
        pause(0.6)
        XCTAssertEqual(status.value as? String, "Blocked")
        XCTAssertTrue(file("Night garden 01").contains("status: Blocked"), file("Night garden 01"))
    }

    func testGroupsFoldAndTakeNewNotes() {
        pick("Group by Status", from: "status")
        XCTAssertFalse(column("status").exists, "the grouping field's column goes")
        let planned = app.buttons["group-Planned"].firstMatch
        XCTAssertTrue(planned.waitForExistence(timeout: 3))
        XCTAssertEqual(planned.label, "Planned, 10")
        shot("table-7-groups")
        planned.tap()
        pause(0.8)
        XCTAssertEqual(planned.value as? String, "Closed")
        XCTAssertTrue(app.buttons["group-In progress"].firstMatch.isHittable, "the next group moved up")
        shot("table-8-folded")
        app.buttons["New in Planned"].firstMatch.tap()
        pause(2)
        XCTAssertFalse(app.buttons["type-views"].firstMatch.isHittable, "the new note is open")
        let made = (try? FileManager.default.contentsOfDirectory(atPath: vault + "/Episodes"))?.first { $0.hasPrefix("Untitled") } ?? ""
        XCTAssertTrue(file((made as NSString).deletingPathExtension).contains("status: Planned"), "it is in the group")
    }

    func testAFilterFromAColumnIsAChip() {
        pick("Filter by Priority", from: "priority")
        shot("table-9-filter")
        element("High").tap()
        pause(0.6)
        app.buttons["Done"].firstMatch.tap()
        pause(1)
        let chip = app.buttons["Remove Priority: High"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 3), "the filter is a chip")
        shot("table-10-chip")
        chip.tap()
        XCTAssertTrue(chip.waitForNonExistence(timeout: 3), "a tap takes it off")
    }

    func testTheListAndItsRowMenu() {
        pick("Earliest first", from: "due")
        showList()
        let row = app.buttons["list-Night garden 01"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        shot("list-1-rest")
        row.press(forDuration: 1)
        pause(0.8)
        shot("list-2-menu")
        element("Peek").tap()
        pause(1.2)
        XCTAssertTrue(app.staticTexts["Night garden 01"].firstMatch.exists, "the note is shown over the list")
        shot("list-3-peek")
        app.swipeDown(velocity: .fast)
        pause(1)
        row.press(forDuration: 1)
        pause(0.8)
        element("Delete").tap()
        pause(0.8)
        shot("list-4-delete")
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "the note left the list")
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault + "/Episodes/Night garden 01.md"))
    }
}
