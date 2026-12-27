import XCTest
@testable import Kore_Native

// Request building and response handling for every AI provider, checked
// against sample payloads in each provider's documented format. The samples
// are written out here (no live key was used); each is the shape the
// provider's API reference shows for that call.

final class LLMWireTests: XCTestCase {
    private func config(_ provider: AIProviderID, model: String, baseURL: String? = nil) -> AIProviderConfig {
        AIProviderConfig(id: "x", provider: provider, model: model, baseURL: baseURL, keyHint: "")
    }

    private func body(_ request: WireRequest) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: request.body ?? Data())) as? [String: Any] ?? [:]
    }

    // MARK: Requests

    func testAnthropicRequest() {
        let r = LLMWire.textRequest(config(.anthropic, model: "claude-sonnet-5-5"), key: "sk-ant-1", system: "SYS", prompt: "hello")
        XCTAssertEqual(r.url.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(r.headers["x-api-key"], "sk-ant-1")
        XCTAssertEqual(r.headers["anthropic-version"], "2023-06-01")
        let b = body(r)
        XCTAssertEqual(b["model"] as? String, "claude-sonnet-5-5")
        XCTAssertEqual(b["stream"] as? Bool, true)
        XCTAssertEqual(b["system"] as? String, "SYS")
        XCTAssertEqual((b["messages"] as? [[String: Any]])?.first?["content"] as? String, "hello")
    }

    func testOpenAIRequestIsTheResponsesAPIWithoutStorage() {
        let r = LLMWire.textRequest(config(.openai, model: "gpt-6.2-astra"), key: "sk-1", system: "SYS", prompt: "hello")
        XCTAssertEqual(r.url.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(r.headers["Authorization"], "Bearer sk-1")
        let b = body(r)
        XCTAssertEqual(b["store"] as? Bool, false)
        XCTAssertEqual(b["stream"] as? Bool, true)
        let input = b["input"] as? [[String: Any]]
        XCTAssertEqual(input?.first?["role"] as? String, "developer")
        XCTAssertEqual(input?.last?["content"] as? String, "hello")
    }

    func testChatGPTPlanUsesTheSameShapeWithItsToken() {
        let r = LLMWire.textRequest(config(.chatgpt, model: "gpt-6.2-astra"), key: "oauth-access-token", system: "S", prompt: "p")
        XCTAssertEqual(r.url, LLMWire.openAIResponses)
        XCTAssertEqual(r.headers["Authorization"], "Bearer oauth-access-token")
        XCTAssertEqual(body(r)["store"] as? Bool, false)
    }

    func testGeminiRequest() {
        let r = LLMWire.textRequest(config(.google, model: "gemini-3.8-flash"), key: "AIza1", system: "SYS", prompt: "hello")
        XCTAssertEqual(r.url.absoluteString, "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash:streamGenerateContent?alt=sse")
        XCTAssertEqual(r.headers["x-goog-api-key"], "AIza1")
        let b = body(r)
        XCTAssertEqual(((b["systemInstruction"] as? [String: Any])?["parts"] as? [[String: Any]])?.first?["text"] as? String, "SYS")
        XCTAssertEqual(((b["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]])?.first?["text"] as? String, "hello")
    }

    func testOpenRouterRequest() {
        let r = LLMWire.textRequest(config(.openrouter, model: "openrouter/auto"), key: "sk-or-1", system: "SYS", prompt: "hello")
        XCTAssertEqual(r.url.absoluteString, "https://openrouter.ai/api/v1/chat/completions")
        XCTAssertEqual(r.headers["Authorization"], "Bearer sk-or-1")
        XCTAssertEqual(r.headers["X-OpenRouter-Title"], "Kore")
        let messages = body(r)["messages"] as? [[String: Any]]
        XCTAssertEqual(messages?.map { $0["role"] as? String }, ["system", "user"])
    }

    func testCompatibleEndpointKeepsItsBaseAndSkipsAnEmptyKey() {
        let keyed = LLMWire.textRequest(config(.openAICompatible, model: "local", baseURL: "http://192.168.1.5:1234/v1/"), key: "k", system: "S", prompt: "p")
        XCTAssertEqual(keyed.url.absoluteString, "http://192.168.1.5:1234/v1/chat/completions")
        XCTAssertEqual(keyed.headers["Authorization"], "Bearer k")
        let keyless = LLMWire.textRequest(config(.openAICompatible, model: "local", baseURL: "http://localhost:1234/v1"), key: "", system: "S", prompt: "p")
        XCTAssertNil(keyless.headers["Authorization"])
    }

    // MARK: Streamed answers

    func testAnthropicStream() throws {
        let events = [
            #"{"type":"message_start","message":{"id":"msg_1","role":"assistant"}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Bon"}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"jour"}}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#,
        ]
        XCTAssertEqual(try events.compactMap { try LLMWire.textDelta(.anthropic, payload: $0) }.joined(), "Bonjour")
        XCTAssertThrowsError(try LLMWire.textDelta(.anthropic, payload: #"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#))
    }

    func testResponsesStream() throws {
        let events = [
            #"{"type":"response.created","response":{"id":"resp_1"}}"#,
            #"{"type":"response.output_text.delta","item_id":"msg_1","delta":"Hel"}"#,
            #"{"type":"response.output_text.delta","item_id":"msg_1","delta":"lo"}"#,
            #"{"type":"response.completed","response":{"id":"resp_1"}}"#,
        ]
        for provider in [AIProviderID.openai, .chatgpt] {
            XCTAssertEqual(try events.compactMap { try LLMWire.textDelta(provider, payload: $0) }.joined(), "Hello")
        }
        XCTAssertThrowsError(try LLMWire.textDelta(.openai, payload: #"{"type":"response.failed","response":{"error":{"message":"quota"}}}"#)) {
            XCTAssertEqual($0.localizedDescription, "quota")
        }
    }

    func testGeminiStream() throws {
        let events = [
            #"{"candidates":[{"content":{"parts":[{"text":"Ci"}],"role":"model"},"index":0}]}"#,
            #"{"candidates":[{"content":{"parts":[{"text":"ao"}],"role":"model"},"finishReason":"STOP","index":0}]}"#,
        ]
        XCTAssertEqual(try events.compactMap { try LLMWire.textDelta(.google, payload: $0) }.joined(), "Ciao")
        XCTAssertThrowsError(try LLMWire.textDelta(.google, payload: #"{"error":{"code":429,"message":"Resource exhausted"}}"#))
    }

    func testChatCompletionsStream() throws {
        let events = [
            #"{"id":"c1","choices":[{"index":0,"delta":{"role":"assistant","content":""}}]}"#,
            #"{"id":"c1","choices":[{"index":0,"delta":{"content":"Hi"}}]}"#,
            #"{"id":"c1","choices":[{"index":0,"delta":{"content":" there"},"finish_reason":"stop"}]}"#,
            "[DONE]",
        ]
        for provider in [AIProviderID.openrouter, .openAICompatible] {
            XCTAssertEqual(try events.compactMap { try LLMWire.textDelta(provider, payload: $0) }.joined(), "Hi there")
        }
    }

    func testErrorMessageReadsEveryShape() {
        XCTAssertEqual(LLMWire.errorMessage(Data(#"{"error":{"message":"bad key","type":"invalid_request_error"}}"#.utf8)), "bad key")
        XCTAssertEqual(LLMWire.errorMessage(Data(#"{"error":"nope"}"#.utf8)), "nope")
        XCTAssertEqual(LLMWire.errorMessage(Data(#"{"message":"plain"}"#.utf8)), "plain")
        XCTAssertNil(LLMWire.errorMessage(Data("<html>".utf8)))
    }

    // MARK: Key probe

    func testKeyProbes() throws {
        let openai = try XCTUnwrap(LLMWire.keyProbe(provider: .openai, key: "k", baseURL: nil))
        XCTAssertEqual(openai.request.url.absoluteString, "https://api.openai.com/v1/models")
        XCTAssertEqual(openai.request.method, "GET")
        let google = try XCTUnwrap(LLMWire.keyProbe(provider: .google, key: "k", baseURL: nil))
        XCTAssertTrue(google.invalid.contains(400), "Gemini answers a bad key with 400")
        let openrouter = try XCTUnwrap(LLMWire.keyProbe(provider: .openrouter, key: "k", baseURL: nil))
        XCTAssertEqual(openrouter.request.url.absoluteString, "https://openrouter.ai/api/v1/key")
        let compatible = try XCTUnwrap(LLMWire.keyProbe(provider: .openAICompatible, key: "", baseURL: "http://localhost:1234/v1/"))
        XCTAssertEqual(compatible.request.url.absoluteString, "http://localhost:1234/v1/models")
        XCTAssertNil(LLMWire.keyProbe(provider: .openAICompatible, key: "", baseURL: "ftp://nope"))
        XCTAssertNil(LLMWire.keyProbe(provider: .chatgpt, key: "", baseURL: nil))
    }

    func testValidation() {
        XCTAssertEqual(LLMWire.validation(status: 200, invalid: [401]), .valid)
        XCTAssertEqual(LLMWire.validation(status: 401, invalid: [401]), .invalid)
        XCTAssertEqual(LLMWire.validation(status: 503, invalid: [401]), .unreachable)
        XCTAssertEqual(LLMWire.validation(status: nil, invalid: [401]), .unreachable)
    }

    // MARK: Model lists

    func testOpenAIModelListKeepsNewChatModels() throws {
        let sample = #"{"object":"list","data":[{"id":"gpt-6.2-astra","created":1790000000},{"id":"gpt-6.3-nova","created":1795000000},{"id":"gpt-6.2-astra-2026-09-01","created":1790000000},{"id":"whisper-1","created":1700000000},{"id":"text-embedding-3-large","created":1700000000},{"id":"gpt-4o-transcribe","created":1700000000}]}"#
        let merged = try XCTUnwrap(LLMWire.mergeModels(provider: .openai, body: Data(sample.utf8)))
        XCTAssertEqual(merged.map(\.id), ["gpt-6.3-nova", "gpt-6.2-astra"])
        XCTAssertEqual(merged.last?.label, "GPT-6.2 Astra")
    }

    func testAnthropicModelList() throws {
        let sample = #"{"data":[{"id":"claude-opus-5-5","display_name":"Claude Opus 5.5","created_at":"2026-05-01T00:00:00Z","max_input_tokens":1000000},{"id":"claude-opus-5-5-20260501","display_name":"dated","created_at":"2026-05-01T00:00:00Z"}],"has_more":false}"#
        let merged = try XCTUnwrap(LLMWire.mergeModels(provider: .anthropic, body: Data(sample.utf8)))
        XCTAssertEqual(merged.map(\.id), ["claude-opus-5-5"])
    }

    func testGeminiModelListNeedsGenerateContent() throws {
        let sample = #"{"models":[{"name":"models/gemini-3.8-flash","displayName":"Gemini 3.8 Flash","supportedGenerationMethods":["generateContent"],"inputTokenLimit":1000000},{"name":"models/gemini-3.8-flash-preview","supportedGenerationMethods":["generateContent"]},{"name":"models/gemini-embedding-001","supportedGenerationMethods":["embedContent"]}]}"#
        let merged = try XCTUnwrap(LLMWire.mergeModels(provider: .google, body: Data(sample.utf8)))
        XCTAssertEqual(merged.map(\.id), ["gemini-3.8-flash"])
    }

    func testCompatibleModelListTakesEverything() throws {
        let sample = #"{"object":"list","data":[{"id":"qwen3-coder"},{"id":"llama-4-scout"}]}"#
        let merged = try XCTUnwrap(LLMWire.mergeModels(provider: .openAICompatible, body: Data(sample.utf8)))
        XCTAssertEqual(Set(merged.map(\.id)), ["qwen3-coder", "llama-4-scout"])
    }

    // MARK: Speech to text

    func testOpenAITranscriptionIsMultipart() throws {
        let r = LLMWire.openAITranscription(key: "sk", model: "gpt-4o-mini-transcribe", audio: Data("AUDIO".utf8), mime: "audio/mp4", boundary: "B")
        XCTAssertEqual(r.url.absoluteString, "https://api.openai.com/v1/audio/transcriptions")
        XCTAssertEqual(r.headers["Content-Type"], "multipart/form-data; boundary=B")
        let text = String(decoding: try XCTUnwrap(r.body), as: UTF8.self)
        XCTAssertTrue(text.contains("name=\"file\"; filename=\"memo.m4a\""))
        XCTAssertTrue(text.contains("name=\"model\"\r\n\r\ngpt-4o-mini-transcribe"))
        XCTAssertTrue(text.hasSuffix("--B--\r\n"))
        XCTAssertEqual(LLMWire.openAITranscript(Data(#"{"text":"ciao a tutti"}"#.utf8)), "ciao a tutti")
    }

    func testGeminiTranscription() throws {
        let r = LLMWire.geminiTranscription(key: "AIza", model: "gemini-3.5-flash", audio: Data("AUDIO".utf8), mime: "audio/mp4;codecs=aac")
        XCTAssertEqual(r.url.absoluteString, "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash:generateContent")
        let parts = (((body(r)["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]]) ?? [])
        XCTAssertEqual(parts.first?["text"] as? String, LLMWire.geminiInstruction)
        let inline = parts.last?["inline_data"] as? [String: Any]
        XCTAssertEqual(inline?["mime_type"] as? String, "audio/mp4")
        XCTAssertEqual(inline?["data"] as? String, Data("AUDIO".utf8).base64EncodedString())

        let ok = #"{"candidates":[{"content":{"parts":[{"text":" Hello world "}]},"finishReason":"STOP"}]}"#
        XCTAssertEqual(LLMWire.geminiTranscript(Data(ok.utf8)), .text("Hello world"))
        let cut = #"{"candidates":[{"content":{"parts":[{"text":"Hel"}]},"finishReason":"MAX_TOKENS"}]}"#
        XCTAssertEqual(LLMWire.geminiTranscript(Data(cut.utf8)), .stopped("MAX_TOKENS"))
        XCTAssertEqual(LLMWire.geminiTranscript(Data("nope".utf8)), .unrecognized)
    }

    func testTranscriptionFailuresAreSortedByWhatCanHelp() {
        func failure(_ p: AIProviderID, _ status: Int, _ body: String = "{}") -> LLMWire.TranscriptionFailure {
            LLMWire.transcriptionFailure(provider: p, status: status, body: Data(body.utf8))
        }
        guard case .auth = failure(.openai, 401) else { return XCTFail("401 is auth") }
        guard case .auth = failure(.google, 400, #"{"error":{"status":"INVALID_ARGUMENT","message":"API key not valid"}}"#) else { return XCTFail("Gemini's bad key is a 400") }
        guard case .oversize = failure(.openai, 413) else { return XCTFail("413 is oversize") }
        guard case .rejected = failure(.openai, 400, #"{"error":{"message":"Audio file might be corrupted"}}"#) else { return XCTFail("a 400 on the audio is a refusal") }
        guard case .network = failure(.openai, 429) else { return XCTFail("429 heals later") }
        guard case .network = failure(.google, 503) else { return XCTFail("5xx heals later") }
        guard case .network = failure(.google, 404) else { return XCTFail("a retired model heals through the fallback") }
        XCTAssertTrue(LLMWire.isModelNotFound(Data(#"{"error":{"code":"model_not_found"}}"#.utf8)))
    }
}

final class AIStoreTests: XCTestCase {
    func testKeyHintOnlyForLongKeys() {
        XCTAssertEqual(AIStore.keyHint("sk-abcdefghij12345"), "12345")
        XCTAssertEqual(AIStore.keyHint("short"), "")
    }

    func testBaseURLRules() {
        XCTAssertEqual(AIStore.normalizeBaseURL(" http://x/v1// "), "http://x/v1")
        XCTAssertTrue(AIStore.isHTTPBaseURL("https://api.example.com/v1"))
        XCTAssertFalse(AIStore.isHTTPBaseURL("https://api.example.com/v1?key=1"))
        XCTAssertFalse(AIStore.isHTTPBaseURL("file:///etc"))
        XCTAssertFalse(AIStore.isPlainHTTPPublic("http://192.168.1.2:1234/v1"), "the local network may use http")
        XCTAssertFalse(AIStore.isPlainHTTPPublic("http://localhost:1234/v1"))
        XCTAssertFalse(AIStore.isPlainHTTPPublic("http://macbook.local:1234/v1"))
        XCTAssertTrue(AIStore.isPlainHTTPPublic("http://api.example.com/v1"))
        XCTAssertFalse(AIStore.isPlainHTTPPublic("https://api.example.com/v1"))
        XCTAssertTrue(AIStore.isPlainHTTPRemote("http://192.168.1.2/v1"), "the add sheet warns for anything but this machine")
        XCTAssertFalse(AIStore.isPlainHTTPRemote("http://localhost:1234/v1"))
    }

    func testCredentialValueOnTheRow() {
        let keyed = AIProviderConfig(id: "1", provider: .openai, model: "gpt-6.2-astra", baseURL: nil, keyHint: "abcde")
        XCTAssertEqual(keyed.credential, "·····abcde")
        let keyless = AIProviderConfig(id: "2", provider: .openAICompatible, model: "local", baseURL: "http://localhost:1234/v1", keyHint: "")
        XCTAssertEqual(keyless.credential, "No API key")
    }

    func testEveryProviderHasItsLogoAndDefaults() {
        XCTAssertEqual(AICatalog.providers.map(\.id), [.openai, .anthropic, .google, .openrouter, .openAICompatible, .chatgpt])
        XCTAssertEqual(AICatalog.info(.anthropic).models.first?.id, "claude-opus-5-6")
        XCTAssertFalse(AICatalog.requiresKey(.chatgpt))
        XCTAssertFalse(AICatalog.requiresKey(.openAICompatible))
        XCTAssertEqual(AICatalog.defaultTranscriptionModel(.google), "gemini-3.5-flash")
        XCTAssertEqual(AICatalog.defaultTranscriptionModel(.openai), "gpt-4o-mini-transcribe")
        for provider in AICatalog.providers where provider.id != .openAICompatible { XCTAssertNotNil(provider.logo, "\(provider.id) has its own logo") }
    }
}

final class ChatGPTAuthTests: XCTestCase {
    func testPKCEChallengeMatchesTheRFCVector() {
        // RFC 7636, appendix B.
        XCTAssertEqual(ChatGPTAuth.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testAuthorizeURL() throws {
        let url = ChatGPTAuth.authorizeRequest(clientID: "dynamic_agent_client", hostID: "urn:uuid:1", redirect: "http://127.0.0.1:1455/auth/callback", state: "S", nonce: "N", verifier: "V", firstSignIn: true)
        let items = Dictionary(uniqueKeysWithValues: try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(url.host, "auth.openai.com")
        XCTAssertEqual(items["response_type"], "code")
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertEqual(items["redirect_uri"], "http://127.0.0.1:1455/auth/callback")
        XCTAssertEqual(items["state"], "S")
        XCTAssertTrue(items["scope"]?.contains("chatgpt.tokens.use.direct") == true)
        XCTAssertEqual(items["agent_name_hint"], "Kore")
    }

    func testLoopbackQuery() {
        let request = "GET /auth/callback?code=abc&state=xyz HTTP/1.1\r\nHost: 127.0.0.1:1455\r\n\r\n"
        XCTAssertEqual(LoopbackListener.query(ofRequest: request, path: "/auth/callback"), ["code": "abc", "state": "xyz"])
        XCTAssertNil(LoopbackListener.query(ofRequest: "GET /favicon.ico HTTP/1.1\r\n\r\n", path: "/auth/callback"))
        XCTAssertNil(LoopbackListener.query(ofRequest: "POST /auth/callback HTTP/1.1\r\n\r\n", path: "/auth/callback"))
    }

    func testDisplayEmailFromIDToken() {
        let payload = Data(#"{"email":"me@example.com"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        XCTAssertEqual(ChatGPTAuth.displayEmail("h.\(payload).s"), "me@example.com")
        XCTAssertNil(ChatGPTAuth.displayEmail("garbage"))
    }
}

final class AskAITests: XCTestCase {
    func testPlaceholderIsReplacedVerbatim() {
        let rendered = AIBuiltIns.render("Fix:\n{{selectedText}}\nand {{ selectedText }} again", selection: "cost is $& and $1")
        XCTAssertEqual(rendered, "Fix:\ncost is $& and $1\nand cost is $& and $1 again")
    }

    func testBodyWithoutPlaceholderGetsTheSelectionAsContext() {
        let rendered = AIBuiltIns.render("Translate to French", selection: "Hello")
        XCTAssertEqual(rendered, "Translate to French\n\nUse the following text in triple quotes as context for your response:\n\"\"\"\nHello\n\"\"\"")
    }

    func testEveryBuiltInTakesTheSelection() {
        XCTAssertEqual(AIBuiltIns.all.count, 11)
        XCTAssertEqual(AIBuiltIns.all.first?.label, "Fix spelling and grammar")
        XCTAssertEqual(AIBuiltIns.all.filter { $0.mode == .append }.map(\.label), ["Write a short summary", "List key takeaways", "List action items", "Write the next paragraph"])
        XCTAssertTrue(AIBuiltIns.all.allSatisfy { $0.body.contains("{{selectedText}}") })
    }

    func testSavedPromptsComeFirstAndFilter() {
        let mine = AIPrompt(id: "m", label: "Translate to French", body: "x", mode: .replace)
        XCTAssertEqual(AIBuiltIns.filtered(saved: [mine], query: "").first?.id, "m")
        XCTAssertEqual(AIBuiltIns.filtered(saved: [mine], query: "SUMMARY").map(\.label), ["Write a short summary"])
        XCTAssertEqual(AIBuiltIns.filtered(saved: [mine], query: "french").map(\.id), ["m"])
    }

    func testReplaceKeepsOuterSpaces() {
        let text = "One two three"
        let edit = SelectionEdit.edit(in: text, range: NSRange(location: 3, length: 5), result: "\nTWO\n", mode: .replace)
        XCTAssertEqual(edit.range, NSRange(location: 3, length: 5))
        XCTAssertEqual(edit.replacement, " TWO ")
    }

    func testAppendGoesBelowTheSelectionsLastLine() {
        let text = "Intro\nFirst line here\nSecond\n"
        let range = NSRange(location: 6, length: 5) // "First"
        let edit = SelectionEdit.edit(in: text, range: range, result: "  - summary  ", mode: .append)
        XCTAssertEqual(edit.range, NSRange(location: 21, length: 0))
        XCTAssertEqual(edit.replacement, "\n\n- summary")
        let applied = (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        XCTAssertEqual(applied, "Intro\nFirst line here\n\n- summary\nSecond\n")
    }

    func testLocatingASelectionThatMoved() {
        let text = "New first line\nOne two three"
        XCTAssertEqual(SelectionEdit.locate("two", near: NSRange(location: 4, length: 3), in: text), NSRange(location: 19, length: 3))
        XCTAssertNil(SelectionEdit.locate("gone", near: NSRange(location: 0, length: 4), in: text))
        XCTAssertEqual(SelectionEdit.locate("New", near: NSRange(location: 0, length: 3), in: text), NSRange(location: 0, length: 3))
    }
}

/// Ask AI's Retry: a run that was replaced leaves the new one alone.
@MainActor
final class AskAIRunTests: XCTestCase {
    private typealias Stream = AsyncThrowingStream<String, Error>
    private var answers: [Stream.Continuation] = []

    private func sheet() -> AskAIRun {
        AskAIRun(selection: "Hello", isPrivate: { false }) { [unowned self] _, _ in
            let (stream, answer) = Stream.makeStream()
            answers.append(answer)
            return stream
        }
    }

    private func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), what)
    }

    func testAReplacedRunLeavesTheNewOneAlone() async throws {
        let run = sheet()
        run.start(AIBuiltIns.all[0], on: .apple)
        answers[0].yield("Slow")
        try await wait("the first run starts") { run.text == "Slow" }

        // Words already on their way when Retry is pressed.
        answers[0].yield(" words")
        run.start(AIBuiltIns.all[0], on: .apple)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(run.streaming, "the new run is still on")
        XCTAssertEqual(run.text, "")

        answers[1].yield("Fast")
        answers[1].finish()
        try await wait("the new run ends") { !run.streaming }
        XCTAssertEqual(run.text, "Fast")
    }
}

final class AudioMemoTests: XCTestCase {
    func testIdentityRoundTrip() throws {
        let memo = try XCTUnwrap(AudioMemoIdentity.parse(fileName: "audio-memo-2026-06-11-153022-845.m4a"))
        XCTAssertEqual(memo.base, "audio-memo-2026-06-11-153022-845")
        XCTAssertEqual(memo.title, "Audio memo 2026-06-11 15:30:22")
        XCTAssertEqual(memo.audioPath(in: "assets"), "assets/audio-memo-2026-06-11-153022-845.m4a")
        XCTAssertEqual(memo.mime, "audio/mp4")
        XCTAssertNil(AudioMemoIdentity.parse(fileName: "audio-memo-2026-06-11-253022-845.m4a"), "no 25th hour")
        XCTAssertNil(AudioMemoIdentity.parse(fileName: "audio-memo-2026-06-11-153022-845.part-001.m4a"), "Mac session segments are left to the Mac")
        XCTAssertNil(AudioMemoIdentity.parse(fileName: "notes.m4a"))
        let made = AudioMemoIdentity.make(at: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(AudioMemoIdentity.parse(fileName: "\(made.base).m4a")?.base, made.base)
    }

    private let memo = AudioMemoIdentity.parse(fileName: "audio-memo-2026-06-11-153022-845.m4a")!

    func testTranscriptNote() {
        let note = AudioMemoText.note(memo, audioPath: "assets/\(memo.fileName)", title: "Dentist on Friday", body: "Call the dentist.")
        XCTAssertEqual(note, "---\naliases: [audio-memo-2026-06-11-153022-845]\n---\n\n# Dentist on Friday\n\n[Recording](assets/audio-memo-2026-06-11-153022-845.m4a)\n\nCall the dentist.\n")
    }

    // MARK: Where the files go

    private func vault(obsidian: String?) throws -> Vault {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("memo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        if let obsidian { try obsidian.write(to: root.appendingPathComponent(".obsidian/app.json"), atomically: true, encoding: .utf8) }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return Vault(root: root)
    }

    /// Mario 2026-12-19: one recording made `audio-memos/`, `notes/` and
    /// `attachments/` beside the vault's own `assets/`. A recording now goes
    /// with the other attachments, nothing else.
    @MainActor
    func testARecordingGoesInTheAttachmentFolder() throws {
        let vault = try vault(obsidian: #"{"attachmentFolderPath": "assets", "newFileLocation": "folder", "newFileFolderPath": "inbox"}"#)
        let take = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID().uuidString).m4a")
        try Data("audio".utf8).write(to: take)
        let memo = try AudioMemos.capture(take, in: vault)
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.url(for: "assets/\(memo.fileName)").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.url(for: AudioMemoIdentity.legacyDirectory).path), "no audio-memos folder")
        XCTAssertEqual(AudioMemos.audioPath(memo, vault: vault), "assets/\(memo.fileName)")
        XCTAssertEqual(AudioMemos.pending(in: vault).map(\.base), [memo.base])
    }

    @MainActor
    func testAnOlderRecordingIsStillFoundWhereItWas() throws {
        let vault = try vault(obsidian: #"{"attachmentFolderPath": "assets"}"#)
        try FileManager.default.createDirectory(at: vault.url(for: "audio-memos"), withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: vault.url(for: "audio-memos/\(memo.fileName)"))
        XCTAssertEqual(AudioMemos.audioPath(memo, vault: vault), "audio-memos/\(memo.fileName)")
        XCTAssertEqual(AudioMemos.pending(in: vault).map(\.base), [memo.base])
        // Its transcript, filed in `notes/` as before, still counts.
        try FileManager.default.createDirectory(at: vault.url(for: "notes"), withIntermediateDirectories: true)
        try "# T".write(to: vault.url(for: "notes/\(memo.base).md"), atomically: true, encoding: .utf8)
        XCTAssertEqual(AudioMemos.pending(in: vault).count, 0)
    }

    func testAPastedFileGoesInTheAttachmentFolder() throws {
        let vault = try vault(obsidian: #"{"attachmentFolderPath": "assets"}"#)
        let name = try vault.saveAttachment(Data("png".utf8), named: "shot.png")
        XCTAssertEqual(name, "shot.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.url(for: "assets/shot.png").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.url(for: "attachments").path), "no attachments folder beside assets")
        XCTAssertEqual(try vault.saveAttachment(Data("other".utf8), named: "shot.png"), "shot 2.png")
    }

    func testBacklinkCreatesTheSection() {
        let out = AudioMemoText.addBacklink(to: "- [ ] Task\n", memo: memo, title: "Dentist [on] Friday", targetTitle: "Audio memos")
        XCTAssertEqual(out, "- [ ] Task\n\n## [[Audio memos]]\n\n- [[audio-memo-2026-06-11-153022-845|Dentist on Friday]]\n")
        XCTAssertEqual(AudioMemoText.addBacklink(to: "", memo: memo, title: "T", targetTitle: "Audio memos"), "## [[Audio memos]]\n\n- [[audio-memo-2026-06-11-153022-845|T]]\n")
    }

    func testBacklinkJoinsTheExistingList() {
        let source = "## [[Audio memos]]\n\n- [[audio-memo-2026-06-10-090000-001|Earlier]]\n\n## Notes\nText\n"
        let out = AudioMemoText.addBacklink(to: source, memo: memo, title: "Now", targetTitle: "Audio memos")
        XCTAssertEqual(out, "## [[Audio memos]]\n\n- [[audio-memo-2026-06-10-090000-001|Earlier]]\n- [[audio-memo-2026-06-11-153022-845|Now]]\n\n## Notes\nText\n")
    }

    func testBacklinkUpgradesAPlainHeading() {
        let out = AudioMemoText.addBacklink(to: "## Audio memos\n", memo: memo, title: "Now", targetTitle: "Audio memos")
        XCTAssertEqual(out, "## [[Audio memos]]\n\n- [[audio-memo-2026-06-11-153022-845|Now]]\n")
    }

    func testTheBacklinkIsTheTombstone() {
        XCTAssertTrue(AudioMemoText.hasBacklink("- [[audio-memo-2026-06-11-153022-845|Title]]", memo: memo))
        XCTAssertFalse(AudioMemoText.hasBacklink("- [[audio-memo-2026-06-11-153023-001|Other]]", memo: memo), "a sibling memo is not this one's tombstone")
    }

    func testEnrichmentPicksASmallModel() {
        let openai = AIProviderConfig(id: "1", provider: .openai, model: "gpt-6.2-astra", baseURL: nil, keyHint: "")
        let router = AIProviderConfig(id: "2", provider: .openrouter, model: "openrouter/auto", baseURL: nil, keyHint: "")
        let claude = AIProviderConfig(id: "3", provider: .anthropic, model: "claude-opus-5-5", baseURL: nil, keyHint: "")
        XCTAssertEqual(AudioMemoEnrichment.pick([router, openai, claude], defaultID: "3")?.model, "claude-haiku-4-5")
        XCTAssertEqual(AudioMemoEnrichment.pick([router, openai], defaultID: "2")?.model, "gpt-5.4-nano", "OpenRouter has no small model")
        XCTAssertNil(AudioMemoEnrichment.pick([router], defaultID: "2"))
    }

    func testTitles() {
        XCTAssertEqual(AudioMemoEnrichment.normalizedTitle("\"Dentist\" call.\nsecond line"), "\"Dentist\" call")
        XCTAssertNil(AudioMemoEnrichment.normalizedTitle("  \n "))
        XCTAssertEqual(AudioMemoEnrichment.fallbackTitle("book the dentist for friday morning please and thanks. Then more.", fallback: "F"), "Book the dentist for friday morning please and")
        XCTAssertEqual(AudioMemoEnrichment.fallbackTitle("", fallback: "Audio memo"), "Audio memo")
    }

    func testFormattedReplyIsParsedThroughAFence() throws {
        let reply = "```json\n{\"title\": \"Dentist\", \"body\": \"Call the dentist.\"}\n```"
        let parsed = try XCTUnwrap(AudioMemoEnrichment.parseFormatted(reply))
        XCTAssertEqual(parsed.title, "Dentist")
        XCTAssertEqual(parsed.body, "Call the dentist.")
        XCTAssertNil(AudioMemoEnrichment.parseFormatted("sorry, no"))
    }

    func testFormattingMustKeepEveryWordAndNumber() {
        let raw = "call the dentist at 3 30 on june 11 and pay 20 euros"
        XCTAssertTrue(AudioMemoEnrichment.retainsContent(transcript: raw, formatted: "Call the dentist at 3 30 on June 11, and pay 20 euros."))
        XCTAssertFalse(AudioMemoEnrichment.retainsContent(transcript: raw, formatted: "Call the dentist on June 11."), "dropped words")
        XCTAssertFalse(AudioMemoEnrichment.retainsContent(transcript: raw, formatted: "Call the dentist at 3 30 on June 11 and pay 30 euros"), "changed number")
        XCTAssertFalse(AudioMemoEnrichment.retainsContent(transcript: "pay 20 dollars", formatted: "Pay -20 dollars"), "a number's sign matters")
    }
}
