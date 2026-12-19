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
    /// Set when the microphone was refused; the panel says so.
    private(set) var denied = false

    static let barCount = 44

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var startedAt = Date()
    /// Where `finish` files the memo: the vault open when recording began.
    @ObservationIgnored private var vault: Vault?
    @ObservationIgnored private var activity: Activity<RecordingActivityAttributes>?

    init() {
        RecordingBridge.shared.stop = { [weak self] in
            guard let self, self.recording else { return false }
            return (try? self.finish()) ?? false
        }
    }

    func start(vault: Vault) async {
        guard !recording else { return }
        self.vault = vault
        guard await AVAudioApplication.requestRecordPermission() else { denied = true; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("memo-\(UUID().uuidString).m4a")
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1,
                                           AVEncoderBitRateKey: 48_000, AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.record() else { denied = true; return }
            self.recorder = recorder
            fileURL = url
            startedAt = Date()
            elapsed = 0
            levels = Array(repeating: 0, count: Self.barCount)
            recording = true
            startActivity()
            timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        } catch {
            denied = true
        }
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
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        defer { fileURL = nil }
        return fileURL
    }

    func cancel() {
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
