import XCTest
@testable import Kore_Native

/// The one line over a live answer: it says what the AI does now, and becomes
/// what the answer read once it ends.
final class ChatStatusTests: XCTestCase {
    private func words(_ now: ChatNow) -> String { now.status { "Note " + $0 }.words }

    /// What the line says as `events` arrive, with all the time it needs.
    private func said(_ events: [ChatEvent]) -> [String] {
        var progress = ChatProgress(), said = 0, lines = [words(progress.now)]
        for event in events {
            progress.take(event)
            for now in [progress.next(said: said), progress.next(said: progress.begun)] where words(now) != lines.last { lines.append(words(now)) }
            said = progress.begun
        }
        return lines
    }

    func testFollowsTheReply() {
        let read = ToolActivity(tool: "read_notes", summary: "Read Plan", paths: ["Plan.md"])
        XCTAssertEqual(said([.reasoning("**Planning**"), .began("search_notes", input: ["query": "plan"]), .ended, .text(""),
                             .began("read_notes", input: ["paths": ["Plan.md"]]), .activity(read), .ended, .text("The plan")]),
                       ["Thinking", "Searching your notes", "Thinking", "Reading Note Plan.md", "Thinking", "Writing the answer"])
    }

    /// A tool over before the line could say it is said in its turn, once.
    func testAQuickToolIsStillSaid() {
        var progress = ChatProgress()
        for event: ChatEvent in [.began("search_notes", notes: []), .ended, .began("list_tags", notes: []), .ended, .text("Done")] { progress.take(event) }
        XCTAssertEqual(progress.next(said: 0), .using("list_tags", notes: []))
        XCTAssertEqual(progress.next(said: progress.begun), .writing)
    }

    /// Out of Kore, a locked screen included, no note is named.
    func testNamesNoNoteOutsideKore() {
        let nows: [ChatNow] = [.thinking, .writing, .reconnecting, .using("read_notes", notes: ["Salary.md"]), .using("edit_note", notes: ["Salary.md"]),
                               .using("mcp__linear__list", notes: [])]
        XCTAssertEqual(nows.map(\.outside), ["Thinking", "Writing the answer", "Reconnecting", "Reading your notes", "Updating a note", "Using Linear"])
    }

    /// The cloud models name a tool while its input is still being written, and
    /// it begins once the whole answer is in: the line says each tool once.
    func testACallIsNotSaidAgainWhenItRuns() {
        var progress = ChatProgress()
        progress.take(.calling("search_notes"))
        progress.take(.calling("list_tags"))
        XCTAssertEqual(progress.next(said: 1), .using("list_tags", notes: []))
        let said = progress.begun
        for event: ChatEvent in [.began("search_notes", notes: []), .ended, .began("list_tags", notes: []), .ended] { progress.take(event) }
        XCTAssertEqual(progress.next(said: said), .thinking)
        // The next one is said, and so is the note a call turns out to name.
        progress.take(.calling("search_notes"))
        XCTAssertEqual(progress.begun, said + 1)
        XCTAssertEqual(self.said([.calling("read_notes"), .began("read_notes", notes: ["Plan.md"]), .ended]),
                       ["Thinking", "Reading your notes", "Reading Note Plan.md", "Thinking"])
    }

    /// The answer is shown once it is whole. What the model says before going
    /// back to work is whole too: it shows as its next step starts.
    func testShowsOnlyWholeWords() {
        var progress = ChatProgress()
        progress.take(.text("I'll look"), written: "I'll look")
        XCTAssertEqual(progress.whole, "")
        progress.take(.began("search_notes", notes: []), written: "I'll look")
        progress.take(.ended, written: "I'll look")
        progress.take(.text("The pl"), written: "I'll look\n\nThe pl")
        XCTAssertEqual(progress.whole, "I'll look")
    }

    /// A round asked again takes back the words it had begun; a reply taken
    /// up from an earlier step keeps what that step had said.
    func testAskingAgainTakesWordsBack() {
        var progress = ChatProgress(whole: "First.")
        XCTAssertEqual(progress.whole, "First.")
        progress.take(.calling("search_notes"), written: "First.\n\nSecond.")
        XCTAssertEqual(progress.whole, "First.\n\nSecond.")
        progress.take(.again, written: "First.")
        XCTAssertEqual(progress.whole, "First.")
    }

    /// From one note to the next only the title changes on the line.
    func testTheVerbStandsApart() {
        let read = ChatStatus(icon: nil, words: "Reading Project Atlas").parts, think = ChatStatus(icon: nil, words: "Thinking").parts
        XCTAssertEqual([read.verb, read.rest], ["Reading", "Project Atlas"])
        XCTAssertEqual([think.verb, think.rest], ["Thinking", ""])
    }

    /// A helper's step doesn't cover the words the model is writing.
    func testAHelpersStepLeavesTheLine() {
        var step = ToolActivity(tool: "edit_note", summary: "Edited Plan", failed: true)
        step.aside = true
        XCTAssertEqual(said([.text("The plan"), .activity(step)]), ["Thinking", "Writing the answer"])
    }

    func testSaysEachToolPlainly() {
        XCTAssertEqual(words(.using("edit_note", notes: ["A.md"])), "Updating Note A.md")
        XCTAssertEqual(words(.using("read_notes", notes: ["A.md", "B.md", "C.md"])), "Reading 3 notes")
        XCTAssertEqual(words(.using("edit_note", notes: [])), "Updating a note")
        XCTAssertEqual(words(.using("mcp__linear__list_issues", notes: [])), "Using Linear")
        XCTAssertEqual(words(.using("something_new", notes: [])), "Working")
        for tool in ActivityRuns.tools { XCTAssertNotEqual(words(.using(tool, notes: [])), "Working", tool) }
    }

    func testAConnectorIsNamedAndShowsItsOwnLogo() {
        func status(_ tool: String) -> ChatStatus { ChatNow.using(tool, notes: []).status { $0 } }
        XCTAssertEqual(status("mcp__linear__list_issues").logo, "MarkLinear")
        XCTAssertEqual(status("mcp__claude_ai_Linear__ListIssues").words, "Using Linear")
        XCTAssertEqual(ToolActivity.used("mcp__claude_ai_Linear__ListIssues"), "Used Linear: list issues")
        XCTAssertEqual(status("mcp__claude_ai_Google_Calendar__list_events").logo, "MarkGoogleCalendar")
        XCTAssertEqual(status("mcp__GitHub__get_issue").logo, "GithubMark")
        for own in ["search_notes", "mcp__nonlinear__solve"] { XCTAssertNil(status(own).logo, own) }
    }

    func testEndsOnWhatItRead() {
        var message = ChatMessage(role: .assistant, text: "")
        func line() -> String? { ActivityRuns.finished(message) }
        XCTAssertNil(line())
        message.thinking = ChatThinking(text: "", durationMs: 12_000)
        XCTAssertEqual(line(), "Thought for 12s")
        message.error = "No connection"
        XCTAssertNil(line(), "it failed before a word")
        message.activity = [ToolActivity(tool: "read_notes", summary: "", paths: ["A.md"]), ToolActivity(tool: "search_notes", summary: "", failed: true)]
        XCTAssertEqual(line(), "Read 1 note \u{00B7} 1 didn\u{2019}t work")
    }

    func testAPhraseStaysASecond() {
        let start = Date(timeIntervalSinceReferenceDate: 100)
        XCTAssertEqual(ChatStatus.wait(since: start, now: start.addingTimeInterval(0.25)), 0.75)
        XCTAssertEqual(ChatStatus.wait(since: start, now: start.addingTimeInterval(3)), 0)
    }
}
