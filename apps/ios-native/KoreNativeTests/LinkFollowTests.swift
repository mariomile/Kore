import XCTest
@testable import Kore_Native

/// Renaming or moving a note, a folder or a picture keeps every link on what
/// it reached, and leaves everything else as written.
final class LinkFollowTests: XCTestCase {
    private var root: URL!
    private var vault: Vault!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(root: root)
    }

    override func tearDown() {
        VaultIndex.forget(root)
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ files: [String: String], byFileName: Bool = true) throws {
        for (path, text) in files.merging(byFileName ? [".obsidian/app.json": "{}"] : [:], uniquingKeysWith: { old, _ in old }) {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        vault.index?.refresh()
    }

    private func text(_ path: String) -> String { (try? vault.read(path)) ?? "<gone>" }

    /// What `L.md` says after `change`, with "Work/Old plan.md" beside it.
    private func after(_ change: (Vault) throws -> Void, _ link: String, with others: [String: String] = [:]) throws -> String {
        try? FileManager.default.removeItem(at: root)
        try write(["Work/Old plan.md": "text\n", "L.md": link].merging(others) { _, new in new })
        try change(vault)
        return text("L.md")
    }

    private func renamed(_ link: String, with others: [String: String] = [:]) throws -> String {
        try after({ _ = try $0.rename("Work/Old plan.md", to: "New plan") }, link, with: others)
    }

    private func moved(_ link: String, to folder: String = "Done", with others: [String: String] = [:]) throws -> String {
        try after({ _ = try $0.move("Work/Old plan.md", toFolder: folder) }, link, with: others)
    }

    // MARK: Rename

    func testARenameTakesEveryKindOfLinkAlong() throws {
        for (old, new) in [
            ("[[Old plan]]", "[[New plan]]"),
            ("[[Old plan|my words]]", "[[New plan|my words]]"),
            ("[[Old plan#Goals]] [[Old plan#^ab12]]", "[[New plan#Goals]] [[New plan#^ab12]]"),
            ("![[Old plan]] ![[Old plan#Goals]]", "![[New plan]] ![[New plan#Goals]]"),
            ("[[Work/Old plan]]", "[[Work/New plan]]"),
            ("[[/Work/Old plan]]", "[[/Work/New plan]]"),
            ("[[old PLAN]]", "[[New plan]]"),
            ("[[Old plan.md]] [[Work/Old plan.md#Goals]]", "[[New plan.md]] [[Work/New plan.md#Goals]]"),
            ("[[ Old plan ]]", "[[New plan]]"),
            ("| a |\n| - |\n| [[Old plan\\|x]] |\n", "| a |\n| - |\n| [[New plan\\|x]] |\n"),
            ("[[Old plan|Old plan]] [[Work/Old plan|Old plan]]", "[[New plan|New plan]] [[Work/New plan|New plan]]"),
            ("[a](Work/Old%20plan.md) [b](<Work/Old plan.md#g>) [c](./Work/Old%20plan \"t\")", "[a](Work/New%20plan.md) [b](<Work/New plan.md#g>) [c](./Work/New%20plan \"t\")"),
            ("---\nprivate: true\n---\n[[Old plan]]", "---\nprivate: true\n---\n[[New plan]]"),
            ("- one\n\t- [ ] 🎈 è [[Old plan]] [[Old plan]]\r\n> [[Old plan]]\r\n", "- one\n\t- [ ] 🎈 è [[New plan]] [[New plan]]\r\n> [[New plan]]\r\n"),
        ] { XCTAssertEqual(try renamed(old).replacingOccurrences(of: "\r\n", with: "\n"), new.replacingOccurrences(of: "\r\n", with: "\n")) }
    }

    func testCodeAndOtherWordsStay() throws {
        for same in ["`[[Old plan]]`", "```\n[[Old plan]]\n```\n", "Old plan, [[Old plans]] [[Older/Old plan]] [x](https://example.com/Work/Old%20plan.md)"] {
            XCTAssertEqual(try renamed(same), same)
        }
    }

    func testPropertiesFollowAndStayValid() throws {
        XCTAssertEqual(try renamed("---\nup: \"[[Old plan]]\"\nrel:\n  - '[[Old plan|a]]'\n---\nx"), "---\nup: \"[[New plan]]\"\nrel:\n  - '[[New plan|a]]'\n---\nx")
        let toQuotes: (Vault) throws -> Void = { _ = try $0.rename("Work/Old plan.md", to: "The \"big\" plan") }
        XCTAssertEqual(try after(toQuotes, "---\nup: \"[[Old plan]]\"\n---\nx"), "---\nup: '[[The \"big\" plan]]'\n---\nx")
        let toApostrophe: (Vault) throws -> Void = { _ = try $0.rename("Work/Old plan.md", to: "Ada's plan") }
        XCTAssertEqual(try after(toApostrophe, "---\nup: '[[Old plan]]'\n---\nx"), "---\nup: \"[[Ada's plan]]\"\n---\nx")
    }

    func testTwoNotesWithOneNameKeepTheirOwnLinks() throws {
        // "Work" sorts before "Zed": the plain link is this note's.
        XCTAssertEqual(try renamed("[[Old plan]] [[Zed/Old plan]]", with: ["Zed/Old plan.md": "z"]), "[[New plan]] [[Zed/Old plan]]")
        // "Alpha" sorts first: it is the other's.
        XCTAssertEqual(try renamed("[[Old plan]] [[Work/Old plan]]", with: ["Alpha/Old plan.md": "z"]), "[[Old plan]] [[Work/New plan]]")
    }

    func testANameAnotherNoteHasIsWrittenAsAPath() throws {
        XCTAssertEqual(try renamed("[[Old plan]] [[New plan]]", with: ["Alpha/New plan.md": "z"]), "[[Work/New plan|New plan]] [[New plan]]")
        XCTAssertEqual(try renamed("[[New plan]] ![[New plan]]", with: ["Zed/New plan.md": "z"]), "[[Zed/New plan|New plan]] ![[Zed/New plan]]")
    }

    func testAccentsAndCapitals() throws {
        try write(["Caffè.md": "t", "L.md": "[[Caffe\u{300}]]"])
        _ = try vault.rename("Caffè.md", to: "Tè")
        XCTAssertEqual(text("L.md"), "[[Tè]]")
        _ = try vault.rename("Tè.md", to: "TÈ")
        XCTAssertEqual(Array(text("L.md").utf8), Array("[[TÈ]]".utf8))
    }

    func testTheNotesOwnTitleAndLinksFollow() throws {
        try write(["Old.md": "---\na: 1\n---\n\n# Old\n[[Old#a]] [[#a]]", "Other.md": "# Old stories\n"])
        XCTAssertEqual(try vault.rename("Old.md", to: "New").relinked, ["New.md"])
        XCTAssertEqual(text("New.md"), "---\na: 1\n---\n\n# New\n[[New#a]] [[#a]]")
        _ = try vault.rename("Other.md", to: "Another")
        XCTAssertEqual(text("Another.md"), "# Old stories\n")
    }

    func testRenamingBackPutsEveryLinkBack() throws {
        let link = "[[Old plan]] [[Work/Old plan#a|b]] [c](Work/Old%20plan.md)\n"
        try write(["Work/Old plan.md": "# Old plan\n", "L.md": link])
        _ = try vault.rename("Work/Old plan.md", to: "New plan")
        _ = try vault.rename("Work/New plan.md", to: "Old plan")
        XCTAssertEqual(text("L.md"), link)
        XCTAssertEqual(text("Work/Old plan.md"), "# Old plan\n")
    }

    // MARK: Titles

    func testATitleThatNamesTheFileTakesItsLinks() throws {
        try write(["notes/my-plan.md": "# Road map\n", "L.md": "[[My plan]] [[My plan#Goals|My plan]] [[notes/my-plan|x]]"], byFileName: false)
        let result = try vault.rename("notes/my-plan.md", to: "road-map", oldTitle: "My plan")
        XCTAssertEqual(text("L.md"), "[[Road map]] [[Road map#Goals|Road map]] [[notes/road-map|x]]")
        XCTAssertEqual(text(result.path), "# Road map\n")
        XCTAssertEqual(result.relinked, ["L.md"])
    }

    func testATitleAloneTakesItsLinks() throws {
        try write(["notes/my-plan.md": "---\ntitle: My plan!\n---\n", "L.md": "[[My plan]] `[[My plan]]`"], byFileName: false)
        XCTAssertEqual(try vault.followTitle(of: "notes/my-plan.md", from: "My plan"), ["L.md"])
        XCTAssertEqual(text("L.md"), "[[My plan!]] `[[My plan]]`")
    }

    func testAFileRenamedUnderATitleThatStaysKeepsLinksByTitle() throws {
        try write(["notes/plan.md": "# Plan\n", "L.md": "[[Plan]] [[notes/plan]]"], byFileName: false)
        _ = try vault.rename("notes/plan.md", to: "road-map")
        XCTAssertEqual(text("L.md"), "[[Plan]] [[notes/road-map]]")
    }

    func testAnOldTitleAnotherNoteHasStays() throws {
        try write(["notes/a.md": "# My plan\n", "notes/b.md": "# Road map\n", "L.md": "[[My plan]]"], byFileName: false)
        XCTAssertEqual(try vault.followTitle(of: "notes/b.md", from: "My plan"), [])
        XCTAssertEqual(text("L.md"), "[[My plan]]")
    }

    func testAnOldTitleGoesAlongWhenItsLinksReachedThisNote() throws {
        try write(["notes/a.md": "# Kickoff\n", "notes/z.md": "# Meeting\n", "L.md": "[[Meeting]] [[notes/z]]"], byFileName: false)
        XCTAssertEqual(try vault.followTitle(of: "notes/a.md", from: "Meeting"), ["L.md"])
        XCTAssertEqual(text("L.md"), "[[Kickoff]] [[notes/z]]")
    }

    func testAFirstTitleTakesTheLinksByFileName() throws {
        try write(["notes/a.md": "text\n", "notes/z.md": "# a\n", "L.md": "[[a]]"], byFileName: false)
        try write(["notes/a.md": "# Kickoff\n"], byFileName: false)
        XCTAssertEqual(try vault.followTitle(of: "notes/a.md", from: "a"), ["L.md"])
        XCTAssertEqual(text("L.md"), "[[Kickoff]]")
    }

    func testANewTitleTakesNoLinksFromAnotherNote() throws {
        try write(["notes/a.md": "# Budget\n", "notes/z.md": "# Budget\n", "L.md": "[[Budget]] [[Draft]]"], byFileName: false)
        XCTAssertEqual(try vault.followTitle(of: "notes/a.md", from: "Draft"), ["L.md"])
        XCTAssertEqual(text("L.md"), "[[z|Budget]] [[Budget]]")
    }

    func testANewTitleThatWasAnAliasKeepsItsLinks() throws {
        try write(["notes/a.md": "---\naliases: [Budget]\n---\n# Budget\n", "notes/z.md": "---\naliases: [Budget]\n---\n", "L.md": "[[Budget]] [[Draft]]"], byFileName: false)
        XCTAssertEqual(try vault.followTitle(of: "notes/a.md", from: "Draft"), ["L.md"])
        XCTAssertEqual(text("L.md"), "[[Budget]] [[Budget]]")
    }

    // MARK: Move

    func testAMoveTakesPathsAlongAndLeavesNames() throws {
        for (old, new) in [
            ("[[Old plan]]", "[[Old plan]]"),
            ("[[Work/Old plan|a]] [[Work/Old plan.md#g]]", "[[Done/Old plan|a]] [[Done/Old plan.md#g]]"),
            ("| a |\n| - |\n| [[Work/Old plan\\|x]] |\n", "| a |\n| - |\n| [[Done/Old plan\\|x]] |\n"),
            ("[a](Work/Old%20plan.md)", "[a](Done/Old%20plan.md)"),
        ] { XCTAssertEqual(try moved(old), new) }
        XCTAssertEqual(try moved("[[Work/Old plan]]", to: ""), "[[Old plan]]")
    }

    func testAMoveNeverHandsALinkToATwin() throws {
        XCTAssertEqual(try moved("[[Old plan]]", to: "Zed", with: ["Xed/Old plan.md": "z"]), "[[Zed/Old plan|Old plan]]")
        XCTAssertEqual(try moved("[[Old plan]]", to: "Alpha", with: ["Bed/Old plan.md": "z"]), "[[Bed/Old plan|Old plan]]")
    }

    func testAMovedNoteStillReachesWhatIsAroundIt() throws {
        try write(["A/B/N.md": "![](../img/p.png) [x](Two.md) ![](q.png) ![[q.png]] ![[A/img/p.png|200]]", "A/img/p.png": "p", "A/B/q.png": "q", "A/B/Two.md": "2"])
        XCTAssertEqual(try vault.move("A/B/N.md", toFolder: "C").relinked, ["C/N.md"])
        XCTAssertEqual(text("C/N.md"), "![](../A/img/p.png) [x](../A/B/Two.md) ![](A/B/q.png) ![[q.png]] ![[A/img/p.png|200]]")
    }

    func testAMovedPictureTakesItsLinks() throws {
        try write(["assets/p 1.png": "p", "assets/d.pdf": "d", "L.md": "---\ncover: assets/p 1.png\n---\n![a](assets/p%201.png) ![[assets/p 1.png|200]] [[assets/d.pdf#page=2|d]] ![[p 1.png]]"])
        _ = try vault.move("assets/p 1.png", toFolder: "Pics")
        _ = try vault.move("assets/d.pdf", toFolder: "Pics")
        XCTAssertEqual(text("L.md"), "---\ncover: Pics/p 1.png\n---\n![a](Pics/p%201.png) ![[Pics/p 1.png|200]] [[Pics/d.pdf#page=2|d]] ![[p 1.png]]")
    }

    // MARK: Folders and canvases

    func testAFolderTakesNotesPicturesAndCardsAlong() throws {
        let note = "[[Two]] [t](Two.md) [out](../Out.md) ![](p.png) [[Work/Two]]"
        let canvas = #"{"nodes":[{"id":"1","type":"file","file":"Work/One.md"},{"id":"2","type":"text","text":"\"file\": \"Work/One.md\""},{"id":"3","file" : "Workshop/a.md"}]}"#
        try write(["Work/One.md": note, "Work/Two.md": "2", "Work/p.png": "p", "Out.md": "o", "Workshop/a.md": "a", "b.canvas": canvas,
                   "L.md": "[[One]] [[Work/One#g|a]] [a](Work/One.md) ![](Work/p.png) `[[Work/One]]` [[Workshop/a]]"])
        XCTAssertEqual(try vault.moveFolder("Work", to: "Archive/Work"), ["Archive/Work/One.md", "L.md", "b.canvas"])
        XCTAssertEqual(text("L.md"), "[[One]] [[Archive/Work/One#g|a]] [a](Archive/Work/One.md) ![](Archive/Work/p.png) `[[Work/One]]` [[Workshop/a]]")
        XCTAssertEqual(text("Archive/Work/One.md"), "[[Two]] [t](Two.md) [out](../../Out.md) ![](p.png) [[Archive/Work/Two]]")
        XCTAssertEqual(text("b.canvas"), canvas.replacingOccurrences(of: #""file":"Work/One.md""#, with: #""file":"Archive/Work/One.md""#))
    }

    func testAFolderThatOnlyChangesCapitals() throws {
        try write(["work/One.md": "1", "L.md": "[[work/One]]"])
        _ = try vault.moveFolder("work", to: "Work")
        XCTAssertEqual(text("L.md"), "[[Work/One]]")
    }

    func testANameThatIsTakenMovesNothing() throws {
        try write(["Work/Old plan.md": "1", "Work/New plan.md": "2", "L.md": "[[Old plan]]"])
        XCTAssertThrowsError(try vault.rename("Work/Old plan.md", to: "New plan"))
        XCTAssertEqual([text("Work/Old plan.md"), text("Work/New plan.md"), text("L.md")], ["1", "2", "[[Old plan]]"])
    }

    /// A selection dragged to a folder is one move for each note, all at once.
    func testNotesMovedTogetherKeepTheirLinks() throws {
        let count = 12
        var files: [String: String] = [:]
        for i in 0..<count { files["Old/N\(i).md"] = "[m](N\((i + 1) % count).md) [[Old/N\((i + 5) % count)|w]]" }
        try write(files)
        let vault = self.vault!
        DispatchQueue.concurrentPerform(iterations: count) { i in _ = try? vault.move("Old/N\(i).md", toFolder: "New") }
        for i in 0..<count {
            let source = "New/N\(i).md", links = text(source)
            XCTAssertTrue(links.hasSuffix("[[New/N\((i + 5) % count)|w]]"), links)
            let href = links.components(separatedBy: "(").last?.components(separatedBy: ")").first ?? ""
            XCTAssertEqual(NoteReference.markdown(href, in: source)?.path, "New/N\((i + 1) % count).md", links)
        }
    }

    // MARK: Nothing is lost

    /// Many notes are rewritten while their editors save: every line typed is
    /// there after, and every link follows.
    func testWordsTypedWhileLinksChangeAreKept() throws {
        let count = 60
        var files = ["Work/Old plan.md": "text\n"]
        for i in 0..<count { files["Notes/\(i).md"] = "[[Old plan]] one\n\nmiddle\n\nlast\n" }
        try write(files)
        let vault = self.vault!
        let isTyping = expectation(description: "typed")
        DispatchQueue.global().async {
            DispatchQueue.concurrentPerform(iterations: count) { i in
                let path = "Notes/\(i).md"
                var base = (try? vault.read(path)) ?? ""
                for turn in 0..<8 {
                    let typed = base + "typed \(turn)\n"
                    switch try? vault.saveEdit(typed, to: path, base: base) {
                    case .merged(let merged): base = merged
                    case .saved: base = typed
                    default: XCTFail("\(path) clashed")
                    }
                }
            }
            isTyping.fulfill()
        }
        _ = try vault.rename("Work/Old plan.md", to: "New plan")
        wait(for: [isTyping], timeout: 60)
        for i in 0..<count {
            XCTAssertEqual(text("Notes/\(i).md"), "[[New plan]] one\n\nmiddle\n\nlast\n" + (0..<8).map { "typed \($0)\n" }.joined())
        }
    }

    /// An editor that still holds the old text saves after the links changed.
    func testAnEditorWithTheOldTextKeepsTheNewLink() throws {
        let base = "[[Old plan]] one\n\nmiddle\n\nlast\n"
        try write(["Work/Old plan.md": "text\n", "L.md": base])
        _ = try vault.rename("Work/Old plan.md", to: "New plan")
        _ = try vault.saveEdit(base + "typed\n", to: "L.md", base: base)
        XCTAssertEqual(text("L.md"), "[[New plan]] one\n\nmiddle\n\nlast\ntyped\n")
    }

    /// Another device wrote the note between the question and the answer.
    func testLinksAreRewrittenInWhatTheFileHoldsNow() throws {
        try write(["Work/Old plan.md": "text\n", "L.md": "[[Old plan]]\n"])
        let follow = try LinkFollow(in: vault, from: "Work/Old plan.md", to: "Work/New plan.md")
        try FileManager.default.moveItem(at: vault.url(for: "Work/Old plan.md"), to: vault.url(for: "Work/New plan.md"))
        try "from the Mac\n\n[[Old plan]] and [[Old plan|again]]\n".write(to: vault.url(for: "L.md"), atomically: true, encoding: .utf8)
        ["Work/Old plan.md", "Work/New plan.md"].forEach { Vault.wrote(vault.url(for: $0)) }
        XCTAssertEqual(try follow.finish(), ["L.md"])
        XCTAssertEqual(text("L.md"), "from the Mac\n\n[[New plan]] and [[New plan|again]]\n")
    }
}
