import XCTest
@testable import Kore_Native

/// Where agent ink's marks go in a note: told by place, not by words.
final class InkedLinesTests: XCTestCase {
    private var seq = 0

    private func run(_ id: String, _ writes: [(before: String?, after: String?)]) -> AgentRun {
        AgentRun(id: id, agent: "Claude", writes: writes.map {
            seq += 1
            return AgentWrite(path: "n.md", agent: "Claude", why: nil, atMs: Int64(seq), seq: seq, before: $0.before, after: $0.after)
        })
    }

    /// The marks as the words of their lines, on a page that shows
    /// everything after the properties.
    private func marks(_ runs: [AgentRun], in text: String, spot: ((NSRange) -> Int?)? = nil) -> [String] {
        let whole = text as NSString
        let body = NoteFrontmatter(text).bodyOffset
        return InkedLines(runs, path: "n.md").carried(to: text).places(in: text, spot: spot ?? { $0.location < body ? nil : $0.location }).map {
            "\($0.runId): " + whole.substring(with: whole.lineRange(for: NSRange(location: $0.start, length: 0))).trimmingCharacters(in: .newlines)
        }
    }

    func testAPropertyAnAgentChangedHasNoMark() {
        let before = "---\ndescription: Old words\n---\n# Acme\n\nIntro\n"
        let after = "---\ndescription: New words\n---\n# Acme\n\nIntro\n"
        XCTAssertEqual(marks([run("a", [(before, after)])], in: after), [])
        let more = after + "\n## Log\n- Called them\n"
        XCTAssertEqual(marks([run("a", [(before, more)])], in: more), ["a: - Called them"], "one mark, under the line the page shows")
    }

    func testALineIsToldFromAnotherWithItsWords() {
        let before = "---\ntype: company\n---\n# Acme\n\nsame\nmine\n"
        let after = "---\ntype: company\n---\n# Acme\n\nsame\nmine\n\n---\nsame\n"
        let places = InkedLines([run("a", [(before, after)])], path: "n.md").carried(to: after).places(in: after) { $0.location }
        XCTAssertEqual(places, [InkPlace(start: (after as NSString).length - 5, runId: "a")], "the last line, not the first one that reads the same")
    }

    func testEachStretchHasOneMarkUnderItsLastLine() {
        let before = "# T\nmine\nend\n"
        let after = "# T\none\n\ntwo\nmine\nthree\nend\n"
        let claude = run("a", [(before, after)])
        XCTAssertEqual(marks([claude], in: after), ["a: two", "a: three"])
        XCTAssertEqual(marks([claude], in: "# T\none\n\ntwo!\nmine\nthree\nend\n"), ["a: one", "a: three"], "a line edited here is the owner's")
        XCTAssertEqual(marks([claude], in: after.replacingOccurrences(of: "\n", with: "\r\n")), ["a: two", "a: three"], "a file with CRLF breaks")
    }

    func testWhatChangedBetweenTwoWritesIsTheOwners() {
        let first = run("a", [("# T\n", "# T\none\n"), ("# T\none\nmine\n", "# T\none\nmine\ntwo\n")])
        XCTAssertEqual(marks([first], in: "# T\none\nmine\ntwo\n"), ["a: one", "a: two"])
    }

    func testABlockTwoRunsWroteInHasTheNewerRunsMark() {
        let before = "| a |\n| - |\n| 1 |\n| 2 |\n| 3 |\nend\n"
        let middle = "| a |\n| - |\n| 1 |\n| 2 |\n| x |\nend\n"
        let after = "| a |\n| - |\n| y |\n| 2 |\n| x |\nend\n"
        let older = run("a", [(before, middle)]), newer = run("b", [(middle, after)])
        let last = (after as NSString).range(of: "| x |").location
        let inTable = { (line: NSRange) -> Int? in line.location <= last ? last : line.location }
        XCTAssertEqual(marks([newer, older], in: after, spot: inTable), ["b: | x |"])
        // The newer run goes on under the table: the older one has no mark in it.
        let on = after.replacingOccurrences(of: "end", with: "\nDone.\nend")
        XCTAssertEqual(marks([run("b", [(middle, on)]), older], in: on, spot: inTable), ["b: Done."])
        // Nor does it matter which of the two wrote the higher row.
        let up = "| a |\n| - |\n| x |\n| 2 |\n| y |\nend\n"
        let half = up.replacingOccurrences(of: "| y |", with: "| 3 |")
        let first = run("a", [(before, half)]), second = run("b", [(half, up)])
        XCTAssertEqual(marks([second, first], in: up, spot: inTable), ["b: | y |"])
    }

    func testLinesPutAwayPassTheMarkToTheLastOneShown() {
        let before = "# T\n", after = "# T\n## One\nfolded\nfolded too\n"
        let shown = (after as NSString).range(of: "folded").location
        XCTAssertEqual(marks([run("a", [(before, after)])], in: after) { $0.location < shown ? $0.location : nil }, ["a: ## One"])
    }

    func testAMarkMovesWithTheEditsAroundIt() {
        let places = [InkPlace(start: 4, runId: "a")]
        /// `one\ntwo` with `typed` in place of `range`.
        func moved(_ range: NSRange, _ typed: String) -> [Int] {
            let text = ("one\ntwo" as NSString).replacingCharacters(in: range, with: typed) as NSString
            let length = (typed as NSString).length
            return places.moved(in: text, edited: NSRange(location: range.location, length: length), by: length - range.length).map(\.start)
        }
        XCTAssertEqual(moved(NSRange(location: 0, length: 0), "x"), [5], "typed above")
        XCTAssertEqual(moved(NSRange(location: 4, length: 0), "x"), [4], "typed at the line's start")
        XCTAssertEqual(moved(NSRange(location: 4, length: 0), "\n"), [5], "a line break there pushes it down")
        XCTAssertEqual(moved(NSRange(location: 7, length: 0), "x"), [4], "typed after")
        XCTAssertEqual(moved(NSRange(location: 2, length: 4), ""), [], "its start is gone")
        XCTAssertEqual(moved(NSRange(location: 3, length: 1), ""), [], "joined to the line above")
    }
}
