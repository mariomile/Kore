import XCTest

/// What Kore Cloud keeps for this Mac's vault: a note's earlier versions, a
/// note deleted on another device, and the vault's layout, which a phone can
/// learn only from there. Kore Cloud is ci/flow-cloud.py.
final class CloudKeepsFlowUITests: KoreFlowTestCase {
    private let key = "keeps-\(UUID().uuidString)"

    private func start(_ vault: String = "KORE_UITEST_VAULT") throws -> (app: XCUIApplication, cloud: String) {
        guard let cloud = ProcessInfo.processInfo.environment["KORE_UITEST_CLOUD"] else { throw XCTSkip("no ci/flow-cloud.py") }
        let app = launch(["-KoreDemoKoreCloudURL", cloud, "-KoreDemoKoreCloudKey", key, "-KoreDemoKoreCloudOwner", "YES",
                          "-cloud.vault", flowRoot(vault).standardizedFileURL.path], vault: vault)
        return (app, cloud)
    }

    func testAnEarlierVersionIsReadThenRestored() throws {
        let path = "Versionflow brief.md", now = noteText(path)
        XCTAssertTrue(now.contains("What the team agreed."), "ci/seed-flows.py writes the note")
        let (app, _) = try start()
        quickOpen(app, "Versionflow brief")
        menu(app, "Version History")
        let restore = named(app, "Restore this version")
        XCTAssertTrue(restore.waitForExistence(timeout: 20), "the version Claude wrote is there")
        XCTAssertTrue(holding(app, "The first draft, by Claude.").waitForExistence(timeout: 10), "and can be read")
        shot(app, "cloud-version")
        XCTAssertEqual(noteText(path), now, "reading a version changes nothing")
        restore.click()
        XCTAssertTrue(comesTrue { noteText(path).contains("The first draft, by Claude.") && !noteText(path).contains("What the team agreed.") },
                      "the earlier text is the note's again")
    }

    func testANoteDeletedOnAnotherDeviceComesBack() throws {
        let (app, _) = try start()
        let trash = element(app, "sidebar.trash")
        XCTAssertTrue(trash.waitForExistence(timeout: 30), "the vault's foot has Recently deleted")
        trash.click()
        let restore = named(app, "Restore Old roadmap")
        XCTAssertTrue(restore.waitForExistence(timeout: 20), "the deleted note is listed")
        shot(app, "cloud-deleted")
        restore.click()
        XCTAssertTrue(comesTrue { noteText("Projects/Old roadmap.md") == "# Old roadmap\n\nThree steps to spring.\n" }, "the note is back in its folder")
        XCTAssertTrue(holding(app, "Three steps to spring.").waitForExistence(timeout: 10), "and open")
    }

    /// A vault kept in Obsidian: its days in Journal, its templates in Forms.
    func testTheVaultsLayoutGoesToKoreCloud() throws {
        let (app, cloud) = try start("KORE_UITEST_OBSIDIAN_VAULT")
        var layout: [String: Any] = [:]
        XCTAssertTrue(comesTrue(within: 30) {
            layout = self.publishedLayout(on: cloud)
            return !layout.isEmpty
        }, "Kore Cloud has the layout")
        XCTAssertEqual(layout["dailyFolder"] as? String, "Journal", "with the folder of days: \(layout)")
        XCTAssertEqual(layout["templatesFolder"] as? String, "Forms", "and the one of templates")
        app.terminate()
    }

    private func publishedLayout(on cloud: String) -> [String: Any] {
        var request = URLRequest(url: URL(string: cloud + "/sync/layout")!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var answer = Data()
        URLSession.shared.dataTask(with: request) { data, _, _ in
            answer = data ?? Data()
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 10)
        return ((try? JSONSerialization.jsonObject(with: answer)) as? [String: Any])?["layout"] as? [String: Any] ?? [:]
    }
}
