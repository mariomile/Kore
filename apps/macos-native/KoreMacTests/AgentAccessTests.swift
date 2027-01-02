import XCTest
@testable import Kore_Native

/// Agent skills, remote access and the repository row read and write what
/// the Kore app does (skill.rs, remote-access.ts, agents-repo-access-field).
@MainActor final class AgentAccessTests: XCTestCase {
    private var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let templates = dir.appendingPathComponent("templates")
        for (name, text) in [("graph", "---\nname: {{SKILL_NAME}}\n---\n# {{GRAPH_NAME}}\n{{GRAPH_ROOT}}\n{{CLI_PATH}}\n"),
                             ("kore-markdown", "---\nname: kore-markdown\n---\nbody\n")] {
            let folder = templates.appendingPathComponent(name)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? text.write(to: folder.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func skills() -> [AgentSkills.Skill] {
        AgentSkills.skills(vault: URL(fileURLWithPath: "/graphs/Alex's Notes"), cli: "/Applications/Kore.app/Contents/MacOS/kore",
                           root: dir.appendingPathComponent("skills"), templates: dir.appendingPathComponent("templates"))
    }

    func testSlugsLikeTheKoreApp() {
        XCTAssertEqual(AgentSkills.slug("Personal"), "personal")
        XCTAssertEqual(AgentSkills.slug("Alex's Notes"), "alex-s-notes")
        XCTAssertEqual(AgentSkills.slug("  Work 2026  "), "work-2026")
        XCTAssertEqual(AgentSkills.slug("日本語"), "graph")
        XCTAssertEqual(AgentSkills.slug(""), "graph")
    }

    func testRendersTheVaultSkillAndMarksIt() throws {
        let set = skills()
        XCTAssertEqual(set.map(\.name), ["kore-graph-alex-s-notes", "kore-markdown"])
        let graph = try XCTUnwrap(set.first)
        XCTAssertFalse(graph.content.contains("{{"))
        XCTAssertTrue(graph.content.contains("/graphs/Alex's Notes"))
        XCTAssertTrue(graph.content.contains("/Applications/Kore.app/Contents/MacOS/kore"))
        // The marker sits right after the frontmatter, carrying the hash of the text without it.
        XCTAssertTrue(graph.content.hasPrefix("---\nname: kore-graph-alex-s-notes\n---\n" + AgentSkills.markerPrefix + graph.hash + AgentSkills.markerSuffix + "\n# "))
        XCTAssertEqual(AgentSkills.marked("no frontmatter\n", hash: "h"), AgentSkills.markerPrefix + "h" + AgentSkills.markerSuffix + "\nno frontmatter\n")
        XCTAssertTrue(set.allSatisfy { $0.state == .missing })
    }

    func testInstallsUpdatesAndNeverTouchesForeignFiles() throws {
        try AgentSkills.install(skills())
        XCTAssertTrue(skills().allSatisfy { $0.state == .current })

        // An older managed render is stale and gets rewritten.
        let graph = try XCTUnwrap(skills().first)
        let old = AgentSkills.marked("old text\n", hash: AgentSkills.sha256("old text\n"))
        try old.write(to: graph.target, atomically: true, encoding: .utf8)
        XCTAssertEqual(skills().first?.state, .stale)
        try AgentSkills.install(skills())
        XCTAssertEqual(skills().first?.state, .current)

        // A file the user wrote or edited is a conflict: install and remove leave it.
        try "mine\n".write(to: graph.target, atomically: true, encoding: .utf8)
        XCTAssertEqual(skills().first?.state, .conflict)
        try AgentSkills.install(skills())
        try AgentSkills.uninstall(skills())
        XCTAssertEqual(try String(contentsOf: graph.target, encoding: .utf8), "mine\n")
        XCTAssertEqual(skills().last?.state, .missing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: skills()[1].target.deletingLastPathComponent().path))
    }

    /// Kore gone, by a crash too, its end of the pipe closes: the server goes
    /// with it and leaves its port free.
    func testTheServerEndsWithKore() throws {
        let server = RemoteAccess.endingWithKore("/bin/sleep", ["60"])
        try server.run()
        defer { if server.isRunning { server.terminate() } }
        usleep(300_000)
        XCTAssertTrue(server.isRunning, "it runs while Kore does")
        try XCTUnwrap(server.standardInput as? Pipe).fileHandleForWriting.close()
        let deadline = Date().addingTimeInterval(5)
        while server.isRunning, Date() < deadline { usleep(20_000) }
        XCTAssertFalse(server.isRunning, "and ends with it")
    }

    func testTheServersOwnEndIsTheOneKoreSees() throws {
        let server = RemoteAccess.endingWithKore("/bin/sh", ["-c", "exit 7"])
        try server.run()
        server.waitUntilExit()
        XCTAssertEqual(server.terminationStatus, 7, "a server that can't start says so")
    }

    func testReadsTailscaleLikeTheKoreApp() {
        XCTAssertEqual(RemoteAccess.parseStatus(#"{"BackendState":"Running","Self":{"DNSName":"mac.tail1.ts.net."}}"#), .online("mac.tail1.ts.net"))
        XCTAssertEqual(RemoteAccess.parseStatus(#"{"BackendState":"Stopped"}"#), .offline("Tailscale is not connected. Open it and sign in."))
        XCTAssertEqual(RemoteAccess.parseStatus(#"{"BackendState":"Running","Self":{}}"#), .offline("Turn on MagicDNS in the Tailscale admin console."))
        XCTAssertEqual(RemoteAccess.parseStatus("nope"), .offline("Tailscale did not answer. Open the Tailscale app."))
        XCTAssertEqual(RemoteAccess.parseFunnel(.init(code: 0, out: "Available on the internet", err: "")), .on)
        XCTAssertEqual(RemoteAccess.parseFunnel(.init(code: 15, out: "", err: "Funnel is not enabled.\nhttps://login.tailscale.com/f/funnel?node=abc\n")),
                       .needsEnable(URL(string: "https://login.tailscale.com/f/funnel?node=abc")!))
        XCTAssertEqual(RemoteAccess.parseFunnel(.init(code: 1, out: "", err: "\n  boom\n")), .error("boom"))
        XCTAssertEqual(RemoteAccess.setupPrompt("https://mac.ts.net/mcp"),
                       "Read https://mac.ts.net/setup.md and connect to my Kore vault. Ask me for the key when you need it.")
    }

    func testReadsTheKoreAppsAgentKeys() throws {
        let stored = #"[{"id":"a","name":"Grok","key":"k","write":true},{"id":"b","name":"Bot","key":"k2","access":"propose"},{"id":"c","name":"Old","key":"k3"}]"#
        let agents = try JSONDecoder().decode([RemoteAccess.Agent].self, from: Data(stored.utf8))
        XCTAssertEqual(agents.map(\.access), [.write, .read, .read], "an agent that could only propose changes reads")
        let written = String(decoding: try JSONEncoder().encode(agents), as: UTF8.self)
        XCTAssertFalse(written.contains("\"write\":"))
    }

    func testGithubRepositoryFromOrigin() {
        XCTAssertEqual(AgentsAdvancedSettings.githubRepo("https://github.com/mario/vault.git"), "mario/vault")
        XCTAssertEqual(AgentsAdvancedSettings.githubRepo("git@github.com:mario/vault.git\n"), "mario/vault")
        XCTAssertNil(AgentsAdvancedSettings.githubRepo("https://gitlab.com/mario/vault.git"))
    }
}
