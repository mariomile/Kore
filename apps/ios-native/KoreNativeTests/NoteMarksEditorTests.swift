import XCTest
@testable import Kore_Native

/// Obsidian's marks in the iPhone editor (NoteMarks, shared with the Mac):
/// a task's state by its box's mark, `%%comments%%` out of sight, `[^1]`
/// footnotes as small numbers a tap opens.
@MainActor final class NoteMarksEditorTests: XCTestCase {
    private func opened(_ content: String) -> EditorHarness {
        let h = EditorHarness("x")
        try? content.write(to: h.root.appendingPathComponent(h.path), atomically: true, encoding: .utf8)
        h.reopen()
        h.caret((h.text as NSString).length)
        return h
    }

    private func at(_ h: EditorHarness, _ needle: String) -> Int { (h.text as NSString).range(of: needle).location }
    private func attribute(_ h: EditorHarness, _ key: NSAttributedString.Key, _ i: Int) -> Any? {
        h.view.textStorage.attribute(key, at: i, effectiveRange: nil)
    }
    private func alpha(_ h: EditorHarness, _ i: Int) -> CGFloat {
        var a: CGFloat = 0
        ((attribute(h, .foregroundColor, i) as? UIColor) ?? .black).resolvedColor(with: h.view.traitCollection).getWhite(nil, alpha: &a)
        return a
    }

    func testEachBoxMarkDrawsItsState() {
        let h = opened("- [/] Write\n- [-] Launch\n- [>] Video\n- [x] Done\n\nlast")
        defer { h.tearDown() }
        for (line, state) in [("- [/] Write", NoteMarks.TaskState.progress), ("- [-] Launch", .cancelled), ("- [>] Video", .deferred), ("- [x] Done", .done)] {
            XCTAssertEqual((attribute(h, .koreMarker, at(h, line)) as? ListMarker)?.kind, .task(state), line)
        }
        XCTAssertNotNil(attribute(h, .strikethroughStyle, at(h, "Launch")), "a dropped task is struck through")
        XCTAssertNil(attribute(h, .strikethroughStyle, at(h, "Video")), "a deferred one is not")
    }

    func testATapOnAnOpenStateBoxCompletesIt() {
        let h = opened("- [/] Write the landing\n\nlast")
        defer { h.tearDown() }
        let box = NSRange(location: 3, length: 1)
        XCTAssertEqual(h.coordinator.setDone(box, in: h.view), false, "in progress is open")
        XCTAssertTrue(h.text.hasPrefix("- [x] Write"))
        XCTAssertEqual(h.coordinator.setDone(box, in: h.view), true)
        XCTAssertTrue(h.text.hasPrefix("- [ ] Write"))
        h.coordinator.setTask(box, to: .deferred, in: h.view)
        XCTAssertTrue(h.text.hasPrefix("- [>] Write"), "the hold menu writes the picked mark")
    }

