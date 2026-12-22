import XCTest

/// Kore Cloud never loses a note, on the real app against a test Kore Cloud
/// (`wrangler dev`, see .github/workflows/native-sync-safety.yml). The app
/// pairs as its own device; this test plays the Mac with the owner key.
///
///     KORE_CLOUD_URL=http://127.0.0.1:8799 KORE_CLOUD_OWNER=ci-owner KORE_VAULT=<scratch dir> \
///       xcodebuild test -configuration Debug … -only-testing:KoreNativeUITests/CloudSafetyFlowTests
///
/// A Debug build: only it takes `-KoreDemoKoreCloudURL`. KORE_VAULT is
/// emptied and refilled: never point it at a real vault.
final class CloudSafetyFlowTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var cloud: String { env["KORE_CLOUD_URL"] ?? "http://127.0.0.1:8799" }
    private var owner: String { env["KORE_CLOUD_OWNER"] ?? "ci-owner" }
    private var vault: URL { URL(fileURLWithPath: env["KORE_VAULT"] ?? NSTemporaryDirectory() + "kore-cloud-safety") }
    private var suffix: String { env["KORE_SHOT_SUFFIX"] ?? "light" }
    private let names = (1...60).map { String(format: "Notes/Note %02d.md", $0) }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try? FileManager.default.removeItem(at: vault)
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("Notes"), withIntermediateDirectories: true)
        for name in names { try "# \(name.dropFirst(6).dropLast(3))\n\nWritten on the phone.\n".write(to: file(name), atomically: true, encoding: .utf8) }
        // Past 1 MB: Kore Cloud keeps no copy of it.
        try ("# Huge\n" + String(repeating: "a", count: 1_100_000)).write(to: file("Huge.md"), atomically: true, encoding: .utf8)
    }

    /// A note too big for Kore Cloud is listed as not uploaded. Another
    /// device deletes 25 notes, then 25 more after the yes: each wave waits
    /// on the Sync page, and a yes takes only the notes it listed.
    func testAWipeFromAnotherDeviceWaitsAndAYesTakesOnlyWhatItShowed() throws {
        launch(try deviceKey())
        try waitFor("the vault in Kore Cloud", timeout: 90) { try self.inCloud().count == 60 }
        openSync()
        let row = app.descendants(matching: .any)["not-uploaded-Huge.md"]
        app.swipeUp()
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the note Kore Cloud can't keep is listed")
        XCTAssertFalse(try inCloud().contains("Huge.md"))
        shot("1-not-uploaded")
        app.swipeDown()

        try deleteInCloud(Array(names.prefix(25)))
        syncNow()
        detail(contains: "deleting 25 of")
        XCTAssertTrue(app.otherElements["sync-held-paths"].firstMatch.exists || app.staticTexts["Notes/Note 01.md"].exists, "the held notes are listed")
        XCTAssertEqual(onDisk(), 60, "nothing left this iPhone before the yes")
        shot("2-incoming-paused")

        app.buttons["Delete them anyway"].firstMatch.tap()
        let confirm = app.buttons["Delete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        shot("3-confirm")
        confirm.tap()
        try waitFor("the 25 shown to leave", timeout: 30) { self.onDisk() == 35 }

        try deleteInCloud(Array(names[25..<50]))
        syncNow()
        detail(contains: "deleting 25 of")
        XCTAssertEqual(onDisk(), 35, "the first yes covered only the notes it showed")
        shot("4-second-wave-paused")
    }

    // MARK: The app

    private func launch(_ key: String) {
        app.launchArguments = ["-KoreVaultPath", vault.path, "-KoreDemoKoreCloud", "device",
                               "-KoreDemoKoreCloudURL", cloud, "-KoreDemoKoreCloudKey", key,
                               "-list.openOnFolders", "NO"]
        XCUIDevice.shared.appearance = suffix == "dark" ? .dark : .light
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15)
    }

    private func openSync() {
        let width = app.frame.width
        app.buttons.matching(identifier: "Settings").allElementsBoundByIndex.first { $0.exists && $0.frame.minX >= 0 && $0.frame.minX < width }?.tap()
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sync'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5), "Sync row")
        for row in rows.allElementsBoundByIndex where row.isHittable {
            row.tap()
            if app.navigationBars["Sync"].waitForExistence(timeout: 3) { break }
        }
        XCTAssertTrue(app.navigationBars["Sync"].exists)
    }

    /// Kore Cloud's own "Sync now", below the status.
    private func syncNow() {
        let button = app.buttons["Sync now"].firstMatch
        if !button.isHittable { app.swipeUp() }
        button.tap()
        app.swipeDown()
    }

    private func detail(contains text: String) {
        let detail = app.staticTexts["sync-detail"]
        XCTAssertTrue(detail.waitForExistence(timeout: 20))
        expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: detail)
        waitForExpectations(timeout: 40)
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/cloud-safety-\(tag)-\(suffix).png"))
    }

    private func file(_ path: String) -> URL { vault.appendingPathComponent(path) }

    private func onDisk() -> Int { names.filter { FileManager.default.fileExists(atPath: file($0).path) }.count }

    private func waitFor(_ what: String, timeout: Double, _ done: @escaping () throws -> Bool) throws {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if (try? done()) == true { return }
            Thread.sleep(forTimeInterval: 1)
        }
        XCTFail("timed out waiting for \(what)")
    }

    // MARK: The other device (owner key)

    private struct Change: Decodable { let path: String; let source: String?; let version: Int }
    private struct Page: Decodable { let changes: [Change]; let more: Bool; let cursor: Int }

    /// The phone's own key, as pairing gives it.
    private func deviceKey() throws -> String {
        struct Made: Decodable { let key: String }
        let body = try JSONSerialization.data(withJSONObject: ["name": "CI iPhone", "kind": "iphone"])
        return try JSONDecoder().decode(Made.self, from: call("/devices", body: body)).key
    }

    /// Every note Kore Cloud holds now, by path, with its version.
    private func notes() throws -> [String: Int] {
        var held: [String: Int] = [:], since = 0
        while true {
            let page = try JSONDecoder().decode(Page.self, from: call("/sync/changes?since=\(since)&limit=500"))
            for change in page.changes { held[change.path] = change.source == nil ? nil : change.version }
            since = page.cursor
            if !page.more { return held }
        }
    }

    private func inCloud() throws -> Set<String> { Set(try notes().keys) }

    /// The Mac deletes these notes, with its own yes to Kore Cloud's guard.
    private func deleteInCloud(_ paths: [String]) throws {
        let held = try notes()
        let writes: [[String: Any]] = paths.map { ["path": $0, "source": NSNull(), "baseVersion": held[$0] ?? 0] }
        // Kore Cloud takes at most 20 writes per push (MAX_PUSH_WRITES).
        for start in stride(from: 0, to: writes.count, by: 20) {
            let batch = Array(writes[start..<min(start + 20, writes.count)])
            _ = try call("/sync/push", body: JSONSerialization.data(withJSONObject: ["writes": batch, "confirmDeletions": true]))
        }
    }

    private func call(_ path: String, body: Data? = nil) throws -> Data {
        var request = URLRequest(url: URL(string: cloud + path)!)
        request.setValue("Bearer \(owner)", forHTTPHeaderField: "authorization")
        request.setValue("mac", forHTTPHeaderField: "x-kore-client")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "content-type")
        }
        var result: Result<Data, Error> = .failure(URLError(.timedOut))
        let done = expectation(description: path)
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error { result = .failure(error) }
            else if let status = (response as? HTTPURLResponse)?.statusCode, status >= 300 { result = .failure(URLError(.badServerResponse, userInfo: ["status": status, "path": path])) }
            else { result = .success(data ?? Data()) }
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 15)
        return try result.get()
    }
}
