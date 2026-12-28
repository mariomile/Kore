import XCTest
@testable import Kore_Native

/// PR 937 on the iPhone: note links in answers, folded tool lines, quiet failures, forgiving tools.
final class ChatParityTests: XCTestCase {
    private let root = "/Users/mario/Vaults/marioverse.ai"

    func testVaultPathForms() {
        let cases: [(String, String?)] = [
            ("Active/Projects/Captoo.io.md", "Active/Projects/Captoo.io.md"),
            ("/CRM/Captoo.md#Contatti", "CRM/Captoo.md"),
            ("\(root)/CRM/Companies/Captoo.md", "CRM/Companies/Captoo.md"),
            ("/Users/mario/Vaults/marioverse.ai/Active/Home%20Plan.md", "Active/Home Plan.md"),
            ("file://\(root)/Active/Plan.md", "Active/Plan.md"),
            ("file://localhost\(root)/Active/Plan.md", "Active/Plan.md"),
            ("https://captoo.io", nil),
            ("mailto:a@b.c", nil),
            ("file:///etc/hosts", nil),
            ("/Users/someone/Other/x.md", nil),
            ("C:\\Windows\\x.md", nil),
        ]
        for (href, expected) in cases {
            XCTAssertEqual(AnswerLinks.vaultPath(href, roots: [root]), expected, href)
        }
        XCTAssertEqual(AnswerLinks.vaultPath("C:\\Vault\\Active\\Plan.md", roots: ["C:\\Vault"]), "Active/Plan.md")
        // The same vault opened on the iPhone, at another path: a Mac path through its folder lands in it.
        XCTAssertEqual(AnswerLinks.vaultPath("\(root)/Active/Plan.md", roots: ["/var/mobile/iCloud/marioverse.ai"]), "Active/Plan.md")
    }

    func testNoteResolution() {
        let notes = ["Active/Projects/Captoo.io.md": "Captoo.io", "Inbox/Plan.md": "Plan"]
        func resolve(_ ref: String) -> String? {
            if notes[ref] != nil { return ref }
            return notes.first { $0.value.lowercased() == ref.lowercased() }?.key
        }
        XCTAssertEqual(AnswerLinks.note(for: "Active/Projects/Captoo.io.md", roots: [root], resolve: resolve), "Active/Projects/Captoo.io.md")
        XCTAssertEqual(AnswerLinks.note(for: "\(root)/Active/Projects/Captoo.io.md", roots: [root], resolve: resolve), "Active/Projects/Captoo.io.md")
        XCTAssertEqual(AnswerLinks.note(for: "file://\(root)/Active/Projects/Captoo.io.md", roots: [root], resolve: resolve), "Active/Projects/Captoo.io.md")
        // No note at that path: the note titled by the file name, wherever it lives.
        XCTAssertEqual(AnswerLinks.note(for: "Plan.md", roots: [root], resolve: resolve), "Inbox/Plan.md")
        XCTAssertEqual(AnswerLinks.note(for: "Old/Folder/Plan.md#Next", roots: [root], resolve: resolve), "Inbox/Plan.md")
        XCTAssertEqual(AnswerLinks.note(for: "Inbox/Plan", roots: [root], resolve: resolve), "Inbox/Plan.md")
        XCTAssertNil(AnswerLinks.note(for: "/Users/someone/Elsewhere/Plan.md", roots: [root], resolve: resolve))
        XCTAssertNil(AnswerLinks.note(for: "../Plan.md", roots: [root], resolve: resolve))
        XCTAssertNil(AnswerLinks.note(for: "Missing.md", roots: [root], resolve: resolve))
    }

    func testStepsFoldUnderTheNotesTheyRead() {
        let search = ToolActivity(tool: "search_notes", summary: "Searched")
        let read = ToolActivity(tool: "read_notes", summary: "Read", paths: ["a/Roadmap.md", "Q4 Plan.md"])
        let failed = ToolActivity(tool: "list_collection", summary: "Invalid input: missing tag", failed: true)
        let edit = ToolActivity(tool: "edit_note", summary: "Edited Atlas", paths: ["Atlas.md"])
        let steps = ActivityRuns.steps([search, read, edit, failed])
        XCTAssertEqual(steps, [search, read, failed], "a changed note is not a step")
        let name = { (path: String) in ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
        XCTAssertEqual(ActivityRuns.title(steps, name: name), "Read Roadmap and Q4 Plan")
        XCTAssertEqual(ActivityRuns.title(steps + [ToolActivity(tool: "read_notes", summary: "Read", paths: ["Q4 Plan.md", "c.md", "d.md"])], name: name),
                       "Read Roadmap, Q4 Plan and 2 more")
        XCTAssertEqual(ActivityRuns.title([search], name: name), "Worked \u{00B7} 1 step")
        XCTAssertEqual(ActivityRuns.title([search, failed], name: name), "Worked \u{00B7} 2 steps")
        XCTAssertEqual(ActivityRuns.failedNote(2), "\u{00B7} 2 didn\u{2019}t work")
        XCTAssertNil(ActivityRuns.failedNote(0))
        XCTAssertEqual(ActivityRuns.failedLabel("search_notes"), "Couldn\u{2019}t search")
        XCTAssertEqual(ActivityRuns.failedLabel("record_decision"), "Couldn\u{2019}t record the decision")
        XCTAssertEqual(ActivityRuns.failedLabel("weird_tool-x"), "Couldn\u{2019}t weird tool x")
        XCTAssertEqual(ActivityRuns.failedLabel("mcp__linear__list_issues"), "Couldn\u{2019}t use linear")
    }

    func testDecisionDescriptionDefaultsToFirstLine() {
        XCTAssertEqual(VaultTools.decisionDescription(nil, decision: "Keep Captoo.io as the only Project\nThe rest stay notes."), "Keep Captoo.io as the only Project")
        XCTAssertEqual(VaultTools.decisionDescription("Given", decision: "x"), "Given")
        XCTAssertEqual(VaultTools.decisionDescription("  ", decision: "Short"), "Short")
        let long = String(repeating: "word ", count: 40)
        let cut = VaultTools.decisionDescription(nil, decision: long)
        XCTAssertTrue(cut.hasSuffix("\u{2026}"))
        XCTAssertLessThanOrEqual(cut.count, 121)
        XCTAssertFalse(cut.dropLast().hasSuffix(" "))
    }
}
