import XCTest
@testable import Kore_Native

/// NoteUndo on texts alone: what goes back, what stays, what is left alone.
final class NoteUndoTests: XCTestCase {
    private typealias Edit = NoteUndo.Edit

    func testAnUntouchedNoteGoesBackAsItWas() {
        XCTAssertEqual(plan("a\nb\n", "a\nB\nc\n", now: "a\nB\nc\n"), .init(change: .write("a\nb\n"), stayed: 0, left: nil))
    }

    func testTheOwnersEditedLineAndAddedLineStayAndAreCounted() {
        let got = plan("# Plan\nintro\n", "# Plan\nintro\n- one\n- two\n- three\n", now: "# Plan\nintro\n- one\n- two, by Friday\n- three\nand mine\n")
        XCTAssertEqual(got, .init(change: .write("# Plan\nintro\n- two, by Friday\nand mine\n"), stayed: 2, left: nil))
    }

    func testAnUnevenRewriteGivesBackEveryLineButTheOneTheOwnerReworded() {
        let got = plan("Book the train to Rome\nPack the bags\nCall Ada\n", "Book the flight to Rome\n", now: "Book the flight to Rome at 9\n")
        XCTAssertEqual(got.change, .write("Book the flight to Rome at 9\nPack the bags\nCall Ada\n"))
    }

    func testAnAgentLineTheOwnerOnlyDeletedGivesTheOldOneBack() {
        XCTAssertEqual(plan("a\nold\nz\n", "a\nnew\nz\n", now: "a\nz\n").change, .write("a\nold\nz\n"))
    }

    func testALineTheOwnerPutBackByHandIsNotDoubled() {
        XCTAssertEqual(plan("a\nold\nz\n", "a\nz\n", now: "a\nold\nmine\nz\n").change, .none)
        XCTAssertEqual(plan("a\nold\ntwo\nz\n", "a\nz\n", now: "a\nold\nmine\nz\n").change, .write("a\nold\nmine\ntwo\nz\n"))
    }

    func testAPropertyBothChangedKeepsTheOwnersAndTheRestGoesBack() {
        let got = plan("---\nstatus: open\ndue: May\n---\ntext\n", "---\nstatus: done\ndue: June\n---\ntext, longer\n",
                       now: "---\nstatus: paused\ndue: June\n---\ntext, longer\n")
        XCTAssertEqual(got, .init(change: .write("---\nstatus: paused\ndue: May\n---\ntext\n"), stayed: 1, left: nil))
    }

    func testAPropertyTheOwnerEditedInTheAgentsNewBlockStaysAlone() {
        let got = plan("text\n", "---\nstatus: done\ndue: June\n---\ntext, longer\n", now: "---\nstatus: paused\ndue: June\n---\ntext, longer\n")
        XCTAssertEqual(got, .init(change: .write("---\nstatus: paused\n---\ntext\n"), stayed: 1, left: nil))
    }

    func testPropertiesGoBackWholeAndStayReadable() {
        // A list rewritten on one line, which the owner then added to.
        XCTAssertEqual(plan("---\ntags:\n  - a\n---\n", "---\ntags: [a, b]\n---\n", now: "---\ntags: [a, b, c]\n---\n").change, .none)
        // One item a line: the owner's item stays, the agent's goes.
        XCTAssertEqual(plan("---\ntags:\n- a\n---\n", "---\ntags:\n- a\n- b\n---\n", now: "---\ntags:\n- a\n- b\n- c\n---\n").change,
                       .write("---\ntags:\n- a\n- c\n---\n"))
        // The block the agent deleted comes back around the owner's own.
        XCTAssertEqual(plan("---\na: 1\nb: 2\n---\ntext\n", "text\n", now: "---\nc: 3\n---\ntext\n"),
                       .init(change: .write("---\na: 1\nb: 2\nc: 3\n---\ntext\n"), stayed: 1, left: nil))
        // A value YAML would refuse was there before, and doesn't hold the rest back.
        XCTAssertEqual(plan("---\ntitle: Meeting: Atlas\n---\n", "---\ntitle: Meeting: Atlas\ndue: May\n---\n",
                            now: "---\ntitle: Meeting: Atlas\ndue: May\nmine: yes\n---\n").change, .write("---\ntitle: Meeting: Atlas\nmine: yes\n---\n"))
    }

