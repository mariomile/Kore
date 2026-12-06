import Foundation

/// Harness only, launched with `-KoreDemoChat YES`: a canned reply that
/// waits as a model thinks, then streams in a few words at a time, so the
/// chat's motion can be checked on a simulator with no key and no Apple
/// model. It names the synthetic vault's notes (`ci/make-vault.py`) as ones
/// it wrote, which fills Made with AI.
struct DemoEngine: ChatEngine {
    static var on: Bool { UserDefaults.standard.bool(forKey: "KoreDemoChat") }

    private static let answer = """
    Here's your day. You have **three open tasks**: send the Atlas brief to the team, book the dentist, and go through [[Project Atlas]] with Ada.

    The launch moved to Friday, so the brief is the one that matters most. After that the afternoon is quiet, a good moment for [[Writing well]].

    - Send the Atlas brief
    - Book the dentist
    - Get Friday's launch ready
    """

    private static let wrote = ["Projects/Project Atlas.md", "Projects/Garden.md", "Knowledge/Writing well.md", "Inbox/Recipes.md", "Inbox/Ideas for the weekend.md", "People/Ada Lovelace.md"]

    func reply(to history: [ChatMessage], tools: VaultTools) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Task.sleep(for: .seconds(2.4))
                    var chunk = ""
                    for (i, word) in Self.answer.split(separator: " ", omittingEmptySubsequences: false).enumerated() {
                        chunk += (i == 0 ? "" : " ") + word
                        // Two or three words per delta, as a model's tokens arrive.
                        if i % 3 == 2 {
                            continuation.yield(.text(chunk))
                            chunk = ""
                            try await Task.sleep(for: .milliseconds(90))
                        }
                    }
                    if !chunk.isEmpty { continuation.yield(.text(chunk)) }
                    for path in Self.wrote { continuation.yield(.wrote(path)) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
