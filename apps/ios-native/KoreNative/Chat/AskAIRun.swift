import Foundation
import Observation

/// Ask AI on selected words: one prompt at a time, its answer as it streams.
@MainActor
@Observable
final class AskAIRun {
    enum Phase { case idle, streaming, done, failed(String) }
    /// A model's words for a rendered prompt.
    typealias Answer = @MainActor (ChatModelChoice, String) -> AsyncThrowingStream<String, Error>

    private(set) var phase = Phase.idle
    private(set) var text = ""
    private(set) var prompt: AIPrompt?
    private(set) var choice: ChatModelChoice?
    private var task: Task<Void, Never>?
    private let selection: String
    private let isPrivate: () -> Bool
    private let answer: Answer

    init(selection: String, isPrivate: @escaping () -> Bool, answer: @escaping Answer = AskAIRun.answer(by:to:)) {
        self.selection = selection
        self.isPrivate = isPrivate
        self.answer = answer
    }

    private static func answer(by choice: ChatModelChoice, to prompt: String) -> AsyncThrowingStream<String, Error> {
        choice.config.map { LLM.stream($0, system: LLMWire.transformSystemPrompt, prompt: prompt) }
            ?? AppleEngine.stream(system: LLMWire.transformSystemPrompt, prompt: prompt)
    }

    var streaming: Bool { if case .streaming = phase { true } else { false } }

    /// Runs `prompt` on `override` or the default model.
    func start(_ prompt: AIPrompt, on override: ChatModelChoice? = nil) {
        task?.cancel()
        self.prompt = prompt
        text = ""
        // The privacy gate, checked live and failing closed: a private note's
        // content never reaches a provider.
        guard !isPrivate() else {
            phase = .failed("This note is marked private, so its content is never sent to an AI provider.")
            return
        }
        let choice = override ?? ChatSettings.model
        self.choice = choice
        phase = .streaming
        let stream = answer(choice, AIBuiltIns.render(prompt.body, selection: selection))
        task = Task {
            var end = Phase.done
            do {
                for try await delta in stream {
                    guard !Task.isCancelled else { return }
                    text += delta
                }
            } catch {
                end = .failed(ChatErrorWords.plain(error.localizedDescription))
            }
            // A run that a retry replaced says nothing about the new one.
            guard !Task.isCancelled else { return }
            phase = end
        }
    }

    func cancel() { task?.cancel() }
}
