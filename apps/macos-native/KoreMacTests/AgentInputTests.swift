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
        XCTAssertTrue(ClaudeCodeEngine.permits("mcp__linear__list_issues", [:], root: root), "the user's own MCP tools")
        XCTAssertTrue(ClaudeCodeEngine.permits("Read", ["file_path": "/Users/mario/Vault/Notes/Plan.md"], root: root))
        XCTAssertTrue(ClaudeCodeEngine.permits("Edit", ["file_path": "Notes/Plan.md"], root: root), "relative to the vault")
        XCTAssertFalse(ClaudeCodeEngine.permits("Read", ["file_path": "/Users/mario/.ssh/id_ed25519"], root: root))
        XCTAssertFalse(ClaudeCodeEngine.permits("Write", ["file_path": "../Vault-other/x.md"], root: root), "no climbing out")
        XCTAssertFalse(ClaudeCodeEngine.permits("Read", ["file_path": "/Users/mario/Vault-other/x.md"], root: root), "a sibling folder is outside")
        XCTAssertFalse(ClaudeCodeEngine.permits("Bash", ["command": "ls"], root: root), "no shell")
        XCTAssertTrue(ClaudeCodeEngine.permits("Glob", ["pattern": "**/*.md"], root: root), "a vault-relative pattern")
        XCTAssertFalse(ClaudeCodeEngine.permits("Glob", ["pattern": "/Users/mario/Documents/**"], root: root), "an absolute pattern outside")
        XCTAssertFalse(ClaudeCodeEngine.permits("Glob", ["pattern": "../*"], root: root), "a pattern that climbs out")
        XCTAssertFalse(ClaudeCodeEngine.permits("Read", ["file_path": "~/.ssh/id_ed25519"], root: root), "the home folder")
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

    func testClaudeCodeMayWriteInTheVaultButNotOnAPrivateNote() throws {
        for own in [false, true] {
            let arguments = ClaudeCodeEngine(system: "", model: "opus", effort: nil).arguments(root: "/v", privatePaths: ["Secret.md"], mcp: [], own: own)
            func value(_ flag: String) throws -> String { arguments[try XCTUnwrap(arguments.firstIndex(of: flag)) + 1] }
            XCTAssertEqual(try value("--permission-mode"), "acceptEdits")
            let settings = try value("--settings").replacingOccurrences(of: "\\/", with: "/")
            XCTAssertTrue(settings.contains("Edit(//v/Secret.md)") && settings.contains("Edit(//v/.kore/**)"))
        }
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
