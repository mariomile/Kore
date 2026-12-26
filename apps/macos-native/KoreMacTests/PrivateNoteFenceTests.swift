import XCTest
@testable import Kore_Native

/// The private notes no agent CLI in the chat may open: wherever the line
/// stands in the frontmatter and wherever the file is in the vault. Claude
/// Code asks for each file, so there a note is private from the moment it says so.
final class PrivateNoteFenceTests: XCTestCase {
    private var vault: Vault!
    private var root: String { vault.root.path }

    override func setUpWithError() throws {
        vault = Vault(root: FileManager.default.temporaryDirectory.appendingPathComponent("kore-fence-\(UUID().uuidString)", isDirectory: true))
        try FileManager.default.createDirectory(at: vault.root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: vault.root) }

    private func write(_ text: String, to path: String) throws {
        let file = vault.url(for: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    /// Frontmatter of more than `bytes`, `private: true` as its first or last line.
    private func locked(over bytes: Int, first: Bool = true) -> String {
        let links = "related:\n" + String(repeating: "  - \"[[Città \(bytes)]]\"\n", count: bytes / 16)
        return "---\n" + (first ? "private: true\n" + links : links + "private: true\n") + "---\n# Plan\n"
    }

    func testALongFrontmatterKeepsItsNotePrivate() throws {
        try write(locked(over: 2_048), to: "First.md")
        try write(locked(over: 40_000, first: false), to: "Folder/Last.md")
        try write("---\nprivate: true\n---", to: "Bare.md")
        // The 4,096th byte ends the dashes of a line that is no fence.
        let opening = "---\ntitle: "
        try write(opening + String(repeating: "x", count: 4_096 - opening.utf8.count - 4) + "\n---x: 1\nprivate: true\n---\n", to: "Cut.md")
        try write("---\nprivate: true\n" + String(repeating: "words\n", count: 2_000), to: "Never closed.md")
        try write("---\ntitle: Open\n---\nprivate: true\n", to: "Open.md")
        try write("# Plan\n", to: "Plan.md")
        try write("", to: "Empty.md")
        XCTAssertEqual(Set(AgentCLI.privatePaths(in: vault)), ["First.md", "Folder/Last.md", "Bare.md", "Cut.md"])
    }

    func testANoteThatCannotBeReadCountsAsPrivate() throws {
        try write("# Plan\n", to: "Plan.md")
        let file = vault.url(for: "Plan.md").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file) }
        try write("# Open\n", to: "Work/Open.md")
        for file in ["assets/any.pdf", "assets/2026/any.png", "assets/any.pdf.kore.md", "Work/beside.png"] { try write("words", to: file) }
        XCTAssertEqual(AgentCLI.privatePaths(in: vault), ["Plan.md", "Work/beside.png", "assets/"], "it may use any file: a folder of files is one entry")
    }

    func testADeletedPrivateNoteStaysPrivate() throws {
        try write(locked(over: 0), to: "Secret.md")
        let trashed = try vault.trash("Secret.md")
        try write(locked(over: 0), to: "Shouting.MD")
        XCTAssertEqual(Set(AgentCLI.privatePaths(in: vault)), [trashed, "Shouting.MD"])
    }

    func testANoteMadePrivateDuringAnAnswerIsRefused() throws {
        try write("# Plan\n", to: "Plan.md")
        try write("# Other\n", to: "Folder/Other.md")
        let listed = AgentCLI.privatePaths(in: vault)
        XCTAssertEqual(listed, [])
        func permits(_ tool: String, _ input: [String: Any]) -> Bool { ClaudeCodeEngine.permits(tool, input, root: root, privatePaths: listed) }
        for tool in ["Read", "Write", "Edit"] { XCTAssertTrue(permits(tool, ["file_path": "Plan.md"]), tool) }

        try write(locked(over: 4_096), to: "Plan.md")
        try write(locked(over: 0), to: "New.md")
        for tool in ["Read", "Write", "Edit"] {
            XCTAssertFalse(permits(tool, ["file_path": "Plan.md"]), "\(tool): made private")
            XCTAssertFalse(permits(tool, ["file_path": "\(root)/New.md"]), "\(tool): written since")
        }
        XCTAssertTrue(permits("Read", ["file_path": "Folder/Other.md"]))
        XCTAssertTrue(permits("Write", ["file_path": "Folder/Not there yet.md"]))
        XCTAssertTrue(permits("Glob", ["path": "Folder", "pattern": "*.md"]), "a folder is no note")
    }

    /// Kore's one rule for a file (asset-privacy.ts): one private note that uses it closes it.
    func testTheFilesOfAPrivateNoteAreClosedToo() throws {
        try write("---\nprivate: true\ncover: assets/Cover.jpg\nphoto: 'L''estate.png'\n---\n# Plan\n\n![[scan.pdf]] and ![](../assets/due%20citt%C3%A0.png)\n<img src=\"assets/shared.png\"> <img src=\"assets/R&amp;D.png\"> [memo](audio-memos/memo\\(1\\).m4a)\nSee Public.md in Casa v1.2 and _assets/my-plan.png_. Read [[told.png.kore.md]] <img src=\"dell&#39;arco.png\">\n", to: "notes/Plan.md")
        try write("# Public\n\n![[shared.png]] ![[open.png]]\n", to: "Public.md")
        for file in ["assets/cover.jpg", "assets/scan.pdf", "assets/scan.pdf.kore.md", "assets/due citta\u{300}.png", "assets/shared.png", "audio-memos/memo(1).m4a",
                     "assets/open.png", "assets/open.png.kore.md", "assets/can.pdf", "assets/lonely.png", "assets/R&D.png", "assets/my-plan.png", "assets/L'estate.png", "assets/dell'arco.png", "assets/told.png", "Casa v1.2/open.txt"] { try write("words", to: file) }
        XCTAssertEqual(Set(AgentCLI.privatePaths(in: vault)), [
            "notes/Plan.md", "assets/cover.jpg", "assets/scan.pdf", "assets/scan.pdf.kore.md", "assets/due citta\u{300}.png", "assets/shared.png", "audio-memos/", "assets/R&D.png", "assets/my-plan.png", "assets/L'estate.png", "assets/dell'arco.png", "assets/told.png",
        ])
    }
}