    func testTheOwnersLineNeverJoinsTheClosingFence() {
        XCTAssertEqual(plan("---\na: 1\n---", "---\na: 1\n---\ntext\n", now: "---\na: 1\n---\ntext\nmine\n").change, .write("---\na: 1\n---\nmine\n"))
        XCTAssertEqual(plan("---\r\na: 1\r\n---\r\n", "---\r\na: 1\r\n---\r\ntext\r\n", now: "---\r\na: 1\r\n---\r\ntext\r\nmine\r\n").change,
                       .write("---\r\na: 1\r\n---\r\nmine\r\n"))
    }

    func testARewordedLineIsPairedByItsWordsNotItsPlace() {
        XCTAssertEqual(plan("Buy milk\nCall Ada\n", "Call Ada tomorrow\nBuy bread\n", now: "Call Ada tomorrow at 9\nBuy bread\n").change,
                       .write("Buy milk\nCall Ada tomorrow at 9\n"))
        XCTAssertEqual(plan("Ciao\n", "Hello\n", now: "Hello there\n").change, .none)
    }

    func testNotesThatCannotBeTakenBackAreLeftAndSayWhy() {
        let marked = "agent\nmine\n<<<<<<< Mac\na\n=======\nb\n>>>>>>> iPhone\n"
        XCTAssertEqual(plan("old\n", "agent\n", now: marked).left, .conflicted)
        XCTAssertEqual(plan("old\n", nil, now: "mine\n"), .init(change: .none, stayed: 1, left: .madeAgain))
        XCTAssertEqual(plan(nil, "agent\n", now: "agent\nmine\n"), .init(change: .none, stayed: 1, left: .addedTo))
        XCTAssertEqual(plan("old\n", "agent\n", now: nil), .init(change: .none, stayed: 0, left: .deletedSince))
    }

    func testAnOlderWriteThatCannotComeOutLeavesTheNewerOneOut() {
        // The agent made the note, the owner added to it, the agent wrote again.
        let edits = [Edit(before: nil, after: "agent\n"), Edit(before: "agent\nmine\n", after: "agent\nmine\nagain\n")]
        XCTAssertEqual(NoteUndo.plan(edits, now: "agent\nmine\nagain\n"), .init(change: .write("agent\nmine\n"), stayed: 1, left: .addedTo))
    }

    func testPutBackReturnsTheAgentsTextAndKeepsWhatCameAfterTheUndo() {
        let agent = "a\nB, mine\nC\n"
        guard case .write(let undone) = plan("a\nb\nc\n", "a\nB\nC\n", now: agent).change else { return XCTFail("nothing undone") }
        XCTAssertEqual(undone, "a\nB, mine\nc\n")
        XCTAssertEqual(plan(agent, undone, now: undone + "later\n").change, .write(agent + "later\n"))
    }

    /// Random notes and edits: nothing the owner wrote is ever lost
    /// or doubled, no line of the agent's stays, an untouched note goes back whole.
    func testNoLineOfTheOwnersIsEverLost() {
        var random = Seeded(state: 20_261_221)
        for round in 0..<3_000 {
            let before = (0..<Int.random(in: 0...8, using: &random)).map { _ in "old \(Int.random(in: 0...5, using: &random))" }
            let after = edited(before, by: "agent", &random)
            let now = edited(after, by: "mine\(round)", &random)
            let texts = [before, after, now].map { $0.joined(separator: "\n") }
            let undone = text(plan(texts[0], texts[1], now: texts[2]), now: texts[2])
            let kept = undone.components(separatedBy: "\n")
            for line in now where line.hasPrefix("mine") { XCTAssertTrue(kept.contains(line), "\(texts) lost \(line): \(undone)") }
            XCTAssertEqual(kept.filter { $0.hasPrefix("mine") }.count, now.filter { $0.hasPrefix("mine") }.count, "\(texts): \(undone)")
            XCTAssertFalse(kept.contains { $0.hasPrefix("agent") }, "\(texts) kept the agent's line: \(undone)")
            XCTAssertEqual(text(plan(texts[0], texts[1], now: texts[1]), now: texts[1]), texts[0])
        }
    }

