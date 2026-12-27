import XCTest
@testable import Kore_Native

/// The page tools as Claude Code 2.1 and Codex 0.179 ask for them: these
/// requests are theirs, as they came in.
final class PageToolProtocolTests: XCTestCase {
    private let server = PageToolProtocol(token: "tok") { tool, input in ("\(tool) \(input["path"] ?? "")", tool == "change_page") }

    private func post(_ body: String, token: String = "tok", method: String = "POST", path: String = "/mcp") -> Data {
        Data("\(method) \(path) HTTP/1.1\r\nAccept: application/json, text/event-stream\r\nAuthorization: Bearer \(token)\r\nContent-Type: application/json\r\nHost: 127.0.0.1:4\r\ncontent-length: \(body.utf8.count)\r\n\r\n\(body)".utf8)
    }

    private func ask(_ data: Data) async throws -> (status: Int, body: [String: Any]) {
        guard case .whole(let request) = ToolServerRequest.read(data) else { XCTFail("not read"); return (0, [:]) }
        let answer = await server.answer(request)
        return (answer.status, try JSONSerialization.jsonObject(with: answer.body.isEmpty ? Data("{}".utf8) : answer.body) as? [String: Any] ?? [:])
    }

    func testARequestIsReadOnceItIsAllThere() {
        let whole = post(#"{"text":"è una pagina"}"#)
        for cut in [0, 10, whole.count - 1] { XCTAssertEqual(ToolServerRequest.read(whole.prefix(cut)), .more) }
        guard case .whole(let request) = ToolServerRequest.read(whole) else { return XCTFail("not read") }
        XCTAssertEqual(request.body, Data(#"{"text":"è una pagina"}"#.utf8))
        XCTAssertEqual(request.headers["content-type"], "application/json")
        XCTAssertEqual(ToolServerRequest.read(Data("hello\r\n\r\n".utf8)), .bad)
        XCTAssertEqual(ToolServerRequest.read(Data("POST /mcp HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".utf8)), .bad)
        XCTAssertEqual(ToolServerRequest.read(Data(count: ToolServerRequest.sizeLimit + 1)), .bad)
    }

    func testOnlyTheRunItWasMadeForIsAnswered() async throws {
        let ping = #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#
        let stranger = try await ask(post(ping, token: "other")), elsewhere = try await ask(post(ping, path: "/"))
        let stream = try await ask(post("", method: "GET")), broken = try await ask(post("{"))
        XCTAssertEqual([stranger.status, elsewhere.status, stream.status, broken.status], [401, 404, 405, 400])
    }

    func testAClientShakesHandsListsAndCalls() async throws {
        let unknown = try await ask(post(#"{"jsonrpc":"2.0","id":"server-discover-probe-1","method":"server/discover","params":{}}"#))
        XCTAssertEqual(unknown.body.at("error.code") as? Int, -32601)
        XCTAssertEqual(unknown.body["id"] as? String, "server-discover-probe-1")
        let hello = try await ask(post(#"{"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{}},"jsonrpc":"2.0","id":0}"#))
        XCTAssertEqual(hello.body.at("result.protocolVersion") as? String, "2025-11-25")
        let ready = try await ask(post(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        XCTAssertEqual(ready.status, 202)
        let tools = try await ask(post(#"{"method":"tools/list","jsonrpc":"2.0","id":1}"#)).body.at("result.tools") as? [[String: Any]]
        XCTAssertEqual(Set((tools ?? []).compactMap { $0["name"] as? String }), PageTools.names)
        XCTAssertTrue(tools?.allSatisfy { $0["inputSchema"] is [String: Any] && $0.count == 3 } == true)
        let read = try await ask(post(#"{"method":"tools/call","params":{"name":"read_page","arguments":{"path":"Quiet"},"_meta":{"progressToken":2}},"jsonrpc":"2.0","id":2}"#))
        XCTAssertEqual((read.body.at("result.content") as? [[String: String]])?.first?["text"], "read_page Quiet")
        XCTAssertEqual(read.body.at("result.isError") as? Bool, false)
        let failed = try await ask(post(#"{"method":"tools/call","params":{"name":"change_page"},"jsonrpc":"2.0","id":3}"#))
        XCTAssertEqual(failed.body.at("result.isError") as? Bool, true)
        let other = try await ask(post(#"{"method":"tools/call","params":{"name":"read_notes"},"jsonrpc":"2.0","id":4}"#))
        XCTAssertNotNil(other.body["error"], "the notes are read by the CLI's own fenced tools")
    }
}

private extension [String: Any] {
    /// What sits at a dotted path of a JSON answer.
    func at(_ path: String) -> Any? {
        path.split(separator: ".").reduce(self as Any?) { found, key in (found as? [String: Any])?[String(key)] }
    }
}
