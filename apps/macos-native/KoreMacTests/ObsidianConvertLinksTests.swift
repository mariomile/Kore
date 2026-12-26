import XCTest
@testable import Kore_Native

/// Converting an Obsidian vault points its links at the moved files, as core
/// obsidian-import/convert.test.ts, and can continue its Git history.
final class ObsidianConvertLinksTests: XCTestCase {
    private let plan = ObsidianImport.Plan(moves: [
        .init(from: "Journal/09-10-2026.md", to: "daily/2026-10-09.md", kind: .daily),
        .init(from: "Files/pic one.png", to: "assets/pic one.png", kind: .attachment),
        .init(from: "Tpl/Meet.md", to: "templates/Meet.md", kind: .template),
    ])

    private let mapping = ObsidianImportMapping(daily: ("Journal", "DD-MM-YYYY"), attachments: "Files", templates: "Tpl")

    func testLinksFollowTheirMovedTargetsAndCodeStaysAsWritten() {
        let note = """
        ---
        day: "[[09-10-2026]]"
        ---
        See [[09-10-2026]], [[Journal/09-10-2026|that day]] and [[Tpl/Meet#Agenda]].
        ![[Files/pic one.png]] ![photo](../Files/pic%20one.png "Cover") [[pic one.png]]
        `[[09-10-2026]]` and [[Elsewhere]].
        """
        let (text, links) = ObsidianImportLinks(plan).rewrite(note, note: "Notes/a.md")
        XCTAssertEqual(text, """
        ---
        day: "[[2026-10-09]]"
        ---
        See [[2026-10-09]], [[2026-10-09|that day]] and [[templates/Meet#Agenda]].
        ![[assets/pic one.png]] ![photo](assets/pic%20one.png "Cover") [[pic one.png]]
        `[[09-10-2026]]` and [[Elsewhere]].
        """)
        XCTAssertEqual(links, 6)
    }

    func testABasesFoldersFollowTheMoves() {
        let moves = Dictionary(uniqueKeysWithValues: plan.moves.map { ($0.from, $0.to) })
        let base = """
        filters:
          - file.inFolder("Journal")
          - 'file.inFolder("Files/scans")'
          - Tpl/Meet.md
          - file.hasTag("Journal club")
        formulas:
          day: file.basename
        """
        XCTAssertEqual(ObsidianBaseRewrite.rewrite(base, mapping: mapping, moves: moves), """
        filters:
          - file.inFolder("daily")
          - 'file.inFolder("assets/scans")'
          - templates/Meet.md
          - file.hasTag("Journal club")
        formulas:
          day: file.basename
        """)
    }

    func testTheCopyRewritesLinksAndContinuesTheGitHistory() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "convert-\(UUID().uuidString)")
        let target = fm.temporaryDirectory.appending(path: "convert-copy-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root); try? fm.removeItem(at: target) }
        try fm.createDirectory(at: root.appending(path: "Journal"), withIntermediateDirectories: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        // Finder's own file in both folders is no collision.
        for folder in [root, target] { try "x".write(to: folder.appending(path: ".DS_Store"), atomically: true, encoding: .utf8) }
        try "# Day\n".write(to: root.appending(path: "Journal/09-10-2026.md"), atomically: true, encoding: .utf8)
        try "Back to [[09-10-2026]].\n".write(to: root.appending(path: "Index.md"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: root.appending(path: ".obsidian"), withIntermediateDirectories: true)
        try #"{"folder":"Journal","format":"DD-MM-YYYY","template":"Tpl/Day"}"#.write(to: root.appending(path: ".obsidian/daily-notes.json"), atomically: true, encoding: .utf8)
        let identity = ["-c", "user.name=Test", "-c", "user.email=test@example.com"]
        XCTAssertEqual(GitBackup.git(["init", "-q"], in: root)?.code, 0)
        XCTAssertEqual(GitBackup.git(["add", "-A"], in: root)?.code, 0)
        XCTAssertEqual(GitBackup.git(identity + ["commit", "-q", "-m", "Obsidian"], in: root)?.code, 0)

        XCTAssertNil(ConvertCopy.run(from: root, to: target, plan: plan, mapping: mapping, keepHistory: true))

        XCTAssertEqual(try String(contentsOf: target.appending(path: "Index.md"), encoding: .utf8), "Back to [[2026-10-09]].\n")
        XCTAssertTrue(fm.fileExists(atPath: target.appending(path: "daily/2026-10-09.md").path(percentEncoded: false)))
        let daily = try JSONSerialization.jsonObject(with: Data(contentsOf: target.appending(path: ".obsidian/daily-notes.json"))) as? [String: String]
        XCTAssertEqual(daily, ["folder": "daily", "format": "YYYY-MM-DD", "template": "templates/Day"])
        let log = GitBackup.git(["log", "--format=%s"], in: target)?.out.split(separator: "\n")
        XCTAssertEqual(log, ["Convert to Kore layout", "Obsidian"])
        XCTAssertEqual(GitBackup.git(["status", "--porcelain"], in: target)?.out, "")
        // The source is only read.
        XCTAssertEqual(try String(contentsOf: root.appending(path: "Index.md"), encoding: .utf8), "Back to [[09-10-2026]].\n")
    }

    func testWithoutHistoryTheCopyLeavesGitOut() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "convert-\(UUID().uuidString)")
        let target = fm.temporaryDirectory.appending(path: "convert-copy-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root); try? fm.removeItem(at: target) }
        try fm.createDirectory(at: root.appending(path: ".git"), withIntermediateDirectories: true)
        try "x".write(to: root.appending(path: ".git/HEAD"), atomically: true, encoding: .utf8)
        try "# A\n".write(to: root.appending(path: "A.md"), atomically: true, encoding: .utf8)
        XCTAssertNil(ConvertCopy.run(from: root, to: target, plan: plan, mapping: mapping, keepHistory: false))
        XCTAssertTrue(fm.fileExists(atPath: target.appending(path: "A.md").path(percentEncoded: false)))
        XCTAssertFalse(fm.fileExists(atPath: target.appending(path: ".git").path(percentEncoded: false)))
    }
}
