import Foundation

/// The network side of Kore's provider calls: which credential a provider
/// entry sends, a streamed one-shot completion, the key probe, the live model
/// list and the speech-to-text calls. The request shapes themselves are in
/// `LLMWire` (pure, unit-tested); this file only sends them.
enum LLM {
    struct Failure: LocalizedError {
        let message: String
        /// The provider's HTTP status, nil when it never answered.
        var status: Int? = nil
        var errorDescription: String? { message }
        /// The provider's own trouble, not the request's.
        var busy: Bool { status.map { (500...599).contains($0) } ?? false }
        /// The provider refused this very request: asking again cannot help.
        var isRefusal: Bool { status.map { (400..<500).contains($0) && ![401, 403, 408, 429].contains($0) } ?? false }
    }

    /// The App Review demo key: nothing leaves the device (`app-review-demo.ts`).
    static let demoReply = "This is Kore’s App Review demo mode. This reply was generated locally and nothing left the device. With a real API key, Kore answers from your own notes, and notes marked private never leave the device."
    static let demoTranscript = "This is a demo transcription produced by Kore’s App Review demo key. No audio left the device and no AI provider was called."

    /// What the entry sends as its credential: the stored key, or the
    /// ChatGPT plan's fresh access token.
    static func credential(for config: AIProviderConfig) async throws -> String {
        if config.provider == .chatgpt {
            guard let token = try await ChatGPTAuth.accessToken() else {
                throw Failure(message: "ChatGPT is signed out. Sign in again in Settings, AI.")
            }
            return token
        }
        guard let key = AIStore.shared.apiKey(for: config) else {
            throw Failure(message: "No API key for \(config.label). Add one in Settings, AI.")
        }
        return key
    }

    static func isDemo(_ key: String) -> Bool { key == AICatalog.demoKey }

    /// A credential never travels over plain http beyond the local network.
    static func checkTransport(_ config: AIProviderConfig, key: String) throws {
        if config.provider == .openAICompatible, !key.isEmpty, let base = config.baseURL, AIStore.isPlainHTTPPublic(base) {
            throw Failure(message: AIStore.plainHTTPKeyRefusal)
        }
    }

    static func httpFailure(_ status: Int, _ raw: Data, provider: AIProviderID) -> Failure {
        let said = LLMWire.errorMessage(raw)
        switch status {
        case 401, 403: return Failure(message: "\(AICatalog.info(provider).label) refused the credentials. Check them in Settings, AI.", status: status)
        case 429: return Failure(message: "Too many requests right now. Try again in a moment.", status: status)
        case 500...599: return Failure(message: said ?? "\(AICatalog.info(provider).label) is busy right now. Try again in a moment.", status: status)
        default: return Failure(message: said ?? "The request failed (\(status)).", status: status)
        }
    }

    /// An error the provider reports inside an answer it had begun, where the
    /// only word for the status is a code or a type of its own.
    static func midway(_ error: [String: Any]?) -> Failure {
        let busy = [error?["code"], error?["type"]].contains { ["server_error", "api_error", "overloaded_error"].contains($0 as? String) }
        return Failure(message: error?["message"] as? String ?? "The model stopped with an error.", status: error?["code"] as? Int ?? (busy ? 503 : nil))
    }

    // MARK: Streamed completion