    func testABoxThatWaitsIsApprovedOnlyAsThePageShowsIt() throws {
        let h = opened("- [?] Send the offer\n  - Then: write to Ada\n\nlast")
        defer { h.tearDown() }
        let box = NSRange(location: 3, length: 1), file = h.root.appendingPathComponent(h.path)
        let changed = "- [?] Send the offer\n  - Then: write to everyone\n\nlast"
        try changed.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertNil(h.coordinator.setDone(box, in: h.view), "the step under it is another one by now")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), changed, "nothing is written")
        XCTAssertEqual(h.text, changed, "the page shows the new step")
        XCTAssertNotNil(h.coordinator.setDone(box, in: h.view), "once shown, it can be approved")
        XCTAssertFalse(h.text.contains("[?]"))
    }

    func testCommentsAreHiddenAndTheFileKeepsThem() {
        let h = opened("Next steps. %%ask about the budget%% Then ship.\n\n%%a whole line%%\n\nlast")
        defer { h.tearDown() }
        XCTAssertEqual(alpha(h, at(h, "ask about")), 0, "an inline comment is out of sight")
        XCTAssertGreaterThan(alpha(h, at(h, "Then ship")), 0)
        let line = attribute(h, .paragraphStyle, at(h, "%%a whole")) as? NSParagraphStyle
        XCTAssertLessThan(line?.maximumLineHeight ?? 99, 1, "a comment-only line folds away")
        XCTAssertTrue(h.text.contains("%%ask about the budget%%"))
    }

    func testAnEmbeddedNotesCardReadsTheMarks() {
        XCTAssertEqual(EmbedBlock.excerpt("- [/] Draft %%soon%%\n- [-] Dropped\n%%hidden%%\nShips Friday[^1]\n\n[^1]: Decided.").string,
                       "◐ Draft\n✕ Dropped\nShips Friday¹\n¹ Decided.")
    }

    func testAFootnoteReadsAsARaisedNumberAndKnowsItsWords() {
        let h = opened("Kore ships in January.[^1]\n\n[^1]: After the beta.\n\nlast")
        defer { h.tearDown() }
        let one = at(h, "1]\n")
        XCTAssertEqual(attribute(h, .koreFootnote, one) as? String, "1")
        XCTAssertGreaterThan((attribute(h, .baselineOffset, one) as? CGFloat) ?? 0, 0, "the number is raised")
        XCTAssertEqual(alpha(h, at(h, "[^1]")), 0, "its brackets hide")
        XCTAssertEqual(NoteMarks.definitions(in: h.text)["1"], "After the beta.")
        let definition = (attribute(h, .font, at(h, "After")) as? UIFont)?.pointSize ?? 0
        XCTAssertEqual(definition, MarkdownStyler.footnoteSize, accuracy: 0.5, "the definition reads a size down")
        XCTAssertNotNil(NoteMarks.definitionRange("1", in: h.text as NSString))
    }

    // MARK: The states everywhere a task is read

    func testMarkingAPlusTaskHidesNothingUnderIt() {
        for mark in ["/", ">", "-"] {
            let text = "+ [\(mark)] Launch\n  - [ ] Write copy\n\nlast"
            XCTAssertFalse(BlockModel.isBullet("+ [\(mark)] Launch"), mark)
            XCTAssertFalse(BlockModel.isFoldedBullet("+ [\(mark)] Launch"), mark)
            let h = opened(text)
            XCTAssertGreaterThan(alpha(h, at(h, "Write copy")), 0, mark)
            let style = attribute(h, .paragraphStyle, at(h, "Write copy")) as? NSParagraphStyle
            XCTAssertNotEqual(style?.maximumLineHeight ?? 0, 0.01, "the child keeps its line under [\(mark)]")
            XCTAssertNil(BlockModel.bulletFoldEdit(NSRange(location: 0, length: 13), in: h.text as NSString), "a to-do has no fold")
            h.tearDown()
        }
    }

    func testCompletingARepeatingTaskFromAnyOpenStateLeavesTheNextOne() {
        for mark in [" ", "/", ">"] {
            let h = opened("- [\(mark)] Water plants @repeat(weekly)\n\nlast")
            XCTAssertEqual(h.coordinator.setDone(NSRange(location: 3, length: 1), in: h.view), false)
            XCTAssertTrue(h.text.contains("- [x] Water plants"), mark)
            XCTAssertTrue(h.text.contains("+ [ ] Water plants @repeat(weekly) [["), "the next one after [\(mark)]")
            h.tearDown()
        }
        let h = opened("- [/] Water plants @repeat(weekly)\n\nlast")
        defer { h.tearDown() }
        h.coordinator.setTask(NSRange(location: 3, length: 1), to: .cancelled, in: h.view)
        XCTAssertFalse(h.text.contains("+ [ ]"), "a dropped one has no next")
    }

    func testTasksListsTheOpenStatesAndClosesTheDropped() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("marks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        let file = root.appendingPathComponent("Plan.md")
        try "- [ ] A\n- [/] B\n- [>] C\n- [-] D\n- [x] E\n- [?] F\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(vault.tasks(in: "Plan.md").map(\.text), ["A", "B", "C", "F"], "one that waits for an ok is still open")
        let all = TaskText.extract(try vault.read("Plan.md"), path: "Plan.md", title: "", modified: .now, openOnly: false)
        XCTAssertEqual(all.filter(\.checked).map(\.text), ["D", "E"])

        let b = try XCTUnwrap(all.first { $0.text == "B" })
        XCTAssertTrue(try vault.toggleTask(b).after.contains("- [x] B"), "a tick completes a task in progress")
        XCTAssertTrue(try vault.toggleTask(b).after.contains("- [/] B"), "undoing the tick gives its state back")
        let d = try XCTUnwrap(all.first { $0.text == "D" })
        XCTAssertTrue(try vault.toggleTask(d).after.contains("- [ ] D"), "a dropped one reopens")
        XCTAssertTrue(try vault.toggleTask(d).after.contains("- [-] D"), "undoing that drops it again")
        XCTAssertTrue(try vault.toggleTask(d, to: true).after.contains("- [-] D"), "mark done never reopens it")

        try "- [x] Water @repeat(weekly) [[2030-01-07]]\n".write(to: file, atomically: true, encoding: .utf8)
        let done = try XCTUnwrap(TaskText.extract(try vault.read("Plan.md"), path: "Plan.md", title: "", modified: .now, openOnly: false).first)
        XCTAssertTrue(try vault.toggleTask(done).after.contains("- [ ] Water"))
        XCTAssertEqual(try vault.toggleTask(done).after.components(separatedBy: "Water").count, 2, "undoing a reopening adds no occurrence")

        let recurring = "- [ ] Water @repeat(weekly) [[2030-01-07]]\n\nlast\n"
        try recurring.write(to: file, atomically: true, encoding: .utf8)
        let water = try XCTUnwrap(vault.tasks(in: "Plan.md").first)
        XCTAssertTrue(try vault.toggleTask(water).after.hasSuffix("last\n\n+ [ ] Water @repeat(weekly) [[2030-01-14]]\n"))
        XCTAssertEqual(try vault.toggleTask(water).after, recurring, "undoing the tick takes the next one back")
        try (try vault.toggleTask(water).after + "more\n").write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(try vault.toggleTask(water).after.contains("[[2030-01-14]]\nmore"), "a next one with words after it stays")
    }

    func testBlockCommandsNeverWriteASecondBox() {
        func run(_ name: String, _ expected: String, _ act: (EditorHarness) -> Void) {
            let h = opened("- [/] Write\n\nlast")
            defer { h.tearDown() }
            h.caret(at(h, "Write") + 5)
            act(h)
            EditorHarness.spin(0)
            XCTAssertEqual(h.text.components(separatedBy: "\n")[0], expected, name)
        }
        func turn(_ kind: BlockKind) -> (EditorHarness) -> Void {
            { h in
                h.coordinator.blockSelector?.select(0)
                h.coordinator.blockSelector?.setKind(kind)
            }
        }
        run("Turn into to-do", "- [ ] Write", turn(.task))
        run("Turn into bullet", "- Write", turn(.bullet))
        run("Turn into text", "Write", turn(.text))
        run("Slash to-do", "- [ ] Write") { $0.coordinator.setBlockPrefix("- [ ] ", in: $0.view) }
        run("Checklist", "Write") { $0.command(.checklist) }
        run("Toggle done", "- [x] Write") { $0.command(.toggleDone) }
        run("Swipe right", "- [x] Write") { $0.coordinator.blockSelector?.quickAction(at: 0) }
        let dated = BlockOps.dated(NSRange(location: 0, length: 11), day: "2026-12-24", in: "- [/] Write")
        XCTAssertEqual(dated.replacement, "- [/] Write [[2026-12-24]]", "Date keeps the state")
    }

    func testAStatePickedAfterTheNoteChangedWritesNothing() {
        let h = opened("- [ ] One\n\nlast")
        defer { h.tearDown() }
        let pick = h.coordinator.taskPick(NSRange(location: 3, length: 1), in: h.view)
        h.diskChange("New first line from the Mac\n- [ ] One\n\nlast")
        let before = h.text
        XCTAssertTrue(before.hasPrefix("New first line"))
        pick(.deferred)
        XCTAssertEqual(h.text, before)
        h.diskChange("a")
        pick(.deferred)
        XCTAssertEqual(h.text, "a", "a note that got shorter is safe too")
        h.diskChange("- [ ] One\n\nlast")
        h.coordinator.taskPick(NSRange(location: 3, length: 1), in: h.view)(.deferred)
        XCTAssertTrue(h.text.hasPrefix("- [>] One"))
    }

    func testAStateHeldBeforeASyncAndLiftedAfterItWritesNothing() {
        let h = opened("Text\n\n- [ ] One")
        defer { h.tearDown() }
        let menu = h.coordinator.taskMenu(NSRange(location: 9, length: 1), at: .zero, in: h.view)
        h.diskChange("a")
        menu()
        XCTAssertEqual(h.text, "a")
    }

    func testTheBoxAnswersAHoldAndTheGutterBesideANestedOneDoesNot() throws {
        let h = opened("- [ ] One\n  - [ ] Two\n\nlast")
        defer { h.tearDown() }
        func column(_ words: String) throws -> CGRect {
            h.view.caretRect(for: try XCTUnwrap(h.view.position(from: h.view.beginningOfDocument, offset: at(h, words))))
        }
        let one = try column("One"), two = try column("Two")
        XCTAssertEqual(h.coordinator.boxHeld(at: CGPoint(x: one.minX - 14, y: one.midY), in: h.view)?.location, 3)
        XCTAssertEqual(h.coordinator.boxHeld(at: CGPoint(x: two.minX - 14, y: two.midY), in: h.view)?.location, at(h, "Two") - 3)
        XCTAssertNil(h.coordinator.boxHeld(at: CGPoint(x: one.minX - 14, y: two.midY), in: h.view), "the gutter lifts the block")
        XCTAssertNil(h.coordinator.boxHeld(at: CGPoint(x: two.minX + 10, y: two.midY), in: h.view), "so do the words")
    }

    func testAHiddenCommentDrawsNothing() {
        let h = opened("- [ ] Ship %%due 2026-12-24 @16:30 #launch [[Plan]] ![[a.png]] `code`%% then rest\n\nlast")
        defer { h.tearDown() }
        let ns = h.text as NSString
        let comment = NSUnionRange(ns.range(of: "%%due"), ns.range(of: "`%%"))
        XCTAssertNil(attribute(h, .koreChips, comment.location), "no date, time or tag chip")
        for i in comment.location..<NSMaxRange(comment) {
            XCTAssertEqual(alpha(h, i), 0, "character \(i) is out of sight")
            for key in [NSAttributedString.Key.koreLink, .koreURL, .koreTag, .backgroundColor] {
                XCTAssertNil(attribute(h, key, i), "\(key.rawValue) at \(i)")
            }
        }
        XCTAssertGreaterThan(alpha(h, at(h, "then rest")), 0)
        h.caret(at(h, "Ship"))
        XCTAssertGreaterThan(alpha(h, at(h, "#launch")), 0, "the caret's line shows it")
    }

    func testAPercentInsideCodeIsCode() {
        let h = opened("Use `a %% b` and `c %% d` here\n\nlast")
        defer { h.tearDown() }
        XCTAssertGreaterThan(alpha(h, at(h, "and")), 0)
        h.diskChange("`%%` then %%secret%% on\n\nlast")
        XCTAssertEqual(alpha(h, at(h, "secret")), 0, "a comment after code still hides")
        XCTAssertGreaterThan(alpha(h, at(h, "then")), 0)
        h.diskChange("%%it`s%% and %%that`s%% end\n\nlast")
        XCTAssertGreaterThan(alpha(h, at(h, "and")), 0, "a stray backtick in two comments hides no words between them")
        XCTAssertEqual(alpha(h, at(h, "that")), 0)
    }

    func testAFootnotesNumberIsNeverMadeALink() {
        let h = opened("Ships in January.[^12]\n\n[^12]: After the beta.\n\n```\n[^9]: in code\n```\n\nlast")
        defer { h.tearDown() }
        let ns = h.text as NSString
        XCTAssertFalse(h.coordinator.linkable(NSRange(location: at(h, "12"), length: 2), in: h.view))
        XCTAssertFalse(h.coordinator.linkable(NSRange(location: at(h, "[^12]:") + 2, length: 2), in: h.view))
        XCTAssertTrue(h.coordinator.linkable(ns.range(of: "beta"), in: h.view))
        XCTAssertNil(NoteMarks.definitions(in: h.text)["9"], "a definition in code is code")
        XCTAssertNil(NoteMarks.definitionRange("9", in: ns))
    }
}
