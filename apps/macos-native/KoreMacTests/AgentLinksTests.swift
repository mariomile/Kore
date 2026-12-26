import XCTest
@testable import Kore_Native

/// What the agents run on this Mac (AgentLinks, RecentVaults, AgentIndex):
/// configs point at this app's `kore`, `kore mcp` follows the vault opened
/// here, and the bundled `kore index` writes the vault's index.
final class AgentLinksTests: XCTestCase {
    private let cli = "/Applications/Kore Native.app/Contents/MacOS/kore"

    func testPointsOtherAppBundlesKoreAtThisOneKeepingTheRest() {
        let json = """
        {"mcpServers":{"kore":{"command":"/Applications/Kore.app/Contents/MacOS/kore","args":["--graph","/v","mcp"]},\
        "files":{"command":"npx"}},"projects":{"/code":{"mcpServers":{"brain":{"type":"stdio","command": "/Users/m/Applications/Kore Beta.app/Contents/MacOS/kore","args":["mcp"]}}}}}
        """
        let next = AgentLinks.repointed(json, to: cli)
        XCTAssertEqual(next, json
            .replacingOccurrences(of: "/Applications/Kore.app/Contents/MacOS/kore", with: cli)
            .replacingOccurrences(of: "/Users/m/Applications/Kore Beta.app/Contents/MacOS/kore", with: cli))
        let toml = "[mcp_servers.kore]\ncommand = \"/Applications/Kore.app/Contents/MacOS/kore\"\nargs = [\"mcp\"]\n"
        XCTAssertEqual(AgentLinks.repointed(toml, to: cli), toml.replacingOccurrences(of: "/Applications/Kore.app/Contents/MacOS/kore", with: cli))
    }

    func testLeavesAConfigAlreadyHereOrWithoutKoreAlone() {
        XCTAssertNil(AgentLinks.repointed(#"{"mcpServers":{"kore":{"command":"\#(cli)","args":["mcp"]}}}"#, to: cli))
        XCTAssertNil(AgentLinks.repointed(#"{"mcpServers":{"kore":{"command":"/usr/local/bin/kore","args":["mcp"]}}}"#, to: cli))
    }

    func testOnlyAnInstalledCopyRepointsTheAgents() {
        XCTAssertTrue(AgentLinks.isInstalled(cli))
        XCTAssertTrue(AgentLinks.isInstalled(NSHomeDirectory() + cli))
        XCTAssertFalse(AgentLinks.isInstalled("/Volumes/Kore Native/Kore Native.app/Contents/MacOS/kore"))
        XCTAssertFalse(AgentLinks.isInstalled("/private/var/folders/x/AppTranslocation/Y/d/Kore Native.app/Contents/MacOS/kore"))
    }

    func testRecordsTheVaultInTheListTheKoreAppAndKoreMcpRead() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("kore/recent-graphs.json")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "AgentLinksTests-\(UUID().uuidString)"))
        defaults.set(["/Vaults/Old"], forKey: "kore.mac.recentVaults")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"[{"root":"/Vaults/Tauri","name":"Tauri","openedMs":5}]"#.utf8).write(to: file)

        RecentVaults.opened(URL(fileURLWithPath: "/Vaults/Brain", isDirectory: true), at: file, defaults: defaults)
        XCTAssertEqual(try RecentVaults.load(file).map(\.root), ["/Vaults/Brain", "/Vaults/Tauri", "/Vaults/Old"])
        XCTAssertNil(defaults.stringArray(forKey: "kore.mac.recentVaults"))

        // A list it can't read is never written over.
        try Data("not json".utf8).write(to: file)
        RecentVaults.opened(URL(fileURLWithPath: "/Vaults/Other", isDirectory: true), at: file, defaults: defaults)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "not json")
    }

    func testReadsTheModelDownloadsLines() throws {
        let read = { (text: String) in try JSONDecoder().decode(AgentModel.Line.self, from: Data(text.utf8)) }
        XCTAssertEqual(try read(#"{"done":50,"total":200}"#).fraction, 0.25)
        let state = try read(#"{"model":"m","size":200,"path":"/models/m.gguf"}"#)
        XCTAssertNil(state.fraction)
        XCTAssertEqual(state.path, "/models/m.gguf")
        XCTAssertNil(try read(#"{"model":"m","size":200,"path":null}"#).path)
    }

    /// The bundled CLI and indexer, run as the app runs them after a change.
    /// Builds made without ci/bundle-cli.sh (the chat and push workflows) skip it.
    func testTheBundledKoreIndexesAVault() throws {
        guard let cli = MCPClients.cliPath else { throw XCTSkip("no kore in this build: ci/bundle-cli.sh did not run") }
        let vault = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: vault) }
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("notes"), withIntermediateDirectories: true)
        try "# Ada\n\nAda runs pricing\n".write(to: vault.appendingPathComponent("notes/ada.md"), atomically: true, encoding: .utf8)
        guard case .current = AgentIndex.index(vault, cli: cli) else {
            return XCTFail("kore index: \(AgentIndex.index(vault, cli: cli))")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.appendingPathComponent(".kore/index.sqlite").path))
    }
}
