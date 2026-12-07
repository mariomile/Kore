import Foundation

// The shapes of the provider calls Kore makes outside the chat's tool loop:
// a streamed one-shot completion (Ask AI, audio-memo formatting and naming),
// the key probe, the model list, and the speech-to-text calls. Pure: no
// network, no UI, so the unit tests can check every request and answer
// against recorded samples (KoreNativeTests).

/// One HTTP request, before it is sent.
struct WireRequest: Sendable {
    var url: URL
    var method = "POST"
    var headers: [String: String] = [:]
    var body: Data?
    var timeout: TimeInterval = 120

    var urlRequest: URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = body
        return request
    }
}

enum LLMWire {
    static let anthropicVersion = "2023-06-01"
    static let openAIResponses = URL(string: "https://api.openai.com/v1/responses")!

    /// `TRANSFORM_SYSTEM_PROMPT`: the result goes into the note verbatim, so
    /// any preamble or fence would corrupt it.
    static let transformSystemPrompt = "You transform a text selection from the user’s Markdown note. Reply with only the resulting Markdown text — no preamble, no explanation, and no wrapping code fence. Match the language of the selection unless the prompt says otherwise."

    private static func json(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    // MARK: Streamed completion

    /// A streamed one-shot completion: `system` and one user turn.
    static func textRequest(_ config: AIProviderConfig, key: String, system: String, prompt: String) -> WireRequest {
        switch config.provider {
        case .anthropic:
            return WireRequest(
                url: URL(string: "https://api.anthropic.com/v1/messages")!,
                headers: ["x-api-key": key, "anthropic-version": anthropicVersion, "content-type": "application/json"],
                body: json(["model": config.model, "max_tokens": 16_000, "stream": true, "system": system,
                            "messages": [["role": "user", "content": prompt]]]),
                timeout: 600)
        case .openai, .chatgpt:
            // Plan-billed calls (store false, stream true, no system role item)
            // and key-billed ones share one shape: the Responses API.
            return WireRequest(
                url: openAIResponses,
                headers: ["Authorization": "Bearer \(key)", "content-type": "application/json"],
                body: json(["model": config.model, "stream": true, "store": false,
                            "input": [["role": "developer", "content": system], ["role": "user", "content": prompt]]]),
                timeout: 600)
        case .google:
            return WireRequest(
                url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(config.model):streamGenerateContent?alt=sse")!,
                headers: ["x-goog-api-key": key, "content-type": "application/json"],
                body: json(["systemInstruction": ["parts": [["text": system]]],
                            "contents": [["role": "user", "parts": [["text": prompt]]]]]),
                timeout: 600)
        case .openrouter, .openAICompatible:
            var headers = ["content-type": "application/json"]
            if !key.trimmingCharacters(in: .whitespaces).isEmpty { headers["Authorization"] = "Bearer \(key)" }
            if config.provider == .openrouter {
                headers["HTTP-Referer"] = "https://github.com/mariomile/Kore"
                headers["X-OpenRouter-Title"] = "Kore"
            }
            return WireRequest(
                url: URL(string: chatCompletionsBase(config) + "/chat/completions")!,
                headers: headers,
                body: json(["model": config.model, "stream": true,
                            "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]]]),
                timeout: 600)
        }
    }

    static func chatCompletionsBase(_ config: AIProviderConfig) -> String {
        config.provider == .openrouter ? AICatalog.openRouterBaseURL : AIStore.normalizeBaseURL(config.baseURL ?? AICatalog.defaultCompatibleBaseURL)
    }

    struct StreamError: LocalizedError { let message: String; var errorDescription: String? { message } }

    /// The text one streamed `data:` payload adds, nil for events that carry
    /// none (and for `[DONE]`); throws the provider's own failure message.
    static func textDelta(_ provider: AIProviderID, payload: String) throws -> String? {
        guard payload != "[DONE]", let data = payload.data(using: .utf8),
              let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        switch provider {
        case .anthropic:
            if event["type"] as? String == "error" {
                throw StreamError(message: (event["error"] as? [String: Any])?["message"] as? String ?? "Claude stopped with an error.")
            }
            guard event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta" else { return nil }
            return delta["text"] as? String
        case .openai, .chatgpt:
            switch event["type"] as? String {
            case "response.output_text.delta": return event["delta"] as? String
            case "response.failed":
                let error = (event["response"] as? [String: Any])?["error"] as? [String: Any]
                throw StreamError(message: error?["message"] as? String ?? "The model stopped with an error.")
            case "error": throw StreamError(message: event["message"] as? String ?? "The model stopped with an error.")
            default: return nil
            }
        case .google:
            if let error = event["error"] as? [String: Any] { throw StreamError(message: error["message"] as? String ?? "Gemini stopped with an error.") }
            let candidate = (event["candidates"] as? [[String: Any]])?.first
            let parts = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            let text = parts.compactMap { $0["text"] as? String }.joined()
            return text.isEmpty ? nil : text
        case .openrouter, .openAICompatible:
            if let error = event["error"] as? [String: Any] { throw StreamError(message: error["message"] as? String ?? "The model stopped with an error.") }
            let choice = (event["choices"] as? [[String: Any]])?.first
            return (choice?["delta"] as? [String: Any])?["content"] as? String
        }
    }

    /// The provider's own words for a failed call, or nil.
    static func errorMessage(_ raw: Data) -> String? {
        guard let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else { return nil }
        if let error = json["error"] as? [String: Any] { return error["message"] as? String }
        if let error = json["error"] as? String { return error }
        return json["message"] as? String
    }

    // MARK: Key probe

    /// One authenticated GET (`keyProbe`): the model list for most
    /// providers, `/key` for OpenRouter. `invalid` are the statuses that
    /// mean "the provider rejected this key"; anything else is "can't tell".
    struct KeyProbe: Sendable { let request: WireRequest; let invalid: Set<Int> }

    static func keyProbe(provider: AIProviderID, key: String, baseURL: String?) -> KeyProbe? {
        switch provider {
        case .openai:
            return KeyProbe(request: WireRequest(url: URL(string: "https://api.openai.com/v1/models")!, method: "GET", headers: ["Authorization": "Bearer \(key)"], timeout: 20), invalid: [401, 403])
        case .anthropic:
            return KeyProbe(request: WireRequest(url: URL(string: "https://api.anthropic.com/v1/models")!, method: "GET", headers: ["x-api-key": key, "anthropic-version": anthropicVersion], timeout: 20), invalid: [401, 403])
        case .google:
            return KeyProbe(request: WireRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models")!, method: "GET", headers: ["x-goog-api-key": key], timeout: 20), invalid: [400, 401, 403])
        case .openrouter:
            return KeyProbe(request: WireRequest(url: URL(string: AICatalog.openRouterBaseURL + "/key")!, method: "GET", headers: ["Authorization": "Bearer \(key)"], timeout: 20), invalid: [401, 403])
        case .openAICompatible:
            guard let baseURL, AIStore.isHTTPBaseURL(baseURL) else { return nil }
            let headers = key.trimmingCharacters(in: .whitespaces).isEmpty ? [:] : ["Authorization": "Bearer \(key)"]
            return KeyProbe(request: WireRequest(url: URL(string: AIStore.normalizeBaseURL(baseURL) + "/models")!, method: "GET", headers: headers, timeout: 20), invalid: [401, 403])
        case .chatgpt:
            return nil
        }
    }

    enum KeyValidation: Sendable { case valid, invalid, unreachable }

    /// `nil` status: the call never got an answer (offline), so it can't tell.
    static func validation(status: Int?, invalid: Set<Int>) -> KeyValidation {
        guard let status else { return .unreachable }
        if (200..<300).contains(status) { return .valid }
        return invalid.contains(status) ? .invalid : .unreachable
    }

    // MARK: Model list

    private struct Listed { var id: String; var label: String?; var window: Int?; var release: Double? }

    private static let openAINonChat = try! NSRegularExpression(pattern: #"audio|realtime|tts|transcribe|whisper|diarize|image|search|embedding|moderation|instruct|codex|translate|chat-latest|-\d{4}-\d{2}-\d{2}$|-\d{4}$"#)
    private static let googleNonChat = try! NSRegularExpression(pattern: #"preview|exp|tts|image|embedding|live|audio|transcribe|robotics|computer-use|latest|customtools|-\d{3}$"#)

    private static func matches(_ regex: NSRegularExpression, _ s: String) -> Bool {
        regex.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    /// `listHostedModels`' merge: what a key can call now, with the catalog's
    /// labels and order for the models it knows. Nil keeps the catalog.
    static func mergeModels(provider: AIProviderID, body: Data) -> [AIModelOption]? {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return nil }
        var listed: [Listed] = []
        switch provider {
        case .openai:
            for item in object["data"] as? [[String: Any]] ?? [] {
                guard let id = item["id"] as? String, id.hasPrefix("gpt-") || id.range(of: #"^o\d"#, options: .regularExpression) != nil, !matches(openAINonChat, id) else { continue }
                listed.append(Listed(id: id, release: (item["created"] as? Double).map { $0 * 1000 }))
            }
        case .anthropic:
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let plain = ISO8601DateFormatter()
            for item in object["data"] as? [[String: Any]] ?? [] {
                guard let id = item["id"] as? String, id.hasPrefix("claude-"), id.range(of: #"-\d{8}$"#, options: .regularExpression) == nil else { continue }
                let created = (item["created_at"] as? String).flatMap { iso.date(from: $0) ?? plain.date(from: $0) }
                listed.append(Listed(id: id, label: item["display_name"] as? String, window: item["max_input_tokens"] as? Int, release: created.map { $0.timeIntervalSince1970 * 1000 }))
            }
        case .google:
            for item in object["models"] as? [[String: Any]] ?? [] {
                guard let name = item["name"] as? String else { continue }
                let id = name.hasPrefix("models/") ? String(name.dropFirst(7)) : name
                guard let version = id.range(of: #"^gemini-(\d+(?:\.\d+)?)"#, options: .regularExpression).flatMap({ Double(id[$0].dropFirst(7)) }),
                      !matches(googleNonChat, id),
                      (item["supportedGenerationMethods"] as? [String] ?? []).contains("generateContent") else { continue }
                listed.append(Listed(id: id, label: item["displayName"] as? String, window: item["inputTokenLimit"] as? Int, release: version))
            }
        case .openAICompatible:
            for item in object["data"] as? [[String: Any]] ?? [] {
                if let id = item["id"] as? String { listed.append(Listed(id: id)) }
            }
        case .openrouter, .chatgpt:
            return nil
        }
        let catalog = AICatalog.info(provider).models
        let catalogIDs = Set(catalog.map(\.id)), listedIDs = Set(listed.map(\.id))
        let releases = listed.compactMap { catalogIDs.contains($0.id) ? $0.release : nil }
        let cutoff = releases.max()
        let added = listed
            .filter { !catalogIDs.contains($0.id) }
            .filter { cutoff == nil || ($0.release ?? 0) >= cutoff! }
            .sorted { ($0.release ?? 0) > ($1.release ?? 0) }
            .prefix(50)
            .map { AIModelOption(id: $0.id, label: $0.label ?? $0.id, contextWindow: $0.window ?? 128_000) }
        let merged = Array(added) + catalog.filter { listedIDs.contains($0.id) }
        return merged.isEmpty ? nil : merged
    }

    // MARK: Speech to text

    /// `baseMimeType`: `audio/webm;codecs=opus` → `audio/webm`.
    static func baseMimeType(_ mime: String) -> String {
        (mime.split(separator: ";").first.map(String.init) ?? mime).trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// `AUDIO_EXTENSION_BY_MIME`.
    static let audioExtensions = ["audio/mp4": "m4a", "audio/webm": "webm", "audio/ogg": "ogg", "audio/wav": "wav", "audio/mpeg": "mp3"]

    static func uploadFilename(_ mime: String) -> String { "memo.\(audioExtensions[baseMimeType(mime)] ?? "m4a")" }

    /// OpenAI's transcription endpoint: a multipart form with the file and the model.
    static func openAITranscription(key: String, model: String, audio: Data, mime: String, boundary: String) -> WireRequest {
        var body = Data()
        func add(_ s: String) { body.append(Data(s.utf8)) }
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(uploadFilename(mime))\"\r\nContent-Type: \(baseMimeType(mime))\r\n\r\n")
        body.append(audio)
        add("\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\n\(model)\r\n--\(boundary)--\r\n")
        return WireRequest(url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!,
                           headers: ["Authorization": "Bearer \(key)", "Content-Type": "multipart/form-data; boundary=\(boundary)"],
                           body: body, timeout: 300)
    }

    static let geminiInstruction = "Transcribe this audio recording verbatim. Return only the transcribed text, with no commentary or formatting."
    /// Raw-audio budget for a Gemini inline request (the body stays under ~20 MB base64-encoded).
    static let geminiInlineMaxBytes = 12 * 1024 * 1024

    static func geminiTranscription(key: String, model: String, audio: Data, mime: String) -> WireRequest {
        WireRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!,
                    headers: ["x-goog-api-key": key, "Content-Type": "application/json"],
                    body: json(["contents": [["parts": [["text": geminiInstruction], ["inline_data": ["mime_type": baseMimeType(mime), "data": audio.base64EncodedString()]]]]]]),
                    timeout: 300)
    }

    /// OpenAI answers `{ "text": … }`.
    static func openAITranscript(_ body: Data) -> String? {
        ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["text"] as? String
    }

    enum GeminiTranscript: Equatable { case text(String), unrecognized, stopped(String) }

    /// Gemini answers candidates; a finish other than STOP is an incomplete
    /// transcript, deterministic for these bytes (never retried).
    static func geminiTranscript(_ body: Data) -> GeminiTranscript {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return .unrecognized }
        let candidate = (object["candidates"] as? [[String: Any]])?.first
        if let finish = candidate?["finishReason"] as? String, finish != "STOP" { return .stopped(finish) }
        let parts = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        return .text(parts.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The fates `httpError` sorts a failed transcription call into.
    enum TranscriptionFailure: Error, Equatable, LocalizedError {
        /// The key was refused: fix it.
        case auth(String)
        /// Offline, rate limit, outage, retired model: a later pass heals it.
        case network(String)
        /// The provider refused this recording itself: tombstone it.
        case rejected(String)
        /// The payload outgrew the provider: skip, never tombstone.
        case oversize(String)

        var errorDescription: String? {
            switch self { case .auth(let m), .network(let m), .rejected(let m), .oversize(let m): m }
        }
    }

    static func transcriptionFailure(provider: AIProviderID, status: Int, body: Data) -> TranscriptionFailure {
        let name = provider == .google ? "google" : "openai"
        let message = errorMessage(body) ?? String(decoding: body.prefix(200), as: UTF8.self)
        if status == 401 || status == 403 { return .auth("\(name) rejected the API key (\(status))") }
        // generativelanguage answers a bad key with 400 INVALID_ARGUMENT, not 401.
        if provider == .google, status == 400,
           let error = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["error"] as? [String: Any],
           error["status"] as? String == "INVALID_ARGUMENT", (error["message"] as? String ?? "").lowercased().contains("api key") {
            return .auth("google rejected the API key (400): \(message)")
        }
        if status == 413 { return .oversize("\(name) refused the payload size (413): \(message)") }
        if (400..<500).contains(status), ![401, 402, 403, 404, 408, 413, 429].contains(status) {
            return .rejected("\(name) rejected the recording (\(status)): \(message)")
        }
        return .network("\(name) transcription failed (\(status)): \(message)")
    }

    /// OpenAI keys scoped to a project can lack the 4o models.
    static func isModelNotFound(_ body: Data) -> Bool {
        ((((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["error"] as? [String: Any])?["code"] as? String) == "model_not_found"
    }
}
