import XCTest
@testable import Kore_Native

/// The plugin archive ChatGPT uploads: what is in it, and that saving it
/// never takes the place of a file already there.
final class ChatGPTPluginTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("plugin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func read(_ name: String, in root: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent(name))) as? [String: Any])
    }

    func testTheArchiveBringsTheNameTheLogoAndTheLink() throws {
        let logo = Data("png".utf8)
        let saved = try ChatGPTPlugin.save(link: "https://kore.example/mcp", logo: logo, in: folder)
        XCTAssertEqual(saved.lastPathComponent, "Kore.zip")

        let open = folder.appendingPathComponent("open")
        let unzip = try Process.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-x", "-k", saved.path, open.path])
        unzip.waitUntilExit()
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: open.path).sorted(), ["assets", "assets/logo.png", "mcp.json", "plugin.json"])
        let servers = try XCTUnwrap(read("mcp.json", in: open)["mcpServers"] as? [String: [String: String]])
        XCTAssertEqual(servers, ["kore": ["type": "http", "url": "https://kore.example/mcp"]])
        let shown = try XCTUnwrap(((read("plugin.json", in: open)["extensions"] as? [String: Any])?["com.openai"] as? [String: Any])?["interface"] as? [String: Any])
        XCTAssertEqual(shown["displayName"] as? String, "Kore")
        XCTAssertEqual(shown["logo"] as? String, "./assets/logo.png")
        XCTAssertEqual(try Data(contentsOf: open.appendingPathComponent("assets/logo.png")), logo)
    }

    func testAFileOfTheSameNameStays() throws {
        let taken = folder.appendingPathComponent("Kore.zip")
        try Data("mine".utf8).write(to: taken)
        XCTAssertEqual(try ChatGPTPlugin.save(link: "https://kore.example/mcp", logo: Data(), in: folder).lastPathComponent, "Kore 2.zip")
        XCTAssertEqual(try Data(contentsOf: taken), Data("mine".utf8))
    }

    @MainActor func testThisBuildHasTheLogo() throws {
        let logo = try XCTUnwrap(ChatGPTPlugin.logo)
        XCTAssertEqual(logo.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
    }
}
