import XCTest
@testable import Kore_Native

/// What the Mac's CLI engines send (agent-cli-input.ts, claude-kore.ts):
/// photos and files ride as numbered attachments, the newest eight win, an
/// engine that can't read one is told so; in a vault opted in to the user's
/// own MCP servers, Claude Code's file tools still stay inside the vault.
final class AgentInputTests: XCTestCase {
    private var saved: [String] = []

    override func tearDown() {
        ChatImages.remove(saved)
        saved = []
    }

    private func photoMessage(_ words: String) -> ChatMessage {
        let name = ChatImages.save(ChatImage(jpeg: Data([0xFF, 0xD8, 0xFF])))!
        saved.append(name)
        return ChatMessage(role: .user, text: words, images: [name])
    }

    func testPhotosRideAsNumberedAttachmentsAndTheNewestEightWin() {
        var history: [ChatMessage] = []
        for turn in 1...10 {
            history.append(photoMessage("Look at \(turn)"))
            history.append(ChatMessage(role: .assistant, text: "Seen \(turn)"))
        }
        history.removeLast()
        let input = AgentCLI.input(history, accepts: [.image])
        XCTAssertEqual(input.attachments.count, AgentCLI.maxAttachments)
        XCTAssertEqual(input.attachments.first?.label, "Attachment 1: Photo")
        XCTAssertEqual(input.attachments.last?.label, "Attachment 8: Photo")
        XCTAssertEqual(input.text.components(separatedBy: "[Earlier attachment: Photo — not resent]").count - 1, 2,
                       "the two oldest photos are named, not resent")
        XCTAssertTrue(input.text.hasSuffix("Look at 10\n[Attachment 8: Photo]"), input.text)
    }

    func testAnEngineThatCannotReadAPhotoIsToldSo() {
        let input = AgentCLI.input([photoMessage("What is this?")], accepts: [])
        XCTAssertTrue(input.attachments.isEmpty)
        XCTAssertEqual(input.text, "What is this?\n[Attachment: Photo (image/jpeg) — this engine cannot read it]")
        let gone = AgentCLI.input([ChatMessage(role: .user, text: "And this?", images: ["missing.jpg"])], accepts: [.image])
        XCTAssertEqual(gone.text, "And this?\n[Attachment: Photo, no longer on this device]")
    }

    func testOwnToolsAreAllowedAndFileToolsStayInTheVault() {
        let root = "/Users/mario/Vault"
        XCTAssertTrue(ClaudeCodeEngine.permits("mcp__linear__list_issues", [:], root: root, privatePaths: ["Journal/Secret.md"]), "the user's own MCP tools")
        XCTAssertTrue(ClaudeCodeEngine.permits("Read", ["file_path": "/Users/mario/Vault/Notes/Plan.md"], root: root, privatePaths: ["Journal/Secret.md"]))
        XCTAssertTrue(ClaudeCodeEngine.permits("Edit", ["file_path": "Notes/Plan.md"], root: root, privatePaths: ["Journal/Secret.md"]), "relative to the vault")
        XCTAssertFalse(ClaudeCodeEngine.permits("Read", ["file_path": "/Users/mario/.ssh/id_ed25519"], root: root, privatePaths: ["Journal/Secret.md"]))
        XCTAssertFalse(ClaudeCodeEngine.permits("Write", ["file_path": "../Vault-other/x.md"], root: root, privatePaths: ["Journal/Secret.md"]), "no climbing out")
        XCTAssertFalse(ClaudeCodeEngine.permits("Read", ["file_path": "/Users/mario/Vault-other/x.md"], root: root, privatePaths: ["Journal/Secret.md"]), "a sibling folder is outside")
        for file in ["Notes/run.sh", ".obsidian/app.md", "Notes/.hidden/x.md", "assets/photo.md", ""] {
            XCTAssertFalse(ClaudeCodeEngine.permits("Write", ["file_path": file], root: root, privatePaths: ["Journal/Secret.md"]), "not a note: \(file)")
        }
        for tool in ["Read", "Write", "Edit"] {
            XCTAssertFalse(ClaudeCodeEngine.permits(tool, ["file_path": "journal/SECRET.md"], root: root, privatePaths: ["Journal/Secret.md"]), "\(tool): a private note, in any letter case")
        }
        XCTAssertFalse(ClaudeCodeEngine.permits("Bash", ["command": "ls"], root: root, privatePaths: ["Journal/Secret.md"]), "no shell")
        XCTAssertTrue(ClaudeCodeEngine.permits("Glob", ["pattern": "**/*.md"], root: root, privatePaths: ["Journal/Secret.md"]), "a vault-relative pattern")
        XCTAssertFalse(ClaudeCodeEngine.permits("Glob", ["pattern": "/Users/mario/Documents/**"], root: root, privatePaths: ["Journal/Secret.md"]), "an absolute pattern outside")
        XCTAssertFalse(ClaudeCodeEngine.permits("Glob", ["pattern": "../*"], root: root, privatePaths: ["Journal/Secret.md"]), "a pattern that climbs out")
        XCTAssertFalse(ClaudeCodeEngine.permits("Read", ["file_path": "~/.ssh/id_ed25519"], root: root, privatePaths: ["Journal/Secret.md"]), "the home folder")
    }

