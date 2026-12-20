import AVFoundation
import XCTest
@testable import Kore_Native

/// A microphone that does not start says so, at once, and only a refused
/// permission sends the person to Settings.
@MainActor
final class AudioMemoRecorderTests: XCTestCase {
    private let vault = Vault(root: FileManager.default.temporaryDirectory)
    private var bridged: (() -> Bool)?

    override func setUp() async throws { bridged = RecordingBridge.shared.stop }
    override func tearDown() async throws { RecordingBridge.shared.stop = bridged }

    nonisolated private static func idle(_ url: URL) throws -> AVAudioRecorder {
        try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1])
    }

    func testARefusedPermissionIsTheOnlyOneAboutSettings() async {
        let recorder = AudioMemoRecorder(allowed: { false }, openMicrophone: { _ in XCTFail("never opened"); throw CocoaError(.featureUnsupported) })
        await recorder.start(vault: vault)
        XCTAssertEqual(recorder.failure, .notAllowed)
    }

    func testAMicrophoneThatFailsSaysSo() async {
        let recorder = AudioMemoRecorder(allowed: { true }, openMicrophone: { _ in throw CocoaError(.featureUnsupported) })
        await recorder.start(vault: vault)
        XCTAssertEqual(recorder.failure, .notStarted)
        XCTAssertFalse(recorder.recording)
    }

    func testAStuckMicrophoneIsNotWaitedForNorKeptLater() async throws {
        let opened = expectation(description: "opened late")
        let recorder = AudioMemoRecorder(allowed: { true }, openMicrophone: { url in
            XCTAssertFalse(Thread.isMainThread, "the app stays usable")
            Thread.sleep(forTimeInterval: 1)
            defer { opened.fulfill() }
            return try Self.idle(url)
        }, patience: .milliseconds(100))
        let began = ContinuousClock.now
        await recorder.start(vault: vault)
        XCTAssertLessThan(ContinuousClock.now - began, .milliseconds(800))
        XCTAssertEqual(recorder.failure, .notStarted)
        await fulfillment(of: [opened], timeout: 5)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(recorder.recording, "one that starts after the error is let go")
    }

    func testCancelWhileItOpensRecordsNothing() async throws {
        let recorder = AudioMemoRecorder(allowed: { true }, openMicrophone: { url in
            Thread.sleep(forTimeInterval: 0.4)
            return try Self.idle(url)
        })
        let start = Task { await recorder.start(vault: vault) }
        try await Task.sleep(for: .milliseconds(100))
        recorder.cancel()
        await start.value
        XCTAssertFalse(recorder.recording)
        XCTAssertNil(recorder.failure)
    }

    func testTryingAgainClearsTheError() async {
        var allowed = false
        let recorder = AudioMemoRecorder(allowed: { allowed }, openMicrophone: { try Self.idle($0) })
        await recorder.start(vault: vault)
        XCTAssertEqual(recorder.failure, .notAllowed)
        allowed = true
        await recorder.start(vault: vault)
        XCTAssertNil(recorder.failure)
        XCTAssertTrue(recorder.recording)
        recorder.cancel()
        XCTAssertFalse(recorder.recording)
    }
}
