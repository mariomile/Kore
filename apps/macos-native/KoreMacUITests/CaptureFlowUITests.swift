import XCTest

/// A page saved from Chrome while the app runs (gap G4, 2026-12-21): the
/// capture host spools it into the vault's `.kore/inbox`, the app drains it
/// into a capture note and a line under today's Links, and the open daily
/// shows it without a relaunch.
final class CaptureFlowUITests: KoreFlowTestCase {
    func testAPageSavedFromChromeLandsInTodaysLinks() throws {
        let app = launch()
        let vault = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "")
        let id = UUID().uuidString.lowercased()
        let title = "Capture flow page"
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let envelope: [String: Any] = ["version": 1, "id": id, "url": "https://example.com/capture-flow", "title": title,
                                       "capturedAt": format.string(from: Date()), "source": "extension"]
        let inbox = vault.appendingPathComponent(".kore/inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        // The host writes the spool whole, then renames it into place.
        let spool = inbox.appendingPathComponent("\(id).json")
        try JSONSerialization.data(withJSONObject: envelope).write(to: spool, options: .atomic)

        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        var daily = ""
        for _ in 0..<30 where !daily.contains("|\(title)]]") {
            sleep(1)
            daily = (try? String(contentsOf: vault.appendingPathComponent("daily/\(day).md"), encoding: .utf8)) ?? ""
        }
        print("[e2e] daily \(day) after capture: \(daily)")
        XCTAssertTrue(daily.contains("## [[Links]]"), "the day gets its Links section")
        XCTAssertTrue(daily.contains("|\(title)]]"), "the page is a line under Links")
        XCTAssertFalse(FileManager.default.fileExists(atPath: spool.path), "the spool is drained")

        let base = daily.firstMatch(of: /\[\[(capture-[0-9-]+-[0-9a-f]{4})\|/).map { String($0.output.1) } ?? ""
        let notes = FileManager.default.enumerator(atPath: vault.path)?.compactMap { $0 as? String } ?? []
        let note = notes.first { $0.hasSuffix("/\(base).md") || $0 == "\(base).md" }
        XCTAssertNotNil(note, "the capture note \(base) is written")
        let source = note.flatMap { try? String(contentsOf: vault.appendingPathComponent($0), encoding: .utf8) } ?? ""
        XCTAssertTrue(source.contains("captureUrl: https://example.com/capture-flow") && source.contains("# \(title)"), "the note holds the page")

        let editor = app.textViews.firstMatch
        let deadline = Date().addingTimeInterval(15)
        while !((editor.value as? String) ?? "").contains(title), Date() < deadline { usleep(250_000) }
        shot(app, "capture-in-daily")
        XCTAssertTrue(((editor.value as? String) ?? "").contains(title), "the open daily shows the captured page")
    }
}
