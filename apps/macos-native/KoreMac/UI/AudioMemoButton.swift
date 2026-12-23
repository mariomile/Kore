import AVFoundation
import SwiftUI

/// The Mac's microphone, written to an `.m4a` with a live level: the iPhone's
/// recorder without the audio session and the Live Activity. Filing,
/// transcribing and the note are the shared pipeline (Chat/AudioMemos.swift).
@MainActor
@Observable
final class MacMemoRecorder {
    static let shared = MacMemoRecorder()
    static let barCount = 36

    private(set) var recording = false
    private(set) var elapsed: TimeInterval = 0
    private(set) var levels: [Float] = Array(repeating: 0, count: MacMemoRecorder.barCount)
    /// The microphone was refused: System Settings, Privacy, Microphone.
    var denied = false

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var vault: Vault?
    /// macOS is asking about the microphone.
    @ObservationIgnored private var asking = false

    func start(vault: Vault) async {
        guard !recording, !asking else { return }
        self.vault = vault
        #if DEBUG
        // The UI flows run where no microphone can be allowed: the panel, no take.
        if UserDefaults.standard.bool(forKey: "KoreDemoMic") { elapsed = 0; recording = true; return }
        #endif
        asking = true
        let allowed = await AVCaptureDevice.requestAccess(for: .audio)
        // A second press while macOS asked took the ask back (Tauri).
        guard asking else { return }
        asking = false
        guard allowed else { denied = true; return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("memo-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1,
                                       AVEncoderBitRateKey: 48_000, AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue]
        guard let recorder = try? AVAudioRecorder(url: url, settings: settings) else { denied = true; return }
        recorder.isMeteringEnabled = true
        guard recorder.record() else { denied = true; return }
        self.recorder = recorder
        fileURL = url
        startedAt = Date()
        elapsed = 0
        levels = Array(repeating: 0, count: Self.barCount)
        recording = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// Starts a memo, or stops and saves the one running: the mic, ⇧⌘R and the palette.
    func toggle(vault: Vault) {
        if recording { finish() } else if asking { asking = false } else { Task { await start(vault: vault) } }
    }

    private func tick() {
        guard let recorder, recording else { return }
        recorder.updateMeters()
        // -50 dB is silence for a voice; 0 is the loudest.
        levels.removeFirst()
        levels.append(max(0, min(1, (recorder.averagePower(forChannel: 0) + 50) / 50)))
        elapsed = Date().timeIntervalSince(startedAt)
    }

    private func stop() -> URL? {
        guard recording else { return nil }
        elapsed = Date().timeIntervalSince(startedAt)
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder = nil
        recording = false
        defer { fileURL = nil }
        return fileURL
    }

    func cancel() {
        if let url = stop() { try? FileManager.default.removeItem(at: url) }
    }

    /// Files the take in the attachment folder and starts the transcription pass.
    func finish() {
        let length = elapsed
        guard let file = stop() else { return }
        guard length >= 0.5, let vault, (try? AudioMemos.capture(file, in: vault)) != nil else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        Task { await AudioMemos.shared.reconcile(vault: vault, asked: true) }
    }
}

/// The microphone beside the sidebar's search (audio-memo-button.tsx): a
/// click starts a memo; recording, it turns into the red stop with the
/// recording panel under it. Memos queue, so the next can start at once.
struct AudioMemoButton: View {
    @Environment(VaultStore.self) private var store
    @State private var recorder = MacMemoRecorder.shared
    @State private var memos = AudioMemos.shared
    @State private var hovering = false

    var body: some View {
        Button {
            recorder.toggle(vault: store.vault)
        } label: {
            KoreIcon(name: recorder.recording ? "Stop" : "Microphone", size: 16)
                .foregroundStyle(recorder.recording ? MacTokens.destructive : hovering ? MacTokens.textSecondary : MacTokens.textMuted)
                .frame(width: 32, height: 32)
                .background(Circle().fill(hovering || recorder.recording ? MacTokens.surfaceHover : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
        .iconHelp(recorder.recording ? "Stop and save the memo" : "Record audio memo  ⇧⌘R")
        .popover(isPresented: .constant(recorder.recording || recorder.denied || busy), arrowEdge: .bottom) {
            RecordingPanel(recorder: recorder, status: memos.status)
        }
        .task {
            // Memos left from an earlier session (offline, no provider yet).
            await AudioMemos.shared.reconcile(vault: store.vault, asked: false)
        }
    }

    private var busy: Bool {
        if case .transcribing = memos.status { true } else { false }
    }
}

/// The panel under the mic (recording-popover.tsx): the live waveform and
/// the time while recording, else what the memos are waiting on.
private struct RecordingPanel: View {
    let recorder: MacMemoRecorder
    let status: AudioMemos.Status

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            if recorder.recording {
                HStack(spacing: MacTokens.space2) {
                    Circle().fill(MacTokens.destructive).frame(width: 8, height: 8)
                    Text(Self.clock(recorder.elapsed))
                        .font(MacTokens.font(MacTokens.textSm, .medium))
                        .monospacedDigit()
                        .foregroundStyle(MacTokens.text)
                    Spacer()
                }
                // The bars share the panel's width, however many there are.
                HStack(spacing: 3) {
                    ForEach(Array(recorder.levels.enumerated()), id: \.offset) { _, level in
                        Capsule()
                            .fill(MacTokens.accent)
                            .frame(maxWidth: .infinity)
                            .frame(height: 3 + CGFloat(level) * 37)
                    }
                }
                .frame(height: 40)
                HStack {
                    // Its word, not its capsule, stands on the panel's margin.
                    SettingsButton(title: "Cancel", kind: .quiet) { recorder.cancel() }
                        .padding(.leading, -MacTokens.space3)
                    Spacer()
                    SettingsButton(title: "Save", kind: .primary) { recorder.finish() }
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("memo.save")
                }
            } else if recorder.denied {
                Text("Kore can't use the microphone. Allow it in System Settings, Privacy & Security, Microphone.")
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                SettingsButton(title: "OK") { recorder.denied = false }
            } else {
                HStack(spacing: MacTokens.space2) {
                    ProgressView().controlSize(.small)
                    Text(Self.label(status))
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                }
            }
        }
        .popoverCard(width: 264)
    }

    static func clock(_ t: TimeInterval) -> String {
        String(format: "%d:%02d", Int(t) / 60, Int(t) % 60)
    }

    static func label(_ status: AudioMemos.Status) -> String {
        switch status {
        case .transcribing(let n): n == 1 ? "Transcribing the memo…" : "Transcribing \(n) memos…"
        case .waiting(let why), .failed(let why): why
        case .idle: "Saved."
        }
    }
}
