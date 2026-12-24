import Foundation

// The chat on the providers other than Anthropic: the same vault tools in a
// loop until the model stops asking for them, over each provider's wire
// format. OpenAI (key or ChatGPT plan) speaks the Responses API, OpenRouter
// and OpenAI-compatible endpoints speak chat completions, Google speaks
// streamGenerateContent. Anthropic keeps its own engine (AnthropicEngine).

/// Picks the engine for a provider entry. With a checkpoint of the same model,
/// the reply goes on from there instead of starting over.
enum ProviderEngine {
    static func make(_ config: AIProviderConfig, key: String, system: String, effort: ChatEffort?, wire: ModelWire = .live, from checkpoint: ReplyCheckpoint? = nil) -> ChatEngine {
        switch config.provider {
        case .anthropic: AnthropicEngine(model: config.model, effort: effort, system: system, key: key, wire: wire, checkpoint: checkpoint)
        case .openai, .chatgpt: ResponsesEngine(config: config, system: system, effort: effort, wire: wire, checkpoint: checkpoint)
        case .openrouter, .openAICompatible: ChatCompletionsEngine(config: config, key: key, system: system, effort: effort, wire: wire, checkpoint: checkpoint)
        case .google: GeminiEngine(config: config, key: key, system: system, effort: effort, wire: wire, checkpoint: checkpoint)
        }
    }
}

/// The effort as each wire spells it; nothing for a model without one.
enum EffortWire {
    static func anthropic(_ effort: ChatEffort?) -> [String: Any] {
        effort.map { ["output_config": ["effort": $0.rawValue]] } ?? [:]
    }

    /// With the readable summary of the thinking, which only models that
    /// reason take (`reasons`).
    static func responses(_ effort: ChatEffort?, reasons: Bool) -> [String: Any] {
        guard reasons || effort != nil else { return [:] }
        var reasoning = ["summary": "auto"]
        reasoning["effort"] = effort?.rawValue
        return ["reasoning": reasoning]
    }

    static func chatCompletions(_ effort: ChatEffort?) -> [String: Any] {
        effort.map { ["reasoning": ["effort": $0.rawValue]] } ?? [:]
    }

    static func gemini(_ effort: ChatEffort?) -> [String: Any] {
        effort.map { ["generationConfig": ["thinkingConfig": ["thinkingLevel": $0.rawValue]]] } ?? [:]
    }
}

/// What every tool loop shares: history as plain turns, tool schemas, running a tool.
private enum Loop {
    static let maxRounds = 12
    static let maxImages = 20

    struct Turn { let role: String; let text: String; let images: [Data]; var pdfs: [(name: String, data: Data)] = [] }

    /// Earlier turns as text; only the latest photos go back as images.
    /// Attached text files are inlined as `<attached-file>` blocks before the
    /// words; PDFs ride as documents when `pdf` says the wire reads them,
    /// else as the text PDFKit finds in them.
    static func turns(_ history: [ChatMessage], pdf: Bool) -> [Turn] {
        let fileParts = ChatFileParts.parts(history, pdf: pdf)
        var budget = maxImages
        let kept: [[String]] = history.reversed().map { message in
            let names = message.images ?? []
            let take = Array(names.suffix(max(0, budget)))
            budget -= take.count
            return take
        }.reversed()
        return zip(history.indices, kept).compactMap { index, names in
            let message = history[index]
            var text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let dropped = (message.images?.count ?? 0) - names.count
            if dropped > 0 { text = ([dropped == 1 ? "(a photo)" : "(\(dropped) photos)"] + (text.isEmpty ? [] : [text])).joined(separator: " ") }
            let images = names.compactMap { ChatImages.data($0) }
            let blocks = fileParts[index].compactMap(\.words)
            if !blocks.isEmpty { text = (blocks + (text.isEmpty ? [] : [text])).joined(separator: "\n\n") }
            let pdfs: [(name: String, data: Data)] = fileParts[index].compactMap { part in
                if case .pdf(let name, let data) = part { (name, data) } else { nil }
            }
            guard !text.isEmpty || !images.isEmpty || !pdfs.isEmpty else { return nil }
            return Turn(role: message.role.rawValue, text: text, images: images, pdfs: pdfs)
        }
    }

