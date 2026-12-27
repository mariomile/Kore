import XCTest
@testable import Kore_Native

/// What Kore tells an agent of a page it wrote, before the page is kept.
final class LivePageCheckTests: XCTestCase {
    private func page(_ body: String = "", style: String = "", script: String = "", name: String = "Quiet projects") -> String {
        """
        <!doctype html><meta name="kore:page" content='{"name":"\(name)","reads":{"types":["project"]}}'>
        <style>h1{color:var(--kore-text)}\(style)</style>
        <h1>\(name)</h1><p id="say">This page reads your notes. Open it in Kore to see it.</p>\(body)
        <script>
        const draw = async () => { const all = await kore.notes({ type: 'project' }); say.textContent = `${all.total} projects`; kore.summary(`${all.total} projects`) }
        kore.onchange = draw; draw(); \(script)
        </script>
        """
    }

    private func problems(_ html: String, in vault: PageVault) throws -> [String] {
        guard case .live(let manifest) = LivePageFile(html: html) else { XCTFail("not a page"); return [] }
        return try LivePageCheck.problems(in: html, manifest, index: vault.index)
    }

    private func vault() throws -> PageVault {
        try PageVault([
            "Projects/Booking flow.md": "---\ntags: [type/project]\n---\n# Booking flow\n\nThe gym needs the yearly price before it decides anything.\n",
            "Projects/Secret deal.md": "---\ntags: [type/project]\nprivate: true\n---\n# Secret deal\n\nNobody may know about this one until the spring comes.\n",
        ])
    }

