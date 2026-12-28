import Foundation
import Speech

/// Apple's recognizer, on the device: nothing leaves it.
enum OnDeviceSpeech {
    struct Unavailable: Error { let message: String }

    /// Whether speech recognition was turned off for Kore.
    static var isRefused: Bool { [.denied, .restricted].contains(SFSpeechRecognizer.authorizationStatus()) }

    /// The words of the recording at `url`, empty when nobody speaks in it.
    static func transcribe(_ url: URL, language: String) async throws -> String {
        let status = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard status == .authorized else { throw Unavailable(message: "Speech recognition is off for Kore. Turn it on in Settings.") }
        let locale = language.isEmpty ? Locale.current : Locale(identifier: language)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw Unavailable(message: "This iPhone has no on-device speech model for \(locale.identifier). Add an OpenAI or Gemini model in Settings, AI, or pick another language.")
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        request.shouldReportPartialResults = false
        return try await withCheckedThrowingContinuation { continuation in
            var finished = false
            recognizer.recognitionTask(with: request) { result, error in
                guard !finished else { return }
                if let result, result.isFinal {
                    finished = true
                    continuation.resume(returning: result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines))
                } else if let error {
                    finished = true
                    // No speech in the recording is an empty transcript, not a failure.
                    let code = (error as NSError).code
                    if code == 1110 || code == 203 { continuation.resume(returning: "") } else {
                        continuation.resume(throwing: LLMWire.TranscriptionFailure.rejected("on-device recognition failed: \(error.localizedDescription)"))
                    }
                }
            }
        }
    }
}