    /// A one-shot streamed completion on `config`: text arrives as it is written.
    static func stream(_ config: AIProviderConfig, system: String, prompt: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let key = try await credential(for: config)
                    if isDemo(key) {
                        for word in demoReply.split(separator: " ", omittingEmptySubsequences: false).enumerated() {
                            try Task.checkCancellation()
                            try await Task.sleep(for: .milliseconds(25))
                            continuation.yield((word.offset == 0 ? "" : " ") + word.element)
                        }
                        continuation.finish()
                        return
                    }
                    try checkTransport(config, key: key)
                    let request = LLMWire.textRequest(config, key: key, system: system, prompt: prompt).urlRequest
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        var raw = Data()
                        for try await byte in bytes { raw.append(byte); if raw.count > 16_384 { break } }
                        throw httpFailure(status, raw, provider: config.provider)
                    }
                    for try await line in bytes.wireLines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if let delta = try LLMWire.textDelta(config.provider, payload: payload), !delta.isEmpty { continuation.yield(delta) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The whole answer of a one-shot completion.
    static func complete(_ config: AIProviderConfig, system: String, prompt: String) async throws -> String {
        var text = ""
        for try await delta in stream(config, system: system, prompt: prompt) { text += delta }
        return text
    }

    // MARK: Key probe and model list

    /// Whether the provider accepts this key (`validateApiKey`): a short
    /// authenticated call, so a typo is caught before it is stored.
    static func validate(provider: AIProviderID, key: String, baseURL: String?) async -> LLMWire.KeyValidation {
        if isDemo(key) { return .valid }
        guard let probe = LLMWire.keyProbe(provider: provider, key: key, baseURL: baseURL) else { return .unreachable }
        let status = (try? await URLSession.shared.data(for: probe.request.urlRequest))
            .flatMap { ($0.1 as? HTTPURLResponse)?.statusCode }
        return LLMWire.validation(status: status, invalid: probe.invalid)
    }

    /// Fetches what this entry's credentials can call now and keeps it for
    /// the pickers (`listHostedModels`); the catalog stays when anything fails.
    static func refreshModels(_ config: AIProviderConfig) async {
        guard let key = try? await credential(for: config), !isDemo(key) else { return }
        if config.provider == .chatgpt {
            let slugs = await ChatGPTAuth.models(token: key)
            if !slugs.isEmpty { AIStore.shared.setLive(slugs.map { AIModelOption(id: $0, label: AICatalog.modelLabel(.chatgpt, $0), contextWindow: 0) }, for: config.id) }
            return
        }
        guard (try? checkTransport(config, key: key)) != nil, let probe = modelsRequest(config, key: key),
              let (data, response) = try? await URLSession.shared.data(for: probe.urlRequest),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let merged = LLMWire.mergeModels(provider: config.provider, body: data) else { return }
        AIStore.shared.setLive(merged, for: config.id)
    }

    private static func modelsRequest(_ config: AIProviderConfig, key: String) -> WireRequest? {
        switch config.provider {
        case .openrouter:
            return WireRequest(url: URL(string: AICatalog.openRouterBaseURL + "/models")!, method: "GET", headers: ["Authorization": "Bearer \(key)"], timeout: 20)
        case .openai, .anthropic, .google, .openAICompatible:
            // The probe is the model list for these.
            return LLMWire.keyProbe(provider: config.provider, key: key, baseURL: config.baseURL)?.request
        case .chatgpt:
            return nil
        }
    }

    // MARK: Speech to text

    /// One transcription call; throws `LLMWire.TranscriptionFailure`.
    static func transcribe(provider: AIProviderID, key: String, model: String, audio: Data, mime: String) async throws -> String {
        if isDemo(key) { return demoTranscript }
        let request: WireRequest
        if provider == .google {
            guard audio.count <= LLMWire.geminiInlineMaxBytes else {
                throw LLMWire.TranscriptionFailure.oversize("google inline audio limit: \(audio.count) bytes")
            }
            request = LLMWire.geminiTranscription(key: key, model: model, audio: audio, mime: mime)
        } else {
            request = LLMWire.openAITranscription(key: key, model: model, audio: audio, mime: mime, boundary: "kore-\(UUID().uuidString)")
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request.urlRequest) } catch {
            throw LLMWire.TranscriptionFailure.network("transcription request failed: \(error.localizedDescription)")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            // A retired or unavailable model: one retry on the provider's stable fallback.
            let fallback = provider == .google ? AICatalog.googleTranscriptionFallback : AICatalog.openAITranscriptionFallback
            let gone = provider == .google ? status == 404 : LLMWire.isModelNotFound(data)
            if gone, model != fallback { return try await transcribe(provider: provider, key: key, model: fallback, audio: audio, mime: mime) }
            throw LLMWire.transcriptionFailure(provider: provider, status: status, body: data)
        }
        if provider == .google {
            switch LLMWire.geminiTranscript(data) {
            case .text(let text): return text
            case .unrecognized: throw LLMWire.TranscriptionFailure.rejected("google answered with an unreadable transcript")
            case .stopped(let reason): throw LLMWire.TranscriptionFailure.rejected("google stopped the transcript (\(reason))")
            }
        }
        guard let text = LLMWire.openAITranscript(data) else {
            throw LLMWire.TranscriptionFailure.rejected("openai answered with an unreadable transcript")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
