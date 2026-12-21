import XCTest
@testable import Kore_Native

/// The Readwise row against what Worker 0.11.0 answers
/// (apps/cloud/src/readwise-sync.ts `readwiseStatus` and `handleReadwise`).
final class ReadwiseCloudTests: XCTestCase {
    private func status(_ json: String) throws -> ReadwiseCloud.Status {
        try JSONDecoder().decode(ReadwiseCloud.Status.self, from: Data(json.utf8))
    }

    private func row(hasCloud: Bool = true, unsupported: Bool = false, _ status: ReadwiseCloud.Status?, problem: String? = nil) -> String {
        CloudSyncPhase(hasCloud: hasCloud, unsupported: unsupported, status: status, problem: problem).label { $0.rowValue }
    }

    func testNotConnectedIsTheWorkersBareAnswer() throws {
        let s = try status(#"{"connected":false}"#)
        XCTAssertFalse(s.connected)
        XCTAssertEqual(row(s), "Not connected")
        XCTAssertEqual(row(hasCloud: false, s), "Needs Kore Cloud")
        XCTAssertEqual(row(unsupported: true, .off), "Update Kore Cloud")
    }

    func testOnlyKoreCloudsAnswerSaysNotConnected() throws {
        XCTAssertEqual(row(nil), "", "no answer yet")
        XCTAssertEqual(row(nil, problem: "Kore Cloud didn't answer"), "Can’t check now", "offline")
        // What it last said stays on the row when a later call fails.
        let on = try status(#"{"connected":true,"importing":false,"created":3,"updated":0,"lastRunAt":"2026-12-21T11:15:00Z"}"#)
        XCTAssertEqual(row(on, problem: "Kore Cloud didn't answer"), "Every 15 minutes")
    }

    func testAFolderAtTheVaultRootHasAName() throws {
        XCTAssertEqual(try status(#"{"connected":true,"folder":""}"#).scheduleLine, "Every 15 minutes · Vault root")
    }

    func testFirstImportShowsItsProgress() throws {
        let s = try status(#"{"connected":true,"folder":"Input/Readwise","importing":true,"created":42,"updated":0,"lastRunAt":"2026-12-21T11:15:00.000Z","lastError":null}"#)
        XCTAssertEqual(row(s), "Importing…")
        XCTAssertEqual(s.notesLine, "Importing… 42 notes")
        XCTAssertEqual(s.scheduleLine, "Every 15 minutes · Input/Readwise")
        XCTAssertNotNil(s.lastRun, "the Worker's ISO time with milliseconds")
        XCTAssertNil(s.lastError)
    }

    func testBeforeTheFirstRunNothingIsCounted() throws {
        XCTAssertEqual(try status(#"{"connected":true,"folder":"Input/Readwise","importing":true,"created":0,"updated":0,"lastRunAt":null,"lastError":null}"#).notesLine, "Importing…")
        // The answer to connect: the first run has only just started, so `importing` is not true yet.
        let started = try status(#"{"connected":true,"folder":"Input/Readwise","importing":false,"created":0,"updated":0,"lastRunAt":null,"lastError":null}"#)
        XCTAssertTrue(started.isImporting)
        XCTAssertEqual(started.notesLine, "Importing…")
        XCTAssertNil(started.lastRun)
        XCTAssertEqual(started.runLine, "Kore Cloud checks every 15 minutes.")
        // An empty library, once read, is not importing.
        let empty = try status(#"{"connected":true,"importing":false,"created":0,"updated":0,"lastRunAt":"2026-12-21T11:15:00Z"}"#)
        XCTAssertFalse(empty.isImporting)
        XCTAssertNil(empty.notesLine)
    }

    func testAfterTheImportTheRowSaysHowOften() throws {
        let s = try status(#"{"connected":true,"folder":"Input/Readwise","importing":false,"created":318,"updated":12,"lastRunAt":"2026-12-21T11:15:00Z","lastError":"Readwise: request failed (429)"}"#)
        XCTAssertEqual(row(s), "Every 15 minutes")
        XCTAssertEqual(s.notesLine, "318 notes · 12 updated")
        XCTAssertEqual(s.lastError, "Readwise: request failed (429)")
        XCTAssertTrue(s.runLine.hasPrefix("Kore Cloud checks every 15 minutes. Last run "), s.runLine)
        XCTAssertEqual(try status(#"{"connected":true,"importing":false,"created":1,"updated":0,"lastRunAt":"2026-12-21T11:15:00Z"}"#).notesLine, "1 note")
    }

    func testARefusedTokenShowsReadwisesOwnWords() {
        let refused = CloudError.http(400, #"{"error":"Readwise rejected the access token"}"#, path: "/readwise/connect")
        XCTAssertEqual(ReadwiseCloud.connectProblem(refused), "Readwise rejected the access token")
        XCTAssertEqual(ReadwiseCloud.connectProblem(CloudError.http(400, "", path: "/readwise/connect")), "Readwise rejected the access token")
        // Anything else is Kore Cloud's own line, as on every other row.
        let down = CloudError.unreachable("kore.example.workers.dev")
        XCTAssertEqual(ReadwiseCloud.connectProblem(down), down.localizedDescription)
    }

    @MainActor private final class Order { var lines: [String] = [] }

    /// A setting changed while Sync now runs is sent after it, never dropped.
    @MainActor func testACallDuringAnotherWaitsForItsTurn() async {
        UserDefaults.standard.set("connected", forKey: "KoreReadwiseFixture")
        defer { UserDefaults.standard.removeObject(forKey: "KoreReadwiseFixture") }
        let model = ReadwiseCloudModel()
        let order = Order()
        let calls = ["sync", "folder", "type"].map { name in
            Task { @MainActor in
                await model.run { _ in
                    order.lines.append(name + " starts")
                    try await Task.sleep(for: .milliseconds(30))
                    order.lines.append(name + " ends")
                }
            }
        }
        for call in calls { _ = await call.value }
        XCTAssertEqual(order.lines, ["sync starts", "sync ends", "folder starts", "folder ends", "type starts", "type ends"])
        XCTAssertFalse(model.busy)
    }

    // MARK: Settings (PUT /readwise/settings)

    func testStatusCarriesTheSettingsWhileConnected() throws {
        let s = try status(#"{"connected":true,"folder":"Input/Readwise","importing":false,"created":3,"updated":0,"lastRunAt":null,"lastError":null,"settings":{"folder":"Input/Readwise","pattern":"{category}/{title}","type":"Readwise","tags":[],"daily":false,"properties":{"category":"category","author":"author","cover":"cover","url":"url","last_highlighted":"last_highlighted"},"body":[{"id":"cover","on":true},{"id":"highlights","on":true},{"id":"summary","on":false}]},"offers":{"patternFields":["title","category","author"],"daily":false,"properties":[{"key":"category","label":"Category"},{"key":"author","label":"Author"},{"key":"cover","label":"Cover"},{"key":"url","label":"URL"},{"key":"last_highlighted","label":"Last highlighted"}],"sections":[{"id":"cover","label":"Cover","on":true},{"id":"highlights","label":"Highlights","on":true},{"id":"summary","label":"Summary","on":false}]},"notes":698,"applying":null,"lastApplied":null}"#)
        XCTAssertEqual(s.settings, ReadwiseCloud.defaults)
        XCTAssertEqual(s.offers, ReadwiseCloud.offers)
        XCTAssertEqual(s.notes, 698)
        XCTAssertNil(try status(#"{"connected":false}"#).settings, "a Worker before the settings, or nothing connected")
    }

    func testPreviewShowsWhereABookLands() {
        let source = ReadwiseCloud.Status.source
        XCTAssertEqual(ConnectorShapeRules.preview(folder: ReadwiseCloud.defaults.folder, pattern: ReadwiseCloud.defaults.pattern,
                                                    source: source, offers: ReadwiseCloud.offers),
                       "Input/Readwise/Books/Atomic Habits.md")
        XCTAssertEqual(ConnectorShapeRules.preview(folder: "Library/Highlights", pattern: "{author} - {title}", source: source, offers: ReadwiseCloud.offers),
                       "Library/Highlights/James Clear - Atomic Habits.md")
    }
}
