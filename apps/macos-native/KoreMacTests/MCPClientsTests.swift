import XCTest
@testable import Kore_Native

/// Kore put into an agent's JSON config and taken out again.
final class MCPClientsTests: XCTestCase {
    func testTakingKoreOutLeavesTheOtherServers() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mcp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = folder.appendingPathComponent("mcp.json")
        try Data(#"{"theme":"dark","mcpServers":{"files":{"command":"npx"}}}"#.utf8).write(to: config)
        func servers() throws -> Set<String> {
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any])
            XCTAssertEqual(json["theme"] as? String, "dark")
            return Set(try XCTUnwrap(json["mcpServers"] as? [String: Any]).keys)
        }

        try MCPClients.setServer(["command": "/kore", "args": ["mcp"]], in: config)
        XCTAssertEqual(try servers(), ["files", "kore"])
        try MCPClients.setServer(nil, in: config)
        XCTAssertEqual(try servers(), ["files"])

        try Data("not json".utf8).write(to: config)
        XCTAssertThrowsError(try MCPClients.setServer(nil, in: config))
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), "not json")
    }
}
