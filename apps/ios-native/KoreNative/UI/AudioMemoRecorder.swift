import ActivityKit
import AVFoundation
import Foundation
import Observation

// MARK: - Recording

/// The microphone, written to an `.m4a`, with a live level for the waveform.
@MainActor
@Observable
final class AudioMemoRecorder {
    /// The one microphone: the capture sheet, the Live Activity's Stop, Siri
    /// and the widget all drive this recorder.
    static let shared = AudioMemoRecorder()

    private(set) var recording = false
    private(set) var elapsed: TimeInterval = 0
    /// The last few moments of input level, 0 to 1, oldest first.
    private(set) var levels: [Float] = Array(repeating: 0, count: AudioMemoRecorder.barCount)
    /// Why it is not recording; the panel says so.
    private(set) var failure: Failure?

    enum Failure { case notAllowed, notStarted }

    static let barCount = 44

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var startedAt = Date()
    /// Where `finish` files the memo: the vault open when recording began.
    @ObservationIgnored private var vault: Vault?
    @ObservationIgnored private var activity: Activity<RecordingActivityAttributes>?

    /// Goes up with each start and cancel: an older start stops counting.
    @ObservationIgnored private var attempt = 0
    /// Whether the newest start is still opening the microphone.
    @ObservationIgnored private var opening = false
    /// The microphone opens and is let go here, one call after the other.
    @ObservationIgnored private let queue = DispatchQueue(label: "app.kore.audio-memo", qos: .userInitiated)
    @ObservationIgnored private let allowed: () async -> Bool
    @ObservationIgnored private let openMicrophone: @Sendable (URL) throws -> AVAudioRecorder
    @ObservationIgnored private let patience: Duration

    init(allowed: @escaping () async -> Bool = { await AVAudioApplication.requestRecordPermission() },
         openMicrophone: @escaping @Sendable (URL) throws -> AVAudioRecorder = { try AudioMemoRecorder.record(to: $0) },
         patience: Duration = .seconds(5)) {
        self.allowed = allowed
        self.openMicrophone = openMicrophone
        self.patience = patience
        RecordingBridge.shared.stop = { [weak self] in
            guard let self, self.recording else { return false }
            return (try? self.finish()) ?? false
        }
    }

    func start(vault: Vault) async {
        guard !recording else { return }
        attempt += 1
        let mine = attempt
        opening = true
        defer { if mine == attempt { opening = false } }
        failure = nil
        self.vault = vault
        guard await allowed() else {
            if mine == attempt { failure = .notAllowed }
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("memo-\(UUID().uuidString).m4a")
        let opened = await open(url)
        // Cancelled, or started again, while it opened.
        guard mine == attempt else { discard(opened); return }
        guard let opened else { failure = .notStarted; return }
        recorder = opened
        fileURL = url
        startedAt = Date()
        elapsed = 0
        levels = Array(repeating: 0, count: Self.barCount)
        recording = true
        startActivity()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// The recorder, running; nil when the microphone did not start within
    /// `patience`. iOS can hold the call for half a minute before it fails, so
    /// it runs off the main thread and one that starts too late is let go.
    private func open(_ url: URL) async -> AVAudioRecorder? {
        let answer = FirstAnswer()
        let openMicrophone = self.openMicrophone, patience = self.patience
        return await withCheckedContinuation { continuation in
            answer.continuation = continuation
            queue.async {
                let opened = Microphone(recorder: try? openMicrophone(url))
                Task { @MainActor in
                    if !answer.give(opened.recorder) { self.discard(opened.recorder) }
                }
            }
            Task {
                try? await Task.sleep(for: patience)
                answer.give(nil)
            }
        }
    }

    private func discard(_ late: AVAudioRecorder?) {
        guard let late else { return }
        late.stop()
        try? FileManager.default.removeItem(at: late.url)
        if !recording, !opening { queue.async { Self.releaseSession() } }
    }

    nonisolated private static func releaseSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Waits until the microphone runs, or throws.
    nonisolated private static func record(to url: URL) throws -> AVAudioRecorder {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        var running = false
        defer { if !running { releaseSession() } }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1,
                                       AVEncoderBitRateKey: 48_000, AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.isMeteringEnabled = true
        guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
        running = true
        return recorder
    }

    private func tick() {
        guard let recorder, recording else { return }
        recorder.updateMeters()
        // -50 dB is silence for a voice; 0 is the loudest.
        let level = max(0, min(1, (recorder.averagePower(forChannel: 0) + 50) / 50))
        levels.removeFirst()
        levels.append(level)
        elapsed = Date().timeIntervalSince(startedAt)
    }

    /// Stops and returns the recording's temporary file; nil when nothing was recorded.
    func stop() -> URL? {
        guard recording else { return nil }
        elapsed = Date().timeIntervalSince(startedAt)
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder = nil
        recording = false
        endActivity()
        Self.releaseSession()
        defer { fileURL = nil }
        return fileURL
    }

    func cancel() {
        attempt += 1
        opening = false
        if let url = stop() { try? FileManager.default.removeItem(at: url) }
    }

    /// Stops and files the recording under `audio-memos/`, then starts the
    /// transcription pass. False when it was too short to keep.
    @discardableResult
    func finish() throws -> Bool {
        let length = elapsed
        guard let file = stop() else { return false }
        guard length >= 0.5, let vault else {
            try? FileManager.default.removeItem(at: file)
            return false
        }
        _ = try AudioMemos.capture(file, in: vault)
        Task { await AudioMemos.shared.reconcile(vault: vault, asked: true) }
        return true
    }

    // The Live Activity: the Lock Screen banner and the Dynamic Island, with
    // Stop. A recording started with the app away keeps it visible.
    private func startActivity() {
        for old in Activity<RecordingActivityAttributes>.activities { Task { await old.end(nil, dismissalPolicy: .immediate) } }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = ActivityContent(state: RecordingActivityAttributes.ContentState(startedAt: startedAt), staleDate: nil)
        activity = try? Activity.request(attributes: RecordingActivityAttributes(), content: content)
    }

    private func endActivity() {
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}

/// Hands the recorder from the queue that opened it to the main thread.
private struct Microphone: @unchecked Sendable { let recorder: AVAudioRecorder? }

/// One question, answered once: by the microphone or by the clock.
@MainActor
private final class FirstAnswer {
    var continuation: CheckedContinuation<AVAudioRecorder?, Never>?

    /// False when it was answered already.
    @discardableResult
    func give(_ recorder: AVAudioRecorder?) -> Bool {
        guard let continuation else { return false }
        self.continuation = nil
        continuation.resume(returning: recorder)
        return true
    }
}
