import XCTest
@testable import Kore_Native

/// Calls Kore Cloud did and whose answer never came back, or that never
/// arrived: what this device believes until it hears again.
final class LostAnswerTests: XCTestCase {
    private typealias Device = (vault: Vault, engine: CloudSyncEngine)

    private let cloud = FuzzCloud()
    private var folder: URL!

    override func setUp() { folder = FileManager.default.temporaryDirectory.appendingPathComponent("lost-answer-\(UUID().uuidString)", isDirectory: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func device(_ name: String) async throws -> Device {
        let vault = Vault(root: folder.appendingPathComponent("\(name)/vault", isDirectory: true))
        try FileManager.default.createDirectory(at: vault.root, withIntermediateDirectories: true)
        let engine = CloudSyncEngine(cloud: cloud, vault: vault, state: CloudSyncState(folder: folder.appendingPathComponent("\(name)/record", isDirectory: true)))
        _ = try await engine.sync()
        return (vault, engine)
    }

    /// Pushes `path` alone, and `fault` happens to the call.
    private func flush(_ path: String, from engine: CloudSyncEngine, _ fault: FuzzCloud.Fault) async {
        await cloud.arrange(meanwhile: nil, fault: (0, fault))
        await engine.localChanged([path])
        _ = try? await engine.flush()
    }

    func testANoteMadePrivateLeavesKoreCloudThoughItsFirstPushWasNeverAnswered() async throws {
        let (phone, phoneSync) = try await device("phone"), (mac, macSync) = try await device("mac")
        try phone.append("# Doctor\n\nTuesday at nine", to: "Doctor.md")
        await flush("Doctor.md", from: phoneSync, .answerLost)
        _ = try await macSync.sync()
        try mac.append("Bring the papers", to: "Doctor.md")
        _ = try await macSync.sync()

        try phone.edit("Doctor.md") { "---\nprivate: true\n---\n" + $0 }
        _ = try await phoneSync.sync()

        let left = await cloud.notes["Doctor.md"]
        XCTAssertNil(left)
        XCTAssertTrue(try phone.read("Doctor.md").contains("Bring the papers"))
    }

    func testTheNoteLeavesThoughAnotherPushWasLostSince() async throws {
        let (phone, phoneSync) = try await device("phone")
        try phone.append("# Doctor\n\nTuesday at nine", to: "Doctor.md")
        await flush("Doctor.md", from: phoneSync, .answerLost)
        try phone.append("Second floor", to: "Doctor.md")
        await flush("Doctor.md", from: phoneSync, .lost)

        try phone.edit("Doctor.md") { "---\nprivate: true\n---\n" + $0 }
        _ = try await phoneSync.sync()

        let left = await cloud.notes["Doctor.md"]
        XCTAssertNil(left)
    }

    func testADeletionThatNeverArrivedDoesNotBringBackANoteDeletedLater() async throws {
        let (phone, phoneSync) = try await device("phone"), (mac, macSync) = try await device("mac")
        try phone.append("# Old list\n\nMilk", to: "Old list.md")
        _ = try await phoneSync.sync()
        _ = try await macSync.sync()

        let trashed = try phone.trash("Old list.md")
        await flush("Old list.md", from: phoneSync, .lost)
        try phone.restore(trashed, to: "Old list.md")
        _ = try await phoneSync.sync()

        _ = try mac.trash("Old list.md")
        _ = try await macSync.sync()
        _ = try await phoneSync.sync()

        let left = await cloud.notes["Old list.md"]
        XCTAssertNil(left)
        XCTAssertThrowsError(try phone.read("Old list.md"))
    }

    /// The phone wrote a line the mac never saw and deleted the note, its
    /// answer lost; the mac's own edit then made the note again without it.
    private func noteMadeAgainWithoutALine() async throws -> (phone: Device, trashed: String) {
        let (phone, phoneSync) = try await device("phone"), (mac, macSync) = try await device("mac")
        try phone.append("# Trip\n\nBook the train", to: "Trip.md")
        _ = try await phoneSync.sync()
        _ = try await macSync.sync()
        try phone.append("Ask about the garden", to: "Trip.md")
        _ = try await phoneSync.sync()

        let trashed = try phone.trash("Trip.md")
        await flush("Trip.md", from: phoneSync, .answerLost)
        try mac.append("Pack light", to: "Trip.md")
        _ = try await macSync.sync()
        return ((phone, phoneSync), trashed)
    }

    private func assertTheTripIsWhole(on phone: Vault, _ line: UInt = #line) async throws {
        let shared = await cloud.notes["Trip.md"]
        for text in [try phone.read("Trip.md"), shared ?? ""] {
            for words in ["Book the train", "Ask about the garden", "Pack light"] { XCTAssertEqual(text.components(separatedBy: words).count, 2, "\(words) in \(text)", line: line) }
        }
    }

    func testANotePutBackKeepsTheLineAnotherDeviceMadeItAgainWithout() async throws {
        let ((phone, sync), trashed) = try await noteMadeAgainWithoutALine()
        await cloud.arrange(meanwhile: { try? phone.restore(trashed, to: "Trip.md") }, fault: nil)
        _ = try await sync.sync()
        try await assertTheTripIsWhole(on: phone)
    }

    func testANotePutBackAndEditedKeepsThatLineToo() async throws {
        let ((phone, sync), trashed) = try await noteMadeAgainWithoutALine()
        try phone.restore(trashed, to: "Trip.md")
        try phone.append("Water the plants", to: "Trip.md")
        _ = try await sync.sync()
        try await assertTheTripIsWhole(on: phone)
    }

    func testANotePutBackAndEditedKeepsThatLineWhenItGoesUpFirst() async throws {
        let ((phone, sync), trashed) = try await noteMadeAgainWithoutALine()
        try phone.restore(trashed, to: "Trip.md")
        try phone.append("Water the plants", to: "Trip.md")
        await sync.localChanged(["Trip.md"])
        _ = try await sync.flush()
        _ = try await sync.sync()
        try await assertTheTripIsWhole(on: phone)
    }

    /// The mac deleted the note while the phone was editing it; the phone
    /// keeps it, and its push to Kore Cloud never arrives.
    private func noteKeptOverADeletion() async throws -> (phone: Device, pad: Device, agreed: String) {
        let (phone, phoneSync) = try await device("phone"), (mac, macSync) = try await device("mac")
        try phone.append("# Plan\n\nPaint the door", to: "Plan.md")
        _ = try await phoneSync.sync()
        let pad = try await device("pad")
        _ = try await macSync.sync()
        _ = try mac.trash("Plan.md")
        _ = try await macSync.sync()

        let agreed = try phone.read("Plan.md")
        try phone.append("Green", to: "Plan.md")
        await cloud.arrange(meanwhile: nil, fault: (1, .lost))
        _ = try? await phoneSync.sync()
        return ((phone, phoneSync), pad, agreed)
    }

    func testANoteKeptOverADeletionGoesUpThoughItsEditIsTakenOutAgain() async throws {
        let ((phone, sync), _, agreed) = try await noteKeptOverADeletion()
        try phone.edit("Plan.md") { _ in agreed }
        _ = try await sync.sync()

        let shared = await cloud.notes["Plan.md"]
        XCTAssertEqual(shared, agreed)
    }

    func testANoteKeptOverADeletionOnTwoDevicesIsOneNoteWithEachLineOnce() async throws {
        let ((phone, sync), pad, _) = try await noteKeptOverADeletion()
        try pad.vault.append("On Sunday", to: "Plan.md")
        _ = try await pad.engine.sync()
        _ = try await sync.sync()

        let text = try phone.read("Plan.md"), shared = await cloud.notes["Plan.md"]
        XCTAssertEqual(shared, text)
        for words in ["Paint the door", "Green", "On Sunday"] { XCTAssertEqual(text.components(separatedBy: words).count, 2, "\(words) in \(text)") }
    }

    func testANotePutBackKeepsAPropertyChangedSince() async throws {
        let (phone, sync) = try await device("phone"), (mac, macSync) = try await device("mac")
        try phone.append("---\nstatus: todo\n---\n# Trip\n\nBook the train", to: "Trip.md")
        _ = try await sync.sync()
        _ = try await macSync.sync()
        let trashed = try phone.trash("Trip.md")
        await flush("Trip.md", from: sync, .answerLost)
        try mac.append("Pack light", to: "Trip.md")
        _ = try await macSync.sync()

        try phone.restore(trashed, to: "Trip.md")
        try phone.edit("Trip.md") { $0.replacingOccurrences(of: "todo", with: "done") }
        _ = try await sync.sync()

        let text = try phone.read("Trip.md")
        XCTAssertTrue(text.contains("status: done") && text.contains("Pack light"), text)
    }

    func testANoteMadePublicAgainKeepsItsLineThoughItsDeletionWasSentTwice() async throws {
        let (phone, sync) = try await device("phone"), (mac, macSync) = try await device("mac"), (pad, padSync) = try await device("pad")
        try phone.append("# Trip\n\nBook the train", to: "Trip.md")
        for engine in [sync, macSync, padSync] { _ = try await engine.sync() }
        try phone.append("Ask about the garden", to: "Trip.md")
        _ = try await sync.sync()
        _ = try await macSync.sync()
        try mac.append("Pack light", to: "Trip.md")
        _ = try await macSync.sync()

        let open = try phone.read("Trip.md")
        try phone.edit("Trip.md") { "---\nprivate: true\n---\n" + $0 }
        // The first deletion meets the mac's edit; the second lands, unanswered.
        await cloud.arrange(meanwhile: nil, fault: (1, .answerLost))
        await sync.localChanged(["Trip.md"])
        _ = try? await sync.flush()
        try pad.append("Water the plants", to: "Trip.md")
        _ = try await padSync.sync()

        try phone.edit("Trip.md") { _ in open }
        _ = try await sync.sync()
        XCTAssertTrue(try phone.read("Trip.md").contains("Ask about the garden"))
    }

    func testANoteKeptOverADeletionFollowsItsLaterMove() async throws {
        let ((phone, sync), pad, _) = try await noteKeptOverADeletion()
        await flush("Plan.md", from: sync, .answerLost)
        _ = try await pad.engine.sync()
        _ = try pad.vault.move("Plan.md", toFolder: "Old")
        _ = try await pad.engine.sync()
        try phone.append("On Sunday", to: "Plan.md")
        _ = try await sync.sync()

        let shared = await cloud.notes
        XCTAssertEqual(Array(shared.keys), ["Old/Plan.md"])
        XCTAssertTrue(shared["Old/Plan.md"]?.contains("On Sunday") ?? false, "\(shared)")
    }

    func testANoteKeptOverADeletionKeepsItsPropertyAndWhatItTookOut() async throws {
        let (phone, sync) = try await device("phone"), (mac, macSync) = try await device("mac")
        try phone.append("---\nstatus: todo\n---\n# Plan\n\nPaint the door\n\nCall the painter", to: "Plan.md")
        _ = try await sync.sync()
        _ = try await macSync.sync()
        let trashed = try mac.trash("Plan.md")
        _ = try await macSync.sync()

        try phone.edit("Plan.md") { $0.replacingOccurrences(of: "todo", with: "done").replacingOccurrences(of: "\n\nCall the painter", with: "") }
        await cloud.arrange(meanwhile: nil, fault: (1, .lost))
        _ = try? await sync.sync()
        try mac.restore(trashed, to: "Plan.md")
        _ = try await macSync.sync()
        _ = try await sync.sync()

        let text = try phone.read("Plan.md")
        XCTAssertTrue(text.contains("status: done"), text)
        XCTAssertFalse(text.contains("Call the painter"), text)
    }
}
