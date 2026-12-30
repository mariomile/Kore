import XCTest
@testable import Kore_Native

/// What Connected apps says about Granola on Kore Cloud: how many meetings
/// the vault holds, and while the first pass reads past ones, which of them
/// it added.
final class GranolaCloudTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        VaultIndex.forget(root)
        try FileManager.default.removeItem(at: root)
    }

    private func status(_ json: String) throws -> GranolaCloud.Status {
        var status = try JSONDecoder().decode(GranolaCloud.Status.self, from: Data(json.utf8))
        status.settings = GranolaCloud.defaults
        return status
    }

    private func checking(created: Int, notes: Int) throws -> GranolaCloud.Status {
        try status(#"{"connected":true,"importing":true,"created":\#(created),"notes":\#(notes),"lastRunAt":"2026-12-21T11:15:00.000Z","lastError":null}"#)
    }

    private func finished(created: Int, notes: Int) throws -> GranolaCloud.Status {
        try status(#"{"connected":true,"importing":false,"created":\#(created),"notes":\#(notes),"lastRunAt":"2026-12-21T11:15:00.000Z","lastError":null}"#)
    }

    /// A vault with `count` notes of the type Granola, and one of no type.
    @MainActor private func vault(meetings count: Int) async throws -> VaultStore {
        let meetings = (0..<count).map { ("Meeting \($0).md", "---\ntags: [Granola, meeting]\n---\n# Meeting \($0)\n") }
        for (name, text) in meetings + [("Plain.md", "# Plain\n")] {
            try text.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        return store
    }

    @MainActor func testTheMeetingsAlreadyInTheVaultCountWhileItChecks() async throws {
        let store = try await vault(meetings: 3)
        XCTAssertEqual(try checking(created: 1, notes: 2).meetingsLine(in: store), "3 meetings in your vault, 1 new")
        XCTAssertEqual(try checking(created: 0, notes: 2).meetingsLine(in: store), "3 meetings in your vault")
        XCTAssertEqual(try checking(created: 3, notes: 3).meetingsLine(in: store), "3 meetings in your vault", "all new says nothing more")
        XCTAssertEqual(try finished(created: 1, notes: 3).meetingsLine(in: store), "3 meetings in your vault")
    }

    @MainActor func testADeviceStillWithoutTheNotesSaysWhatKoreCloudHolds() async throws {
        let store = try await vault(meetings: 0)
        XCTAssertEqual(try checking(created: 4, notes: 64).meetingsLine(in: store), "64 meetings in your vault, 4 new")
        XCTAssertEqual(try finished(created: 1, notes: 1).meetingsLine(in: store), "1 meeting in your vault")
        XCTAssertEqual(try checking(created: 0, notes: 0).meetingsLine(in: store), "No meeting notes yet")
        XCTAssertEqual(try finished(created: 0, notes: 1204).meetingsLine(in: store), "\(1204.formatted()) meetings in your vault")
    }

    @MainActor func testATypeOfNoNameNeverCountsTheNotesWithNoType() async throws {
        let store = try await vault(meetings: 0)
        var status = try checking(created: 0, notes: 0)
        status.settings?.type = "#"
        XCTAssertEqual(status.meetingsLine(in: store), "No meeting notes yet")
    }

    func testTheFirstPassChecksPastMeetings() throws {
        let checking = try checking(created: 4, notes: 64)
        XCTAssertEqual(checking.rowValue, "Checking…")
        XCTAssertEqual(GranolaCloud.Status.firstPass, "Checking past meetings")
        XCTAssertTrue(checking.runLine.hasPrefix("Kore Cloud is checking past meetings, every 15 minutes. Last run "), checking.runLine)
        // The answer to connect: no run has ended yet.
        let started = try status(#"{"connected":true,"importing":false,"created":0,"notes":0,"lastRunAt":null,"lastError":null}"#)
        XCTAssertEqual(started.rowValue, "Checking…")
        XCTAssertEqual(started.runLine, "Kore Cloud is checking past meetings, every 15 minutes.")
        let finished = try finished(created: 4, notes: 64)
        XCTAssertEqual(finished.rowValue, "Every 15 minutes")
        XCTAssertTrue(finished.runLine.hasPrefix("Kore Cloud checks every 15 minutes. Last run "), finished.runLine)
    }
}