    func testCursorReadsButNeverWritesOrOpensAPrivateNote() throws {
        let json = CursorEngine.permissions(privatePaths: ["Journal/Secret.md"])
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: [String: [String]]]
        let deny = try XCTUnwrap(object?["permissions"]?["deny"])
        XCTAssertEqual(object?["permissions"]?["allow"], ["Read(**)", "Ls(**)"])
        for rule in ["Read(Journal/Secret.md)", "Write(**)", "Delete(**)", "Shell(*)", "Mcp(:)", "Read(.kore/**)"] {
            XCTAssertTrue(deny.contains(rule), "denied: \(rule)")
        }
        XCTAssertFalse(CursorEngine.host.canEdit, "Cursor never runs an automation")
    }

    func testTheOwnMcpSwitchShowsItsStateAndOnlyAWatchedChatUsesIt() {
        let root = "/tmp/kore-own-mcp-\(UUID().uuidString)"
        XCTAssertFalse(OwnMcp.optedIn(root), "off until turned on")
        OwnMcp.set(root, true)
        defer { OwnMcp.set(root, false) }
        XCTAssertTrue(OwnMcp.optedIn(root), "Settings shows it on")
        XCTAssertFalse(OwnMcp.enabled(root), "an automation never gets the user's own servers")
        XCTAssertTrue(OwnMcp.watchedChat { OwnMcp.enabled(root) })
        XCTAssertFalse(OwnMcp.watchedChat { OwnMcp.enabled(root + "-other") }, "per vault")
    }

    func testAPrivateNoteWithGlobCharactersStaysLocked() {
        XCTAssertEqual(AgentCLI.denyPatterns("Journal/Secret.md"), ["Journal/Secret.md"])
        XCTAssertEqual(AgentCLI.denyPatterns("idea [draft] (v2).md"), ["idea [draft] (v2).md", "idea ?draft? ?v2?.md"])
        XCTAssertTrue(CursorEngine.permissions(privatePaths: ["idea [draft].md"]).contains("Read(idea ?draft?.md)"))
        XCTAssertTrue(ClaudeCodeEngine.settings(root: "/v", privatePaths: ["idea [draft].md"]).contains("idea ?draft?.md"))
    }

    /// Each CLI loads the vault's rules by itself, past what it may read.
    func testPrivateRulesNeverRideACodexRun() {
        XCTAssertTrue(CodexEngine.arguments(root: "/v", privatePaths: ["agents.md"]).contains("project_doc_max_bytes=0"))
        XCTAssertFalse(CodexEngine.arguments(root: "/v", privatePaths: ["Journal/Secret.md"]).contains("project_doc_max_bytes=0"))
    }

    func testPrivateRulesNeverRideAClaudeCodeRun() throws {
        func excluded(_ privatePaths: [String]) throws -> [String] {
            let settings = try JSONSerialization.jsonObject(with: Data(ClaudeCodeEngine.settings(root: "/v", privatePaths: privatePaths).utf8)) as? [String: Any]
            return settings?["claudeMdExcludes"] as? [String] ?? []
        }
        XCTAssertEqual(try excluded(["AGENTS.md"]), ["/v/CLAUDE.md", "/v/AGENTS.md"])
        XCTAssertEqual(try excluded(["Journal/Secret.md"]), [])
    }

    /// A folder with only closed files in it is one entry, so a vault full of
    /// them still fits in the launch arguments.
    func testAClosedFolderStaysLockedWithAllInIt() {
        let closed = ["Scans (old)/"]
        XCTAssertTrue(ClaudeCodeEngine.settings(root: "/v", privatePaths: closed).contains(#"Read(\/\/v\/Scans (old)\/**)"#))
        XCTAssertTrue(CursorEngine.permissions(privatePaths: closed).contains("Scans ?old?"))
        XCTAssertTrue(CodexEngine.filesystem(root: "/v", privatePaths: closed).contains(#""/v/Scans (old)" = "deny", "/v/Scans (old)/**" = "deny""#))
        func reads(_ file: String) -> Bool { ClaudeCodeEngine.permits("Read", ["file_path": file], root: "/v", privatePaths: closed) }
        XCTAssertFalse(reads("scans (old)/2026/tax.pdf"))
        XCTAssertTrue(reads("Scans/tax.pdf"))
    }

    /// When only private notes have attachments, `assets` itself is closed. Its
    /// rule stood next to the one that opens it, and Codex refused every question.
    func testCodexGetsOneRuleForEachPathWhenAllTheAttachmentsAreClosed() {
        let rules = CodexEngine.filesystem(root: "/v", privatePaths: ["assets/", "audio-memos/", "\(PageTools.folder)/"], hasPageTools: true)
        for folder in ["assets", "audio-memos", PageTools.folder] {
            XCTAssertEqual(rules.components(separatedBy: "\"/v/\(folder)/**\" = ").count, 2, "one rule for \(folder)")
            XCTAssertTrue(rules.contains("\"/v/\(folder)/**\" = \"deny\""), "\(folder) stays closed")
        }
    }

    func testClaudeCodeMayWriteOnlyTheVaultsNotesAndNeverAPrivateOne() throws {
        for own in [false, true] {
            let arguments = ClaudeCodeEngine(system: "", model: "opus", effort: nil).arguments(root: "/v", privatePaths: ["Secret.md"], mcp: [], own: own)
            func value(_ flag: String) throws -> String { arguments[try XCTUnwrap(arguments.firstIndex(of: flag)) + 1] }
            XCTAssertEqual(try value("--permission-mode"), "default")
            let settings = try JSONSerialization.jsonObject(with: Data(try value("--settings").utf8)) as? [String: Any]
            let rules = try XCTUnwrap(settings?["permissions"] as? [String: [String]])
            XCTAssertEqual(rules["allow"], [], "Kore answers for each file")
            for rule in ["Read(//v/Secret.md)", "Edit(//v/Secret.md)", "Edit(//v/.kore/**)", "Edit(//v/**/.*/**)", "Bash"] {
                XCTAssertEqual(rules["deny"]?.contains(rule), true, "denied: \(rule)")
            }
        }
    }

    /// Without ToolSearch the CLI puts every connector's tools in front of the
    /// question: a few busy servers filled the whole conversation, and it
    /// stopped with "Autocompact is thrashing".
    func testClaudeCodeLooksUpConnectorToolsInsteadOfLoadingThemAll() throws {
        let pages = McpServer(id: PageToolProtocol.name, name: PageToolProtocol.name, transport: .http(url: "http://127.0.0.1:1/mcp"))
        let other = McpServer(id: "linear", name: "linear", transport: .http(url: "https://example.com/mcp"))
        for own in [false, true] {
            let arguments = ClaudeCodeEngine(system: "", model: "opus", effort: nil).arguments(root: "/v", privatePaths: [], mcp: [pages, other], own: own)
            func value(_ flag: String) throws -> String { arguments[try XCTUnwrap(arguments.firstIndex(of: flag)) + 1] }
            XCTAssertTrue(try value("--tools").components(separatedBy: ",").contains("ToolSearch"))
            let config = try JSONSerialization.jsonObject(with: Data(try value("--mcp-config").utf8)) as? [String: [String: [String: Any]]]
            XCTAssertEqual(config?["mcpServers"]?[PageToolProtocol.name]?["alwaysLoad"] as? Bool, true, "Kore's own few tools stay at hand")
            XCTAssertNil(config?["mcpServers"]?["linear"]?["alwaysLoad"])
        }
    }

    func testAStepIsSaidInWordsAndARefusedOneIsNotShownAsDone() {
        let lines = ClaudeCodeLines(root: "/v", privatePaths: [], allowOwnTools: true)
        func shown(_ tool: String, _ input: [String: Any] = [:], refused: Bool = false) -> [ToolActivity] {
            let call: [String: Any] = ["type": "tool_use", "id": "1", "name": tool, "input": input]
            let result: [String: Any] = ["type": "tool_result", "tool_use_id": "1", "content": "", "is_error": refused]
            return [("assistant", call), ("user", result)].flatMap { type, block in
                lines.read(CodexEngine.json(["type": type, "message": ["content": [block]]])) { _ in }
            }.compactMap { if case .chat(.activity(let line)) = $0 { line } else { nil } }
        }
        XCTAssertEqual(shown("mcp__kore__active_note").map(\.summary), ["Used kore: active note"])
        XCTAssertEqual(shown("ToolSearch", ["query": "select:mcp__kore__active_note"]), [], "how the CLI finds a tool is no step")
        let grep = shown("Grep", ["pattern": "status"], refused: true)
        XCTAssertEqual(grep.map(\.failed), [true])
        XCTAssertEqual(grep.map { ActivityRuns.failedLabel($0.tool) }, ["Couldn\u{2019}t search"])
    }

    func testOnlyAChatThatCanEditIsToldToWriteACollectionBlock() {
        XCTAssertTrue(ChatSettings.systemPrompt(today: "", onDevice: false).contains(CollectionFence.guide))
        XCTAssertFalse(ChatSettings.systemPrompt(today: "", onDevice: false, canEdit: false).contains(CollectionFence.guide))
    }

    func testKoreAnswersForEachFileClaudeCodeAsksAbout() throws {
        for own in [false, true] {
            let lines = ClaudeCodeLines(root: "/v", privatePaths: ["Secret.md"], allowOwnTools: own)
            func decision(_ tool: String, _ file: String) throws -> String? {
                let call: [String: Any] = ["subtype": "hook_callback", "callback_id": "fence", "input": ["tool_name": tool, "tool_input": ["file_path": file]]]
                var sent = ""
                _ = lines.read(CodexEngine.json(["type": "control_request", "request_id": "7", "request": call])) { sent = $0 }
                let answer = try JSONSerialization.jsonObject(with: Data(sent.utf8)) as? [String: Any]
                let response = answer?["response"] as? [String: Any]
                XCTAssertEqual(response?["request_id"] as? String, "7")
                return ((response?["response"] as? [String: Any])?["hookSpecificOutput"] as? [String: Any])?["permissionDecision"] as? String
            }
            XCTAssertEqual(try decision("Write", "/v/Plan.md"), "allow")
            XCTAssertEqual(try decision("Read", "/v/Secret.md"), "deny")
            XCTAssertEqual(try decision("Edit", "/v/Secret.md"), "deny")
            XCTAssertEqual(try decision("Write", "/elsewhere/Plan.md"), "deny")
        }
    }

    func testALinkInTheVaultLeadsNowhereElseAndARefusalShows() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("kore-links-\(UUID().uuidString)")
        let root = base.appendingPathComponent("vault"), away = base.appendingPathComponent("away")
        for folder in [root, away] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Linked"), withDestinationURL: away)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Gone.md"), withDestinationURL: away.appendingPathComponent("Gone.md"))
        func writes(_ file: String) -> Bool { ClaudeCodeEngine.permits("Write", ["file_path": file], root: root.path, privatePaths: []) }
        XCTAssertTrue(writes("New folder/New.md"))
        XCTAssertFalse(writes("Linked/New.md"), "a linked folder leads out")
        XCTAssertFalse(writes("Gone.md"), "a link to a file not there yet")

        let lines = ClaudeCodeLines(root: root.path, privatePaths: ["Secret.md"], allowOwnTools: false)
        let call: [String: Any] = ["type": "tool_use", "id": "1", "name": "Read", "input": ["file_path": root.path + "/Secret.md"]]
        let refused: [String: Any] = ["type": "tool_result", "tool_use_id": "1", "content": "No", "is_error": true]
        for (type, block) in [("assistant", call), ("user", refused)] {
            for case .chat(.activity(let line)) in lines.read(CodexEngine.json(["type": type, "message": ["content": [block]]]), send: { _ in }) {
                XCTAssertTrue(line.failed, "never shown as read")
                XCTAssertEqual(type, "user", "shown once it is known")
            }
        }
    }

    func testWhatClaudeCodeChangedCanBeUndone() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-undo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let lines = ClaudeCodeLines(root: root.path, privatePaths: [], allowOwnTools: false)
        func change(_ tool: String, leaving after: String, _ result: [String: Any]) throws -> [NoteChange]? {
            try after.write(to: root.appendingPathComponent("Plan.md"), atomically: true, encoding: .utf8)
            let call: [String: Any] = ["type": "tool_use", "id": "1", "name": tool, "input": ["file_path": root.path + "/Plan.md"]]
            _ = lines.read(CodexEngine.json(["type": "assistant", "message": ["content": [call]]])) { _ in }
            let done: [String: Any] = ["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "1", "content": "ok"]]], "tool_use_result": result]
            for case .chat(.activity(let line)) in lines.read(CodexEngine.json(done), send: { _ in }) { return line.changes }
            XCTFail("no line for \(tool)")
            return nil
        }
        XCTAssertEqual(try change("Write", leaving: "new", ["type": "create", "originalFile": NSNull()]), [NoteChange(path: "Plan.md", before: nil, after: "new")])
        XCTAssertEqual(try change("Edit", leaving: "- a\n- c\n", ["originalFile": "- a\n- b\n- c\n", "oldString": "- b", "newString": ""]),
                       [NoteChange(path: "Plan.md", before: "- a\n- b\n- c\n", after: "- a\n- c\n")], "a deleted line goes with its line end")
        XCTAssertEqual(try change("Edit", leaving: "a\r\nc\r\n", ["originalFile": "a\nb\n"]),
                       [NoteChange(path: "Plan.md", before: "a\r\nb\r\n", after: "a\r\nc\r\n")], "a note with Windows line ends")
        XCTAssertNil(try change("Edit", leaving: "x", ["filePath": "Plan.md"]), "a result that doesn't say what was there offers no Undo")
    }

    func testPastedFilesAndPicturesAttachButWordsStayWithTheField() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("just words", forType: .string)
        XCTAssertNil(MacChatAttachments.pasted(board))
        board.clearContents()
        board.setData(Data([1]), forType: .png)
        guard case .picture = MacChatAttachments.pasted(board) else { return XCTFail("a copied picture attaches") }
        board.clearContents()
        board.writeObjects([URL(fileURLWithPath: "/tmp/brief.pdf") as NSURL])
        guard case .files(let files) = MacChatAttachments.pasted(board) else { return XCTFail("a copied file attaches") }
        XCTAssertEqual(files.map(\.lastPathComponent), ["brief.pdf"])
    }
}
