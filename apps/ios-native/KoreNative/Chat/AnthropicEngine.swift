import Foundation

/// Claude through the Messages API, streamed over Server-Sent Events. Swift
/// has no official Anthropic SDK, so this is the documented raw HTTP shape:
/// POST /v1/messages with `stream: true`, adaptive thinking, and Kore's vault
/// tools in a loop until Claude stops asking for them.
struct AnthropicEngine: ChatEngine {
    let model: String
    let effort: ChatEffort?
    let system: String
    let key: String

    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    /// One question rarely needs more rounds of tools than this.
    private static let maxRounds = 12
    private static let maxImages = 20

    func reply(to history: [ChatMessage], tools: VaultTools) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run(history, tools: tools, continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(_ history: [ChatMessage], tools: VaultTools, _ out: AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws {
        // Earlier turns go back as plain text; this turn keeps every block
        // (thinking included) exactly as Claude sent it, as the API requires.
        // Only the latest photos go back as images (the API takes 100 per
        // request, and every turn resends them); older ones become a word.
        var photoBudget = Self.maxImages
        let sentImages: [[String]] = history.reversed().map { message in
            let names = message.images ?? []
            let kept = Array(names.suffix(max(0, photoBudget)))
            photoBudget -= kept.count
            return kept
        }.reversed()
        // Files ride with every turn: text as `<attached-file>` blocks, PDFs as
        // document blocks (newest first, within the request's byte budget).
        let fileParts = ChatFileParts.parts(history, pdf: true)
        var messages: [[String: Any]] = zip(history.indices, sentImages).compactMap { index, names in
            let message = history[index]
            var text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let dropped = (message.images?.count ?? 0) - names.count
            if dropped > 0 { text = ([dropped == 1 ? "(a photo)" : "(\(dropped) photos)"] + (text.isEmpty ? [] : [text])).joined(separator: " ") }
            // Photos go first as image blocks, the words after them.
            let images: [[String: Any]] = names.compactMap { name in
                guard let data = ChatImages.data(name) else { return nil }
                return ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": data.base64EncodedString()]]
            }
            let documents: [[String: Any]] = fileParts[index].map { part in
                switch part {
                case .text(let words): ["type": "text", "text": words]
                case .pdf(let name, let data): ["type": "document", "title": name, "source": ["type": "base64", "media_type": "application/pdf", "data": data.base64EncodedString()]]
                }
            }
            let attachments = images + documents
            if attachments.isEmpty {
                guard !text.isEmpty else { return nil }
                return ["role": message.role.rawValue, "content": text]
            }
            let words: [[String: Any]] = text.isEmpty ? [] : [["type": "text", "text": text]]
            return ["role": message.role.rawValue, "content": attachments + words]
        }
        for _ in 0..<Self.maxRounds {
            try Task.checkCancellation()
            let turn = try await stream(messages, tools: tools, out)
            messages.append(["role": "assistant", "content": turn.content])
            switch turn.stopReason {
            case "tool_use":
                var results: [[String: Any]] = []
                for block in turn.content where block["type"] as? String == "tool_use" {
                    try Task.checkCancellation()
                    guard let id = block["id"] as? String, let name = block["name"] as? String else { continue }
                    results.append(await call(name, id: id, input: turn.invalid.contains(id) ? nil : block["input"], tools: tools, out))
                }
                messages.append(["role": "user", "content": results])
            case "pause_turn": continue // a long turn the API paused: send it back to go on
            case "refusal": throw ChatError.refused
            case "max_tokens": throw ChatError.cutOff
            default: return
            }
        }
        throw ChatError.tooManySteps
    }

    /// Runs one tool and returns its `tool_result` block. A bad input or a
    /// failing tool goes back to Claude as an error so it can correct itself.
    private func call(_ name: String, id: String, input: Any?, tools: VaultTools, _ out: AsyncThrowingStream<ChatEvent, Error>.Continuation) async -> [String: Any] {
        guard let input = input as? [String: Any] else {
            out.yield(.activity(ToolActivity(tool: name, summary: "The request arrived incomplete, asking again", failed: true)))
            return ["type": "tool_result", "tool_use_id": id, "content": "INVALID_JSON: the input was not a complete JSON object. Send it again.", "is_error": true]
        }
        out.yield(.began(name, input: input))
        defer { out.yield(.ended) }
        let result = await Task.detached(priority: .userInitiated) { () -> Result<VaultTools.Output, Error> in
            Result { try tools.run(name, input: input) }
        }.value
        switch result {
        case .success(let output):
            out.report(output)
            return ["type": "tool_result", "tool_use_id": id, "content": output.text]
        case .failure(let error):
            out.yield(.activity(ToolActivity(tool: name, summary: error.localizedDescription, failed: true)))
            return ["type": "tool_result", "tool_use_id": id, "content": error.localizedDescription, "is_error": true]
        }
    }

    private struct Turn { var content: [[String: Any]]; var stopReason: String; var invalid: Set<String> }

    /// One streamed request. Text deltas reach the screen as they arrive;
    /// every block is rebuilt whole so the next request can send it back.
    private func stream(_ messages: [[String: Any]], tools: VaultTools, _ out: AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws -> Turn {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        var body: [String: Any] = [
            "model": model,
            // Thinking counts too: the top levels need the room.
            "max_tokens": effort == .xhigh || effort == .max ? 64_000 : 32_000,
            "stream": true,
            "system": system,
            "thinking": ["type": "adaptive", "display": "summarized"],
            "tools": tools.definitions,
            "messages": messages,
        ]
        body.merge(EffortWire.anthropic(effort)) { $1 }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var raw = Data()
            for try await byte in bytes { raw.append(byte); if raw.count > 16_384 { break } }
            throw ChatError.http(status, Self.message(raw, status: status))
        }

        var blocks: [Int: [String: Any]] = [:]
        var partialJSON: [Int: String] = [:]
        var stopReason = "end_turn"
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let data = payload.data(using: .utf8),
                  let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = event["type"] as? String else { continue }
            switch type {
            case "content_block_start":
                guard let index = event["index"] as? Int, let block = event["content_block"] as? [String: Any] else { continue }
                blocks[index] = block
                // A long note takes seconds to write into the call.
                if block["type"] as? String == "tool_use", let name = block["name"] as? String { out.yield(.began(name, notes: [])) }
            case "content_block_delta":
                guard let index = event["index"] as? Int, let delta = event["delta"] as? [String: Any] else { continue }
                switch delta["type"] as? String {
                case "text_delta":
                    let text = delta["text"] as? String ?? ""
                    let before = blocks[index]?["text"] as? String ?? ""
                    blocks[index]?["text"] = before + text
                    out.yield(.text(text))
                case "thinking_delta":
                    let piece = delta["thinking"] as? String ?? ""
                    let before = blocks[index]?["thinking"] as? String ?? ""
                    blocks[index]?["thinking"] = before + piece
                    if !piece.isEmpty { out.yield(.reasoning(piece)) }
                case "signature_delta":
                    blocks[index]?["signature"] = delta["signature"]
                case "input_json_delta":
                    partialJSON[index, default: ""] += delta["partial_json"] as? String ?? ""
                default: break
                }
            case "content_block_stop":
                guard let index = event["index"] as? Int, blocks[index]?["type"] as? String == "tool_use" else { continue }
                let raw = partialJSON[index] ?? ""
                // An empty input is `{}`; anything unparseable stays nil and
                // is answered with INVALID_JSON instead of being run.
                let parsed: [String: Any]? = raw.isEmpty ? [:] : (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any]
                if let parsed { blocks[index]?["input"] = parsed } else { blocks[index]?["input"] = NSNull() }
            case "message_delta":
                if let delta = event["delta"] as? [String: Any], let reason = delta["stop_reason"] as? String { stopReason = reason }
            case "error":
                let error = event["error"] as? [String: Any]
                throw ChatError.http(0, error?["message"] as? String ?? "Claude stopped with an error.")
            default: break
            }
        }
        // Blocks go back as received (citations and all). A tool input that
        // didn't parse is sent back as `{}` and answered with INVALID_JSON.
        var content = blocks.keys.sorted().compactMap { blocks[$0] }
        var invalid = Set<String>()
        for i in content.indices where content[i]["input"] is NSNull {
            content[i]["input"] = [String: Any]()
            if let id = content[i]["id"] as? String { invalid.insert(id) }
        }
        return Turn(content: content, stopReason: stopReason, invalid: invalid)
    }

    private static func message(_ raw: Data, status: Int) -> String {
        let json = try? JSONSerialization.jsonObject(with: raw) as? [String: Any]
        let message = (json?["error"] as? [String: Any])?["message"] as? String ?? ""
        switch status {
        case 401: return "The Anthropic API key was refused. Check it in Settings."
        case 429: return "Too many requests right now. Try again in a moment."
        case 529, 503: return "Claude is busy right now. Try again in a moment."
        default: return message
        }
    }
}
