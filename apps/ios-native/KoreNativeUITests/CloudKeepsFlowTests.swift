import XCTest

/// What Kore Cloud keeps for this iPhone: a note's earlier versions, the
/// notes deleted on another device, and the folders and names the Mac's vault
/// has. Kore Cloud is ci/flow-cloud.py, at KORE_FLOW_CLOUD.
final class CloudKeepsFlowTests: KoreFlowTestCase {
    /// ci/flow-cloud.py gives this key the layout of a vault kept in Obsidian.
    override var vaultName: String { "obsidian" }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try write("# Atlas brief\n\nWhat the team agreed.\n", to: "Atlas brief.md")
        let cloud = try XCTUnwrap(env["KORE_FLOW_CLOUD"], "ci/flow-cloud.py is running")
        launch(["-KoreDemoKoreCloud", "device", "-KoreDemoKoreCloudURL", cloud, "-KoreDemoKoreCloudKey", vault.lastPathComponent], theme: scheme)
    }

    override func tearDownWithError() throws {
        // The pairing is kept in the keychain: the next flow must not find it.
        app.terminate()
        launch(["-KoreDemoKoreCloud", "off"], theme: scheme)
        try super.tearDownWithError()
    }

    func testAnEarlierVersionIsReadThenRestored() throws {
        try open("open?path=Atlas%20brief.md")
        tap(app.buttons["Note actions"].firstMatch)
        tap(app.buttons["Version history"].firstMatch)
        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Claude'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 8), "the version Claude wrote")
        shot("versions-list")
        first.tap()
        let restore = app.buttons["Restore"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 5), "the version opens over the note")
        shot("versions-read")
        XCTAssertEqual(read("Atlas brief.md"), "# Atlas brief\n\nWhat the team agreed.\n", "reading a version changes nothing")
        restore.tap()
        wait("the earlier text is the note's again") { read("Atlas brief.md")?.contains("The first draft, by Claude.") == true }
        XCTAssertFalse(read("Atlas brief.md")?.contains("What the team agreed.") ?? true)
        shot("versions-restored")
    }

    func testANoteDeletedOnAnotherDeviceComesBack() throws {
        try open("deleted")
        let restore = app.buttons["Restore Old roadmap"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 8), "the deleted note is listed")
        shot("deleted-list")
        restore.tap()
        wait("the note is back in its folder") { read("Projects/Old roadmap.md") == "# Old roadmap\n\nThree steps to spring.\n" }
        XCTAssertTrue(app.buttons["Note actions"].firstMatch.waitForExistence(timeout: 5), "and open")
        shot("deleted-restored")
    }

    /// The Mac's vault keeps its days in Journal, named 25-12-2026.
    func testTodayIsWrittenWhereTheMacKeepsItsDays() throws {
        wait("the Mac's layout has come") { read(".kore/cloud-layout.json") != nil }
        app.buttons["Daily"].firstMatch.tap()
        let page = app.textViews.firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5), "today's note")
        page.tap()
        app.typeText("Seeds for spring")
        let day = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        let path = String(format: "Journal/%02d-%02d-%04d.md", day.day ?? 0, day.month ?? 0, day.year ?? 0)
        wait("today is \(path)") { read(path)?.contains("Seeds for spring") == true }
        XCTAssertNil(try? FileManager.default.contentsOfDirectory(atPath: vault.appendingPathComponent("daily").path), "no second folder of days")
    }
}
