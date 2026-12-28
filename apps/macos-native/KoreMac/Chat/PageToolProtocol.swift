import Foundation

/// A request as it arrives on a connection, piece by piece.
struct ToolServerRequest: Equatable {
    let method: String
    let path: String
    /// By lowercase name.
    let headers: [String: String]
    let body: Data

    enum Read: Equatable { case more, bad, whole(ToolServerRequest) }

    /// A page is at most 512 KB, and longer written as JSON.
    static let sizeLimit = 4 * 1024 * 1024

    static func read(_ received: Data) -> Read {
        guard received.count <= sizeLimit else { return .bad }
        guard let end = received.range(of: Data("\r\n\r\n".utf8)) else { return .more }
        var lines = String(decoding: received[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count == 3, first[2].hasPrefix("HTTP/1") else { return .bad }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .bad }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        // Both CLIs send a length; a body in chunks is not read.
        guard headers["transfer-encoding"] == nil, let length = Int(headers["content-length"] ?? "0"), length >= 0 else { return .bad }
        let body = received[end.upperBound...]
        guard body.count >= length else { return .more }
        return .whole(Self(method: String(first[0]), path: String(first[1]), headers: headers, body: Data(body.prefix(length))))
    }
}

/// The page tools as an MCP server speaks of them (streamable HTTP, one JSON
/// answer for each question): all that Claude Code and Codex ask of one.
struct PageToolProtocol: Sendable {
    /// The server's name, and the prefix of its tools in a CLI: `mcp__kore-pages__make_page`.
    static let name = "kore-pages"

    let token: String
    let call: @Sendable (_ tool: String, _ input: [String: Any]) async -> (text: String, isError: Bool)

    struct Answer: Equatable {
        let status: Int
        var body = Data()

        var data: Data {
            let words = [200: "OK", 202: "Accepted", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found", 405: "Method Not Allowed"][status] ?? "Error"
            let type = body.isEmpty ? "" : "Content-Type: application/json\r\n"
            return Data("HTTP/1.1 \(status) \(words)\r\n\(type)Content-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8) + body
        }
    }

    func answer(_ request: ToolServerRequest) async -> Answer {
        guard request.headers["authorization"] == "Bearer \(token)" else { return Answer(status: 401) }
        guard request.path == "/mcp" else { return Answer(status: 404) }
        // It has nothing to say unasked, so there is no stream to open.
        guard request.method == "POST" else { return Answer(status: 405) }
        guard let message = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let method = message["method"] as? String else { return Answer(status: 400) }
        guard let id = message["id"] else { return Answer(status: 202) }
        let input = message["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            return reply(id, ["protocolVersion": input["protocolVersion"] as? String ?? "2025-06-18", "capabilities": ["tools": [String: Any]()],
                              "serverInfo": ["name": Self.name, "title": "Kore pages", "version": "1"]])
        case "ping": return reply(id, [:])
        case "tools/list":
            return reply(id, ["tools": PageTools.definitions.map { tool in
                ["name": tool["name"], "description": tool["description"], "inputSchema": tool["input_schema"]].compactMapValues { $0 }
            }])
        case "tools/call":
            guard let tool = input["name"] as? String, PageTools.names.contains(tool) else { return refuse(id, -32602, "Unknown tool") }
            let said = await call(tool, input["arguments"] as? [String: Any] ?? [:])
            return reply(id, ["content": [["type": "text", "text": said.text]], "isError": said.isError])
        default: return refuse(id, -32601, "Method not found")
        }
    }

    private func reply(_ id: Any, _ result: [String: Any]) -> Answer { json(["jsonrpc": "2.0", "id": id, "result": result]) }
    private func refuse(_ id: Any, _ code: Int, _ why: String) -> Answer { json(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": why] as [String: Any]]) }

    private func json(_ object: [String: Any]) -> Answer {
        Answer(status: 200, body: (try? JSONSerialization.data(withJSONObject: object, options: .withoutEscapingSlashes)) ?? Data())
    }
}
