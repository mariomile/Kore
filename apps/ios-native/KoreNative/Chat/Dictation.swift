import AVFoundation
import Observation
import Speech

/// Speech to text on the iPhone (on-device recognition when the language
/// supports it), for the chat's mic and the voice memo capture. The words
/// arrive live in `text`; `stop()` ends the take.
@MainActor
@Observable
final class Dictation {
    private(set) var listening = false
    private(set) var text = ""
    /// The microphone's level, 0 to 1, for the live waveform.
    private(set) var level: Float = 0
    /// Set when the microphone or speech recognition was refused; the screen clears it.
    var denied = false

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    /// `finish()` waiting for the recognizer's last words.
    @ObservationIgnored private var finalWaiter: CheckedContinuation<Void, Never>?

    enum Access { case unknown, granted, refused }

    /// Whether Kore may listen and write down what it hears.
    static var access: Access {
        if script != nil { return .granted }
        let speech = SFSpeechRecognizer.authorizationStatus(), microphone = AVAudioApplication.shared.recordPermission
        if speech == .authorized, microphone == .granted { return .granted }
        return speech == .denied || speech == .restricted || microphone == .denied ? .refused : .unknown
    }

    /// Asks for what is still missing. False when either was refused.
    static func askAccess() async -> Bool {
        let speech = await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0) } }
        guard speech == .authorized else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    /// What is said never leaves the device: its language is understood here.
    static var staysOnDevice: Bool { script != nil || SFSpeechRecognizer()?.supportsOnDeviceRecognition == true }

    /// Words heard in place of the microphone's, one by one: a simulator has no voice.
    private static var script: String? { UserDefaults.standard.string(forKey: "KoreDictationScript").flatMap { $0.isEmpty ? nil : $0 } }

    private func play(_ script: String) {
        listening = true
        Task {
            let words = script.split(separator: " ")
            for count in 1...words.count {
                guard listening else { return }
                text = words.prefix(count).joined(separator: " ")
                level = [0.7, 0.35, 0.9, 0.5][count % 4]
                try? await Task.sleep(for: .milliseconds(170))
            }
            level = 0
        }
    }

    func toggle() async {
        if listening { stop() } else { await start() }
    }

    func start() async {
        guard !listening else { return }
        text = ""
        if let script = Self.script { return play(script) }
        guard await Self.askAccess(), let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            denied = true
            return
        }
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            #endif
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
            self.request = request
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                request.append(buffer)
                let level = Self.level(buffer)
                Task { @MainActor in self?.level = level }
            }
            engine.prepare()
            try engine.start()
            listening = true
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    // A late callback from an earlier take must not touch this one.
                    guard let self, self.request === request else { return }
                    if let result { self.text = result.bestTranscription.formattedString }
                    if error != nil || result?.isFinal == true {
                        self.resumeWaiter()
                        self.stop()
                    }
                }
            }
        } catch {
            stop()
        }
    }

    /// Ends the take and waits (up to 1.5 s) for the recognizer's final
    /// words, which arrive after the audio stops; then returns the text.
    func finish() async -> String {
        guard listening else { return text }
        guard request != nil else {
            listening = false
            level = 0
            return text
        }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        listening = false
        // Called off once the words are here: left running, it would cut the next take's wait short.
        let timeout = Task { @MainActor in
            guard (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
            self.resumeWaiter()
        }
        await withCheckedContinuation { finalWaiter = $0 }
        timeout.cancel()
        stop()
        return text
    }

    private func resumeWaiter() {
        finalWaiter?.resume()
        finalWaiter = nil
    }

    func stop() {
        guard listening || request != nil else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        request = nil
        task?.finish()
        task = nil
        listening = false
        level = 0
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private nonisolated static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        let rms = (sum / Float(buffer.frameLength)).squareRoot()
        return min(1, rms * 12)
    }
}