    func testAPageThatKeepsToTheRulesHasNoProblems() throws {
        XCTAssertEqual(try problems(page(), in: vault()), [])
        XCTAssertEqual(try problems(page(#"<svg xmlns="http://www.w3.org/2000/svg"></svg>"#, style: "#add:hover{margin:0}"), in: vault()), [])
    }

    /// The pages agents start from keep to the rules they are given.
    func testThePagesOfTheGuideHaveNoProblems() throws {
        let vault = try vault()
        XCTAssertEqual(try problems(LivePageGuide.example(), in: vault), [])
        XCTAssertEqual(try problems(LivePageGuide.read("people.html"), in: vault), [])
        XCTAssertEqual(try problems(LivePageGuide.read("../../apps/ios-native/ci/live-page-acting.html"), in: vault), [])
    }

    func testEachRuleHasItsLine() throws {
        let vault = try vault()
        for (html, word) in [
            (page(#"<img src="https://example.com/a.png">"#), "network"),
            (page(script: "say.innerHTML = all.items[0].title"), "textContent"),
            (page(style: "p{color:#ff0044}"), "Kore's colours"),
            (page(style: "p{background:rgb(1 2 3)}"), "Kore's colours"),
            (page(script: "const only = 'Projects/Booking.md'"), "file of the vault"),
            (page("<p>Leave out Booking flow</p>"), "name of a note"),
            (page(script: "const hidden = ['Booking flow']"), "name of a note"),
            (page("<p>The gym needs the yearly price before it decides anything.</p>"), "written in a note"),
            (page().replacingOccurrences(of: "kore.onchange = draw;", with: ""), "onchange"),
            (page().replacingOccurrences(of: "Open it in Kore to see it.", with: ""), "open the file in Kore"),
            ("<meta name=\"kore:page\" content='{\"name\":\"X\",\"reads\":{\"daily\":true}}'><p>Open it in Kore</p>", "never asks"),
            (page(String(repeating: "è", count: LivePageCheck.sizeLimit)), "512 KB"),
        ] {
            let found = try problems(html, in: vault)
            XCTAssertTrue(found.contains { $0.contains(word) }, "\(word): \(found)")
        }
    }

    /// The person says yes to what the mark names: it is what the page does.
    func testTheMarkSaysWhatThePageChanges() throws {
        let vault = try vault()
        func acting(_ changes: String, _ script: String) throws -> [String] {
            try problems(page(script: script).replacingOccurrences(of: #"["project"]}}"#, with: #"["project"]},"changes":\#(changes)}"#), in: vault)
        }
        XCTAssertEqual(try acting(#"{"tasks":true}"#, "if (kore.acts) say.onclick = () => kore.tick(id)"), [])
        for (changes, script, word) in [
            ("{}", "if (kore.acts) say.onclick = () => kore.tick(id)", "calls `kore.tick`"),
            (#"{"properties":["status"]}"#, "kore.acts", "never calls `kore.choose`"),
            (#"{"tasks":true}"#, "say.onclick = () => kore.tick(id)", "only while `kore.acts`"),
        ] {
            let found = try acting(changes, script)
            XCTAssertTrue(found.count == 1 && found[0].contains(word), "\(word): \(found)")
        }
    }

    func testAPrivateNoteIsNotGivenAwayByARefusal() throws {
        XCTAssertEqual(try problems(page("<p>Secret deal</p><p>Nobody may know about this one until the spring comes.</p>"), in: vault()), [])
    }

    func testAPageMayBeCalledAsANoteIs() throws {
        XCTAssertEqual(try problems(page(name: "Booking flow"), in: vault()), [])
    }

    // MARK: The trial run, as measured

    private let full = LivePageFindings.Run(items: 4, lines: ["Quiet projects", "4 projects", "Made by Claude"], summary: try? LivePageSummary(text: "4 projects", rows: []))

    func testAPageThatStandsWellHasNoFindings() {
        let findings = LivePageFindings(full: full, empty: .init(lines: ["Quiet projects", "Every project moved lately", "Made by Claude"]))
        XCTAssertEqual(findings.problems, [])
        XCTAssertEqual(findings.remarks, [])
    }

    func testTheAgentIsToldWhatWentWrong() {
        var run = full
        run.failure = "x is not defined (line 12)"
        run.refused = ["This page does not say that it reads the type “person”."]
        run.absent = ["type “client”"]
        run.overflow = 40
        let found = LivePageFindings(full: run, empty: .init(lines: ["Nothing yet"])).problems
        for word in ["line 12", "type “person”", "type “client”", "40 points"] { XCTAssertTrue(found.contains { $0.contains(word) }, "\(word): \(found)") }
    }

    /// Nothing to put right in the page, so nothing is said of it.
    func testAPageTheDeviceNeverOpenedIsNotJudged() {
        XCTAssertTrue(LivePageFindings(full: full, empty: .init()).isTried)
        XCTAssertFalse(LivePageFindings(full: full, empty: .init(isStuck: true, wasOpened: false)).isTried)
    }

    func testAPageWithNoEmptyLineIsRefused() {
        let bare = LivePageFindings(full: full, empty: .init(lines: ["Quiet projects", "Made by Claude"]))
        XCTAssertTrue(bare.problems.contains { $0.contains("With nothing to show it says nothing") }, "\(bare.problems)")
        let blank = LivePageFindings(full: full, empty: .init())
        XCTAssertEqual(blank.problems, ["It draws nothing when there is nothing to show."])
    }

    /// It read notes, and what it looks for is in none of them.
    func testAPageWithNothingToSayTodayStands() {
        let calm = ["Quiet projects", "You are up to date with every project", "Made by Claude"]
        var run = full
        run.lines = calm
        let findings = LivePageFindings(full: run, empty: .init(lines: calm))
        XCTAssertEqual(findings.problems, [])
        XCTAssertEqual(findings.remarks, ["It draws the same as in an empty vault: right only if none of the 4 it read is what it looks for."])
    }

    func testAPropertyNobodyHasIsOnlyARemark() {
        var run = full
        run.missing = ["status"]
        let findings = LivePageFindings(full: run, empty: .init(lines: ["All is quiet"]))
        XCTAssertEqual(findings.problems, [])
        XCTAssertEqual(findings.remarks, ["No note of the kind has: status."])
    }

    // MARK: What the page asks

    func testTasksComeWithTheirNoteAndDay() throws {
        let vault = try PageVault([
            "Projects/Booking flow.md": "---\ntags: [type/project]\n---\n# Booking flow\n\n+ [ ] Tell [[Leo]] the price [[2027-01-08]]\n+ [x] Write the plan\n",
            "Projects/Hidden.md": "---\ntags: [type/project]\nprivate: true\n---\n# Hidden\n\n+ [ ] Say nothing\n",
            "Other.md": "+ [ ] Not a project\n",
        ])
        let door = vault.door(types: ["project"], daily: false)
        let open = try door.tasks(.init(which: .type("project")))
        XCTAssertEqual(open.total, 1)
        XCTAssertEqual(open.items.first?.text, "Tell Leo the price")
        XCTAssertEqual(open.items.first?.due, "2027-01-08")
        XCTAssertEqual(open.items.first?.title, "Booking flow")
        XCTAssertEqual(try door.tasks(.init(which: .type("project"), done: true)).items.map(\.done), [false, true])
        XCTAssertThrowsError(try door.tasks(.init(which: .type("person"))))
    }

    func testASummaryIsShortAndPlain() throws {
        let ask = try LivePageAsk(json: ##"{"ask":"summary","text":"4 projects\n quiet","rows":[{"title":"Roadmap","bars":[1,0,2.5]},{"title":"b","detail":"9 weeks"},{"title":"c"},{"title":"d"}]}"##, today: "2026-12-22")
        guard case .summary(let summary) = ask else { return XCTFail("\(ask)") }
        XCTAssertEqual(summary.text, "4 projects quiet")
        XCTAssertEqual(summary.rows.map(\.title), ["Roadmap", "b", "c"])
        XCTAssertEqual(summary.rows[0].bars, [1, 0, 2.5])
        XCTAssertThrowsError(try LivePageAsk(json: ##"{"ask":"summary","text":"x","rows":[{"detail":"no title"}]}"##, today: "2026-12-22"))
    }

    func testARehearsalAnswersAsAnEmptyVaultAndHearsRefusals() throws {
        let vault = try vault(), rehearsal = LivePageRehearsal(isEmpty: true)
        let door = LivePageDoor(root: vault.root, index: vault.index, reads: .init(types: ["project", "client"]), rehearsal: rehearsal)
        XCTAssertEqual(try door.notes(.init(which: .type("project"))).total, 0)
        _ = door.reply(to: ##"{"ask":"notes","type":"person"}"##, today: "2026-12-22")
        XCTAssertEqual(rehearsal.heard.absent, ["type “client”"])
        XCTAssertEqual(rehearsal.heard.refused, ["This page does not say that it reads the type “person”."])
    }
}
