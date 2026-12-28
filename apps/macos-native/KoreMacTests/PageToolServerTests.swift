import XCTest
@testable import Kore_Native

/// The page tools beside an agent CLI: over the loopback, for one reply.
final class PageToolServerTests: XCTestCase {
    func testAToolIsCalledOverTheLoopbackAndTheChatHearsOfIt() async throws {
        let vault = try PageVault([:])
        let pages = PageTools(vault: Vault(root: vault.root), index: vault.index, guide: "How pages work", ready: [:], memory: { LivePageMemory(page: $0, in: vault.root) }) { _, _, _ in fatalError("no page is made") }
        let (events, out) = AsyncThrowingStream<ChatEvent, Error>.makeStream()
        let server = try await PageToolServer.start(VaultTools(vault: pages.vault, allowPrivate: false, pages: pages), out)
        guard case .http(let url) = server.server.transport, let token = server.environment.values.first else { return XCTFail("no address") }
        XCTAssertTrue(url.hasPrefix("http://127.0.0.1:"))

        var request = URLRequest(url: try XCTUnwrap(URL(string: url)))
        request.httpMethod = "POST"
        // Longer than one read of the connection.
        request.httpBody = Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"page_guide","arguments":{},"_meta":"\#(String(repeating: "x", count: 600_000))"}}"#.utf8)
        let refused = try await URLSession.shared.data(for: request).1 as? HTTPURLResponse
        XCTAssertEqual(refused?.statusCode, 401)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: request)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("How pages work"))

        server.stop()
        out.finish()
        var said: [String] = []
        for try await event in events { if case .activity(let line) = event { said.append(line.tool) } }
        XCTAssertEqual(said, ["page_guide"])
        try await Task.sleep(for: .milliseconds(200))
        let after = try? await URLSession.shared.data(for: request)
        XCTAssertNil(after, "it goes with the reply")
    }

    func testEachCLIFindsItByNameAndKeepsTheTokenOffItsCommandLine() throws {
        let server = McpServer(id: "k", name: PageToolProtocol.name, transport: .http(url: "http://127.0.0.1:4/mcp"), tokenKey: "KORE_PAGES_TOKEN")
        let claude = try XCTUnwrap(McpServers.claudeConfig([server]))
        XCTAssertTrue(claude.contains("Bearer ${KORE_PAGES_TOKEN}"), claude)
        XCTAssertEqual(McpServers.codexArgs([server]), [
            "-c", #"mcp_servers.kore-pages.url="http://127.0.0.1:4/mcp""#,
            "-c", #"mcp_servers.kore-pages.bearer_token_env_var="KORE_PAGES_TOKEN""#,
            "-c", #"mcp_servers.kore-pages.default_tools_approval_mode="approve""#,
        ])
        XCTAssertTrue(ClaudeCodeEngine.settings(root: "/v", privatePaths: [], mcp: ["kore-pages"]).contains("Pages\\/**"), "a page is written by its tools only")
        XCTAssertFalse(CodexEngine.filesystem(root: "/v", privatePaths: []).contains("Pages"))
        XCTAssertTrue(CodexEngine.filesystem(root: "/v", privatePaths: [], hasPageTools: true).contains(#""/v/Pages/**" = "read""#))
    }
}
