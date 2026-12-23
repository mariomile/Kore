import XCTest
@testable import Kore_Native

/// The answer card's Retry: on the model of the last run or on another one,
/// this once, and a run that was replaced leaves the new one alone.
@MainActor
final class AIRetryTests: XCTestCase {
    private typealias Stream = AsyncThrowingStream<String, Error>

    private let first = ChatModelChoice(providerID: "claude-cli", model: "opus")
    private let other = ChatModelChoice(providerID: "codex-cli", model: "gpt-6.3-astra")
    private var asked: [ChatModelChoice] = []
    private var runs: [Stream.Continuation] = []

    private func card() -> AIResultModel {
        AIResultModel(prompt: AIBuiltIns.all[0], choice: first) { [unowned self] choice in
            let (stream, run) = Stream.makeStream()
            asked.append(choice)
            runs.append(run)
            return stream
        }
    }

    private func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), what)
    }

    func testAnotherModelAnswersAndRetryStaysOnIt() async throws {
        let standard = ChatSettings.model
        let model = card()
        model.start()
        runs[0].yield("One")
        runs[0].finish()
        try await wait("the first answer") { !model.working }
        XCTAssertEqual(model.text, "One")

        model.start(on: other)
        XCTAssertEqual(model.text, "", "the old answer goes")
        XCTAssertTrue(model.working)
        runs[1].yield("Two")
        runs[1].finish()
        try await wait("the other model's answer") { !model.working }
        XCTAssertEqual(model.text, "Two")

        model.start()
        XCTAssertEqual(asked, [first, other, other], "Retry keeps the model of the last run")
        XCTAssertEqual(ChatSettings.model, standard, "the default model stays")
    }

    func testAReplacedRunLeavesTheNewOneAlone() async throws {
        let model = card()
        model.start()
        runs[0].yield("Slow")
        try await wait("the slow model starts") { model.text == "Slow" }

        model.start(on: other)
        runs[0].yield(" words")
        runs[0].finish(throwing: LLM.Failure(message: "Too slow"))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.working, "the new run is still on")
        XCTAssertNil(model.error)
        XCTAssertEqual(model.text, "")

        runs[1].finish(throwing: LLM.Failure(message: "No API key"))
        try await wait("the new run ends") { !model.working }
        XCTAssertEqual(model.error, "No API key")
    }

    func testClosingTheCardStopsTheModel() async throws {
        let model = card()
        model.start()
        var stopped = false
        runs[0].onTermination = { _ in Task { @MainActor in stopped = true } }
        runs[0].yield("Still")
        try await wait("the model starts") { model.text == "Still" }
        model.cancel()
        try await wait("the model stops") { stopped }
    }
}
