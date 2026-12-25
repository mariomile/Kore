import XCTest
@testable import Kore_Native

/// Calls Kore Cloud did and whose answer never came back, or that never
/// arrived: what this device believes until it hears again.
final class LostAnswerTests: XCTestCase {
    private let cloud = FuzzCloud()
    private var folder: URL!

    override func setUp() { folder = FileManager.default.temporaryDirectory.appendingPathComponent("lost-answer-\(UUID().uuidString)", isDirectory: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func device(_ name: String) async throws -> (vault: Vault, engine: CloudSyncEngine) {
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
}
