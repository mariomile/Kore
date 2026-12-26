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
        held(contains: "25 of")
        XCTAssertTrue(app.otherElements["sync-held-paths"].firstMatch.exists || app.staticTexts["Note 01, Notes"].exists, "the held notes are listed")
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
        held(contains: "25 of")
        XCTAssertEqual(onDisk(), 35, "the first yes covered only the notes it showed")
        shot("4-second-wave-paused")
    }

    /// The Mac moves a note, there and back, while it is being typed in here:
    /// the page follows with its keyboard and caret, every word ends in the
    /// one note, and no copy is left at the old name on any device.
    func testANoteTheMacMovesTakesTheWordsBeingTypedAlong() throws {
        let home = "Notes/Note 03.md", away = "Moved/Note 03.md"
        launch(try deviceKey(), start: "korenative://open?path=" + home.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!)
        try waitFor("the vault in Kore Cloud", timeout: 90) { try self.inCloud().count == 60 }
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "the note is open")
        // On the empty page under the text, so the words go to its end. Not
        // `editor.tap()`: XCTest presses a text view in its top corner.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let caret = app.descendants(matching: .any)["editor-caret"].firstMatch
        XCTAssertTrue(caret.waitForExistence(timeout: 5), "the caret shows")
        let stood = "tapped \(editor.frame) caret \(caret.frame), it stood at \(caret.value ?? "-")"
        shot("tapped-under-the-text")
        app.typeText(" start")
        try waitFor("the first words on disk", timeout: 20) { try String(contentsOf: self.file(home), encoding: .utf8).contains(" start") }
        let first = try String(contentsOf: file(home), encoding: .utf8)
        XCTAssertTrue(first.hasPrefix("# Note 03\n"), "the title is still the first line: \(first.debugDescription); \(stood)")
        var typed = " start"
        for (round, (from, to)) in [(home, away), (away, home), (home, away)].enumerated() {
            try waitFor("what was typed before in Kore Cloud", timeout: 30) { try self.changes()[from]?.source?.contains(typed) == true }
            // Not saved, or not sent, when the move happens.
            app.typeText(" during\(round)")
            try moveInCloud(from, to: to)
            // No tap: the keyboard is still this note's.
            app.typeText(" after\(round)")
            typed += " during\(round) after\(round)"
            try waitFor("the words at \(to)", timeout: 40) { try String(contentsOf: self.file(to), encoding: .utf8).contains(typed) }
            try waitFor("no copy at \(from)", timeout: 20) { !FileManager.default.fileExists(atPath: self.file(from).path) }
            try waitFor("one note in Kore Cloud", timeout: 30) {
                let held = try self.changes()
                return held[to]?.source?.contains(typed) == true && held[from]?.source == nil
            }
            shot("moved-\(round + 1)")
        }
        XCTAssertEqual(try inCloud().count, 60)
    }

    // MARK: The app

    private func launch(_ key: String, start: String? = nil) {
        app.launchArguments = ["-KoreVaultPath", vault.path, "-KoreDemoKoreCloud", "device",
                               "-KoreDemoKoreCloudURL", cloud, "-KoreDemoKoreCloudKey", key,
                               "-list.openOnFolders", "NO", "-editor.smoothCaret", "YES"]
        if let dir = env["KORE_SHOTS"] {
            let log = "\(dir)/caret-log-cloud-\(suffix).txt"
            if !FileManager.default.fileExists(atPath: log) { FileManager.default.createFile(atPath: log, contents: nil) }
            app.launchArguments += ["-KoreCaretLog", log]
        }
        if let start { app.launchArguments += ["-KoreStartURL", start] }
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

    /// "Sync now", beside the status at the top of the page.
    private func syncNow() {
        let button = app.buttons["Sync now"].firstMatch
        if !button.isHittable { app.swipeDown() }
        button.tap()
    }

    /// The label over the notes that wait for a yes.
    private func held(contains text: String) {
        let label = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS 'would be deleted'", text)).firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 40), "\(text) notes wait for a yes")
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

    /// The last change of every note Kore Cloud knows, by path.
    private func changes() throws -> [String: Change] {
        var last: [String: Change] = [:], since = 0
        while true {
            let page = try JSONDecoder().decode(Page.self, from: call("/sync/changes?since=\(since)&limit=500"))
            for change in page.changes { last[change.path] = change }
            since = page.cursor
            if !page.more { return last }
        }
    }

    /// Every note Kore Cloud holds now, by path, with its version.
    private func notes() throws -> [String: Int] { try changes().filter { $0.value.source != nil }.mapValues(\.version) }

    /// The Mac moves a note: both halves in one push, as every app sends them.
    private func moveInCloud(_ path: String, to new: String) throws {
        let note = try XCTUnwrap(changes()[path])
        let writes: [[String: Any]] = [
            ["path": new, "source": note.source ?? "", "baseVersion": 0],
            ["path": path, "source": NSNull(), "baseVersion": note.version],
        ]
        _ = try call("/sync/push", body: JSONSerialization.data(withJSONObject: ["writes": writes]))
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