    /// The vault tools as JSON Schema `parameters`, without the keys only Anthropic knows.
    static func tools(_ vaultTools: VaultTools) -> [(name: String, description: String, parameters: [String: Any])] {
        vaultTools.definitions.compactMap { tool in
            guard let name = tool["name"] as? String, let description = tool["description"] as? String,
                  var schema = tool["input_schema"] as? [String: Any] else { return nil }
            schema["additionalProperties"] = nil
            return (name, description, schema)
        }
    }

    /// Runs one tool; a bad input or a failing tool goes back to the model as text.
    static func run(_ name: String, rawInput: String, tools: VaultTools, _ out: AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws -> String {
        let parsed: [String: Any]? = rawInput.isEmpty ? [:] : (try? JSONSerialization.jsonObject(with: Data(rawInput.utf8))) as? [String: Any]
        guard let input = parsed else {
            out.yield(.activity(ToolActivity(tool: name, summary: "The request arrived incomplete, asking again", failed: true)))
            return "INVALID_JSON: the input was not a complete JSON object. Send it again."
        }
        return try await run(name, input: input, tools: tools, out)
    }

    /// A reply already stopped starts no other tool.
    static func run(_ name: String, input: [String: Any], tools: VaultTools, _ out: AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws -> String {
        try Task.checkCancellation()
        out.yield(.began(name, input: input))
        defer { out.yield(.ended) }
        let result = await Task.detached(priority: .userInitiated) { () -> Result<VaultTools.Output, Error> in
            Result { try tools.run(name, input: input) }
        }.value
        switch result {
        case .success(let output):
            out.report(output)
            return output.text
        case .failure(let error):
            out.yield(.activity(ToolActivity(tool: name, summary: error.localizedDescription, failed: true)))
            return error.localizedDescription
        }
    }

    static func stream(_ build: @escaping @Sendable (AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws -> Void) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await build(continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func jsonData(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}

// MARK: - Chat completions (OpenRouter, OpenAI-compatible)

struct ChatCompletionsEngine: ChatEngine {
    let config: AIProviderConfig
    let key: String
    let system: String
    let effort: ChatEffort?
    var wire = ModelWire.live
    var checkpoint: ReplyCheckpoint?

    private struct Call { var id = "", name = "", arguments = "" }

    func reply(to history: [ChatMessage], tools: VaultTools) -> AsyncThrowingStream<ChatEvent, Error> {
        Loop.stream { out in
            try LLM.checkTransport(config, key: key)
            var messages = checkpoint?.messages ?? opening(history)
            let definitions: [[String: Any]] = Loop.tools(tools).map { ["type": "function", "function": ["name": $0.name, "description": $0.description, "parameters": $0.parameters]] }
            for _ in 0..<Loop.maxRounds {
                try Task.checkCancellation()
                let (text, calls) = try await wire.round(out) { try await ask(messages, definitions, out) }
                guard !calls.isEmpty else { return }
                messages.append(["role": "assistant", "content": text.isEmpty ? NSNull() : text,
                                 "tool_calls": calls.map { ["id": $0.id, "type": "function", "function": ["name": $0.name, "arguments": $0.arguments.isEmpty ? "{}" : $0.arguments]] }])
                for call in calls {
                    messages.append(["role": "tool", "tool_call_id": call.id, "content": try await Loop.run(call.name, rawInput: call.arguments, tools: tools, out)])
                }
                out.yield(.checkpoint(ReplyCheckpoint(messages: messages)))
            }
            throw ChatError.tooManySteps
        }
    }

    /// The brief and the conversation so far, as the first request sends them.
    private func opening(_ history: [ChatMessage]) -> [[String: Any]] {
        [["role": "system", "content": system]] + Loop.turns(history, pdf: config.provider == .openrouter).map { turn in
            if turn.images.isEmpty && turn.pdfs.isEmpty { return ["role": turn.role, "content": turn.text] }
            var parts: [[String: Any]] = turn.images.map { ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0.base64EncodedString()]] }
            parts += turn.pdfs.map { ["type": "file", "file": ["filename": $0.name, "file_data": "data:application/pdf;base64," + $0.data.base64EncodedString()]] }
            if !turn.text.isEmpty { parts.append(["type": "text", "text": turn.text]) }
            return ["role": turn.role, "content": parts]
        }
    }

    /// One round: the model's words, and the tools it asks for.
    private func ask(_ messages: [[String: Any]], _ definitions: [[String: Any]], _ out: AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws -> (text: String, calls: [Call]) {
        var request = LLMWire.textRequest(config, key: key, system: system, prompt: "")
        var body: [String: Any] = ["model": config.model, "stream": true, "messages": messages, "tools": definitions]
        body.merge(EffortWire.chatCompletions(effort)) { $1 }
        request.body = try Loop.jsonData(body)
        let events = try await wire.events(request.urlRequest) { LLM.httpFailure($0, $1, provider: config.provider) }
        var text = ""
        var calls: [Int: Call] = [:]
        var finish: String?
        for try await event in events {
            if let error = event["error"] as? [String: Any] { throw LLM.midway(error) }
            // Some servers end without a reason, but say so.
            if event[ModelWire.done] != nil { finish = finish ?? "stop" }
            guard let choice = (event["choices"] as? [[String: Any]])?.first else { continue }
            if let reason = choice["finish_reason"] as? String { finish = reason }
            let delta = choice["delta"] as? [String: Any] ?? [:]
            if let piece = delta["content"] as? String, !piece.isEmpty { text += piece; out.yield(.text(piece)) }
            for call in delta["tool_calls"] as? [[String: Any]] ?? [] {
                let index = call["index"] as? Int ?? 0
                var entry = calls[index] ?? Call()
                if let id = call["id"] as? String { entry.id = id }
                if let function = call["function"] as? [String: Any] {
                    if let name = function["name"] as? String { entry.name += name }
                    if let arguments = function["arguments"] as? String { entry.arguments += arguments }
                }
                calls[index] = entry
            }
        }
        guard let finish else { throw ModelWire.cut }
        if finish == "length" { throw ChatError.cutOff }
        return (text, calls.keys.sorted().compactMap { calls[$0] })
    }
}

// MARK: - Responses API (OpenAI key, ChatGPT plan)

struct ResponsesEngine: ChatEngine {
    let config: AIProviderConfig
    let system: String
    let effort: ChatEffort?
    var wire = ModelWire.live
    var checkpoint: ReplyCheckpoint?

    /// How long OpenAI may say nothing before the line counts as dead: what
    /// its own Codex client waits.
    private static let silence: TimeInterval = 300

    func reply(to history: [ChatMessage], tools: VaultTools) -> AsyncThrowingStream<ChatEvent, Error> {
        Loop.stream { out in
            var input = checkpoint?.messages ?? opening(history)
            var key: String?
            let definitions: [[String: Any]] = Loop.tools(tools).map { ["type": "function", "name": $0.name, "description": $0.description, "parameters": $0.parameters] }
            for _ in 0..<Loop.maxRounds {
                try Task.checkCancellation()
                let items = try await wire.round(out) {
                    let fresh = try await credential(orElse: key)
                    key = fresh
                    return try await ask(input, definitions, key: fresh, out)
                }
                let calls = items.filter { $0["type"] as? String == "function_call" }
                guard !calls.isEmpty else { return }
                input.append(contentsOf: items)
                for call in calls {
                    guard let id = call["call_id"] as? String, let name = call["name"] as? String else { continue }
                    let output = try await Loop.run(name, rawInput: call["arguments"] as? String ?? "", tools: tools, out)
                    input.append(["type": "function_call_output", "call_id": id, "output": output])
                }
                out.yield(.checkpoint(ReplyCheckpoint(messages: input)))
            }
            throw ChatError.tooManySteps
        }
    }

    /// The brief and the conversation so far, as the first request sends them.
    private func opening(_ history: [ChatMessage]) -> [[String: Any]] {
        [["role": "developer", "content": system]] + Loop.turns(history, pdf: config.provider == .openai).map { turn in
            if turn.role == "assistant" { return ["role": "assistant", "content": [["type": "output_text", "text": turn.text]]] }
            var parts: [[String: Any]] = turn.images.map { ["type": "input_image", "image_url": "data:image/jpeg;base64," + $0.base64EncodedString()] }
            parts += turn.pdfs.map { ["type": "input_file", "filename": $0.name, "file_data": "data:application/pdf;base64," + $0.data.base64EncodedString()] }
            if !turn.text.isEmpty { parts.append(["type": "input_text", "text": turn.text]) }
            return ["role": "user", "content": parts]
        }
    }

    /// A fresh token each time: a long tool loop can outlive one. The iPhone
    /// locked meanwhile keeps its Keychain shut, and the last one still serves.
    private func credential(orElse last: String?) async throws -> String {
        do { return try await LLM.credential(for: config) } catch let failure as LLM.Failure {
            guard let last else { throw failure }
            return last
        }
    }

    /// One round: the items the model wrote, the tools it asks for among them.
    private func ask(_ input: [[String: Any]], _ definitions: [[String: Any]], key: String, _ out: AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws -> [[String: Any]] {
        if LLM.isDemo(key) {
            for word in LLM.demoReply.split(separator: " ", omittingEmptySubsequences: false).enumerated() {
                try await Task.sleep(for: .milliseconds(20))
                out.yield(.text((word.offset == 0 ? "" : " ") + word.element))
            }
            return []
        }
        var request = LLMWire.textRequest(config, key: key, system: system, prompt: "")
        request.timeout = Self.silence
        var body: [String: Any] = ["model": config.model, "stream": true, "store": false, "input": input, "tools": definitions,
                                   "include": ["reasoning.encrypted_content"]]
        body.merge(EffortWire.responses(effort, reasons: config.provider == .chatgpt || ReasoningModels.openAI(config.model))) { $1 }
        request.body = try Loop.jsonData(body)
        let events = try await wire.events(request.urlRequest) { LLM.httpFailure($0, $1, provider: config.provider) }
        var items: [[String: Any]] = []
        var sawSummary = false
        for try await event in events {
            switch event["type"] as? String {
            case "response.reasoning_summary_text.delta":
                if let piece = event["delta"] as? String, !piece.isEmpty { out.yield(.reasoning(piece)) }
            case "response.reasoning_summary_part.added":
                // Summary parts are headed paragraphs: keep them apart.
                if sawSummary { out.yield(.reasoning("\n\n")) }
                sawSummary = true
            case "response.output_text.delta":
                if let piece = event["delta"] as? String { out.yield(.text(piece)) }
            case "response.output_item.added":
                // A long note takes seconds to write into the call.
                if let item = event["item"] as? [String: Any], item["type"] as? String == "function_call",
                   let name = item["name"] as? String { out.yield(.began(name, notes: [])) }
            case "response.output_item.done":
                if let item = event["item"] as? [String: Any] { items.append(item) }
            case "response.completed":
                return items
            case "response.incomplete":
                let details = (event["response"] as? [String: Any])?["incomplete_details"] as? [String: Any]
                if details?["reason"] as? String == "max_output_tokens" { throw ChatError.cutOff }
                return items
            case "response.failed":
                throw LLM.midway((event["response"] as? [String: Any])?["error"] as? [String: Any])
            case "error":
                throw LLM.midway(event)
            default: break
            }
        }
        throw ModelWire.cut
    }
}

// MARK: - Gemini

struct GeminiEngine: ChatEngine {
    let config: AIProviderConfig
    let key: String
    let system: String
    let effort: ChatEffort?
    var wire = ModelWire.live
    var checkpoint: ReplyCheckpoint?

    func reply(to history: [ChatMessage], tools: VaultTools) -> AsyncThrowingStream<ChatEvent, Error> {
        Loop.stream { out in
            var contents = checkpoint?.messages ?? opening(history)
            let declarations: [[String: Any]] = Loop.tools(tools).map { ["name": $0.name, "description": $0.description, "parameters": $0.parameters] }
            for _ in 0..<Loop.maxRounds {
                try Task.checkCancellation()
                let parts = try await wire.round(out) { try await ask(contents, declarations, out) }
                let calls = parts.compactMap { $0["functionCall"] as? [String: Any] }
                guard !calls.isEmpty else { return }
                // The model's own parts go back whole (thought signatures included).
                contents.append(["role": "model", "parts": parts])
                var responses: [[String: Any]] = []
                for call in calls {
                    guard let name = call["name"] as? String else { continue }
                    let result = try await Loop.run(name, input: call["args"] as? [String: Any] ?? [:], tools: tools, out)
                    responses.append(["functionResponse": ["name": name, "response": ["result": result]]])
                }
                contents.append(["role": "user", "parts": responses])
                out.yield(.checkpoint(ReplyCheckpoint(messages: contents)))
            }
            throw ChatError.tooManySteps
        }
    }

    /// The conversation so far, as the first request sends it.
    private func opening(_ history: [ChatMessage]) -> [[String: Any]] {
        Loop.turns(history, pdf: true).map { turn in
            var parts: [[String: Any]] = turn.images.map { ["inline_data": ["mime_type": "image/jpeg", "data": $0.base64EncodedString()]] }
            parts += turn.pdfs.map { ["inline_data": ["mime_type": "application/pdf", "data": $0.data.base64EncodedString()]] }
            if !turn.text.isEmpty { parts.append(["text": turn.text]) }
            return ["role": turn.role == "assistant" ? "model" : "user", "parts": parts]
        }
    }

    /// One round: the parts the model wrote, the tools it asks for among them.
    private func ask(_ contents: [[String: Any]], _ declarations: [[String: Any]], _ out: AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws -> [[String: Any]] {
        var request = LLMWire.textRequest(config, key: key, system: system, prompt: "")
        var body: [String: Any] = ["systemInstruction": ["parts": [["text": system]]], "contents": contents, "tools": [["functionDeclarations": declarations]]]
        body.merge(EffortWire.gemini(effort)) { $1 }
        request.body = try Loop.jsonData(body)
        let events = try await wire.events(request.urlRequest) { LLM.httpFailure($0, $1, provider: .google) }
        var parts: [[String: Any]] = []
        var finish: String?
        for try await event in events {
            if let error = event["error"] as? [String: Any] { throw LLM.midway(error) }
            guard let candidate = (event["candidates"] as? [[String: Any]])?.first else { continue }
            if let reason = candidate["finishReason"] as? String { finish = reason }
            for part in (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? [] {
                parts.append(part)
                if part["thought"] as? Bool != true, let text = part["text"] as? String, !text.isEmpty { out.yield(.text(text)) }
            }
        }
        guard let finish else { throw ModelWire.cut }
        if finish == "MAX_TOKENS" { throw ChatError.cutOff }
        if finish == "SAFETY" || finish == "RECITATION" || finish == "PROHIBITED_CONTENT" { throw ChatError.refused }
        return parts
    }
}