    /// The same for a line written here and not sent yet when the agent's
    /// write came down: its "before" is this device's text, its "after" is
    /// Kore Cloud's, and the note holds the two merged.
    func testALineNotSentYetWhenTheAgentWroteStaysOnce() {
        var random = Seeded(state: 7)
        for round in 0..<3_000 {
            let base = (0..<Int.random(in: 0...6, using: &random)).map { "old \($0)" }
            let here = edited(base, by: "mine\(round)", &random), cloud = edited(base, by: "agent", &random)
            let texts = [base, here, cloud].map { $0.joined(separator: "\n") }
            let merged = NoteMerge.keepBoth(base: texts[0], ours: texts[1], theirs: texts[2], newer: .theirs)
            let undone = text(plan(texts[1], texts[2], now: merged), now: merged).components(separatedBy: "\n")
            XCTAssertEqual(undone.filter { $0.hasPrefix("mine") }, here.filter { $0.hasPrefix("mine") }, "\(texts): \(undone)")
            XCTAssertFalse(undone.contains { $0.hasPrefix("agent") }, "\(texts) kept the agent's line: \(undone)")
        }
    }

    /// Random properties: the owner's stay once each, an agent's stays only
    /// inside one the owner changed, and none is ever there twice.
    func testPropertiesTheOwnerChangedAlwaysStayOnce() {
        var random = Seeded(state: 99)
        func block(_ values: [String: String]) -> String {
            values.isEmpty ? "text\n" : "---\n" + values.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)\n" }.joined() + "---\ntext\n"
        }
        func edited(_ values: [String: String], by writer: String) -> [String: String] {
            var out = values
            for key in ["a", "b", "c", "d"] {
                switch Int.random(in: 0...3, using: &random) {
                case 0: out[key] = writer
                case 1: out[key] = nil
                default: break
                }
            }
            return out
        }
        for _ in 0..<3_000 {
            let before = edited([:], by: "old"), after = edited(before, by: "agent"), now = edited(after, by: "mine")
            var expected: [String: String] = [:]
            for key in ["a", "b", "c", "d"] {
                let theirs = now[key] != after[key] && now[key] != nil
                expected[key] = theirs ? now[key] : before[key] == after[key] ? now[key] : before[key]
            }
            let undone = text(plan(block(before), block(after), now: block(now)), now: block(now))
            XCTAssertEqual(NoteMerge.lines(undone).sorted(), NoteMerge.lines(block(expected)).sorted(), "\(before) \(after) \(now): \(undone)")
        }
    }

    // MARK: Helpers

    private func plan(_ before: String?, _ after: String?, now: String?) -> NoteUndo.Plan {
        NoteUndo.plan([Edit(before: before, after: after)], now: now)
    }

    private func text(_ plan: NoteUndo.Plan, now: String) -> String {
        if case .write(let text) = plan.change { text } else { now }
    }

    /// `lines` with a few removed, replaced or added, each new one unique.
    private func edited(_ lines: [String], by writer: String, _ random: inout Seeded) -> [String] {
        var out = lines
        for step in 0..<Int.random(in: 0...4, using: &random) {
            let new = "\(writer) \(step) \(Int.random(in: 0...99, using: &random))"
            let at = Int.random(in: 0...out.count, using: &random)
            switch Int.random(in: 0...2, using: &random) {
            case 0 where at < out.count: out.remove(at: at)
            case 1 where at < out.count: out[at] = new
            default: out.insert(new, at: at)
            }
        }
        return out
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }
}
