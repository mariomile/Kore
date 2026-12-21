import XCTest
@testable import Kore_Native

/// The Readwise row against what Worker 0.11.0 answers
/// (apps/cloud/src/readwise-sync.ts `readwiseStatus` and `handleReadwise`).
final class ReadwiseCloudTests: XCTestCase {
    private func status(_ json: String) throws -> ReadwiseCloud.Status {
        try JSONDecoder().decode(ReadwiseCloud.Status.self, from: Data(json.utf8))
    }

    private let access = CloudAccess(url: "https://kore.example.workers.dev", key: "k", deviceId: "d", deviceName: "iPhone")

    func testNotConnectedIsTheWorkersBareAnswer() throws {
        let s = try status(#"{"connected":false}"#)
        XCTAssertFalse(s.connected)
        XCTAssertEqual(ReadwiseCloud.rowValue(access: access, status: s), "Not connected")
        XCTAssertEqual(ReadwiseCloud.rowValue(access: nil, status: s), "Needs Kore Cloud")
    }

    func testFirstImportShowsItsProgress() throws {
        let s = try status(#"{"connected":true,"folder":"Input/Readwise","importing":true,"created":42,"updated":0,"lastRunAt":"2026-12-21T11:15:00.000Z","lastError":null}"#)
        XCTAssertEqual(ReadwiseCloud.rowValue(access: access, status: s), "Importing…")
        XCTAssertEqual(s.notesLine, "Importing… 42 notes")
        XCTAssertEqual(s.scheduleLine, "Every 15 minutes · Input/Readwise")
        XCTAssertNotNil(s.lastRun, "the Worker's ISO time with milliseconds")
        XCTAssertNil(s.lastError)
    }

    func testBeforeTheFirstRunNothingIsCounted() throws {
        XCTAssertEqual(try status(#"{"connected":true,"folder":"Input/Readwise","importing":true,"created":0,"updated":0,"lastRunAt":null,"lastError":null}"#).notesLine, "Importing…")
        let idle = try status(#"{"connected":true,"folder":"Input/Readwise","importing":false,"created":0,"updated":0,"lastRunAt":null,"lastError":null}"#)
        XCTAssertNil(idle.notesLine)
        XCTAssertNil(idle.lastRun)
        XCTAssertEqual(idle.runLine, "Kore Cloud checks every 15 minutes.")
    }

    func testAfterTheImportTheRowSaysHowOften() throws {
        let s = try status(#"{"connected":true,"folder":"Input/Readwise","importing":false,"created":318,"updated":12,"lastRunAt":"2026-12-21T11:15:00Z","lastError":"Readwise: request failed (429)"}"#)
        XCTAssertEqual(ReadwiseCloud.rowValue(access: access, status: s), "Every 15 minutes")
        XCTAssertEqual(s.notesLine, "318 notes · 12 updated")
        XCTAssertEqual(s.lastError, "Readwise: request failed (429)")
        XCTAssertTrue(s.runLine.hasPrefix("Kore Cloud checks every 15 minutes. Last run "), s.runLine)
        XCTAssertEqual(try status(#"{"connected":true,"importing":false,"created":1,"updated":0}"#).notesLine, "1 note")
    }

    func testARefusedTokenShowsReadwisesOwnWords() {
        let refused = CloudError.http(400, #"{"error":"Readwise rejected the access token"}"#, path: "/readwise/connect")
        XCTAssertEqual(ReadwiseCloud.connectProblem(refused), "Readwise rejected the access token")
        XCTAssertEqual(ReadwiseCloud.connectProblem(CloudError.http(400, "", path: "/readwise/connect")), "Readwise rejected the access token")
        // Anything else is Kore Cloud's own line, as on every other row.
        let down = CloudError.unreachable("kore.example.workers.dev")
        XCTAssertEqual(ReadwiseCloud.connectProblem(down), down.localizedDescription)
    }

    // MARK: Settings (PUT /readwise/settings)

    func testStatusCarriesTheSettingsWhileConnected() throws {
        let s = try status(#"{"connected":true,"folder":"Input/Readwise","importing":false,"created":3,"updated":0,"lastRunAt":null,"lastError":null,"settings":{"folder":"Input/Readwise","pattern":"{category}/{title}","type":"Readwise","tags":["readwise"]}}"#)
        XCTAssertEqual(s.settings, .defaults)
        XCTAssertNil(try status(#"{"connected":false}"#).settings, "a Worker before the settings, or nothing connected")
    }

    func testPreviewShowsWhereABookLands() {
        XCTAssertEqual(ReadwiseCloud.preview(.defaults), "Input/Readwise/Books/Atomic Habits.md")
        var flat = ReadwiseCloud.Settings.defaults
        flat.pattern = "{author} - {title}"
        flat.folder = "Library/Highlights"
        XCTAssertEqual(ReadwiseCloud.preview(flat), "Library/Highlights/James Clear - Atomic Habits.md")
    }

    func testAChangeIsCheckedWithTheWorkersRules() throws {
        let tidy = try ReadwiseCloud.checked(.init(folder: " /Library/Highlights/ ", pattern: "{title}", type: " Highlight "))
        XCTAssertEqual(tidy, .init(folder: "Library/Highlights", pattern: "{title}", type: "Highlight"))
        XCTAssertThrowsError(try ReadwiseCloud.checked(.init(folder: ".obsidian/readwise")), "a hidden folder")
        XCTAssertThrowsError(try ReadwiseCloud.checked(.init(pattern: "{isbn}")), "not a Readwise field")
        XCTAssertThrowsError(try ReadwiseCloud.checked(.init(pattern: "Highlights")), "every note would share one name")
        XCTAssertThrowsError(try ReadwiseCloud.checked(.init(type: "Books/Readwise")))
        XCTAssertThrowsError(try ReadwiseCloud.checked(.init(type: "#Readwise")))
        XCTAssertThrowsError(try ReadwiseCloud.checked(.init(type: "  ")))
        XCTAssertEqual(try ReadwiseCloud.checked(.init(tags: [])).tags, [], "no extra tags is allowed")
    }

    func testOnlyARealChangeIsSent() throws {
        XCTAssertFalse(ReadwiseCloud.changes(.init(folder: "Input/Readwise", type: "Readwise"), .defaults), "a field that lost focus unchanged")
        XCTAssertTrue(ReadwiseCloud.changes(.init(type: "Highlight"), .defaults))
        XCTAssertTrue(ReadwiseCloud.changes(.init(tags: []), .defaults))
        // Only what was set goes out: the Worker keeps the rest.
        let body = String(decoding: try JSONEncoder().encode(ReadwiseCloud.SettingsChange(type: "Highlight")), as: UTF8.self)
        XCTAssertEqual(body, #"{"type":"Highlight"}"#)
    }
}
