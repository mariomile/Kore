import Foundation

/// Harness only, launched with `-KoreDemoChat YES`: a canned reply that
/// waits as a model thinks, then streams in a few words at a time, so the
/// chat's motion can be checked on a simulator with no key and no Apple
/// model. It names the synthetic vault's notes (`ci/make-vault.py`) as ones
/// it wrote, which fills Made with AI.
struct DemoEngine: ChatEngine {
    static var on: Bool { UserDefaults.standard.bool(forKey: "KoreDemoChat") || toolsOn || pagesOn }

    private static let answer = """
    Here's your day. You have **three open tasks**: send the Atlas brief to the team, book the dentist, and go through [[Project Atlas]] with Ada.

    The launch moved to Friday, so the brief is the one that matters most. After that the afternoon is quiet, a good moment for [[Writing well]].

    - Send the Atlas brief
    - Book the dentist
    - Get Friday's launch ready
    """

    /// The answer to a question that names a table: words, a step, then words
    /// and tables with sides, marks, a link and a long column.
    private static let tables = """
    Here's what the vault holds, **by type**.

    | Type | Notes |
    |---|---:|
    | Book | 42 |
    | Person | 128 |
    | Project | To check |

    ### What to do next

    | Tag | Notes | Advice |
    |---|---:|---|
    | `type/goal` | 26 | **Goal**. Has a due date, a state and linked projects, so it reads well as a table of its own. |
    | `type/output` | 139 | **Output**. Split what was shipped from what is only a draft first, see [[Project Atlas|Atlas]]. |

    That's all of them.
    """

    private static let wrote = ["Projects/Project Atlas.md", "Projects/Garden.md", "Knowledge/Writing well.md", "Inbox/Recipes.md", "Inbox/Ideas for the weekend.md", "People/Ada Lovelace.md"]

    /// Harness only, `-KoreDemoTools YES`: runs the memory and collection tools
    /// for real over the open vault, as a model would call them, so a
    /// screenshot shows them working with no key.
    static var toolsOn: Bool { UserDefaults.standard.bool(forKey: "KoreDemoTools") }

    private static let toolCalls: [(String, [String: Any])] = [
        ("remember", ["text": "Ada leads design on Project Atlas", "source": "chat with Mario", "target": "People/Ada Lovelace.md"]),
        ("open_loop", ["title": "Send the Atlas brief to the team", "due": "2027-03-05"]),
        ("record_decision", ["title": "Launch on Friday", "description": "When Project Atlas launches", "decision": "Friday, after the QA pass"]),
        ("set_note_property", ["path": "Books/Dune.md", "key": "status", "value": "done"]),
        ("list_collection", ["tag": "book", "sortBy": "rating", "direction": "desc"]),
        ("log_episode", ["title": "Planned the Atlas launch", "summary": "Moved the launch to Friday and queued the brief.", "facts": ["Launch is Friday -> Projects/Project Atlas.md"], "next": ["Send the brief"]]),
    ]

    private func runTools(_ tools: VaultTools, _ continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation) async {
        var lines: [String] = []
        for (name, input) in Self.toolCalls {
            try? await Task.sleep(for: .milliseconds(500))
            let answer = await tools.answer(name, input: input, continuation)
            lines.append("- **\(name)**: \(answer.text.components(separatedBy: "\n").first ?? "")")
        }
        continuation.yield(.text("I ran the memory and collection tools on this vault:\n\n" + lines.joined(separator: "\n")))
    }

    /// Harness only, `-KoreDemoPages YES`: writes the guide's own page over the
    /// open vault, tried and kept as a model's would be; asked again, it
    /// corrects that page.
    static var pagesOn: Bool { UserDefaults.standard.bool(forKey: "KoreDemoPages") }

    private func runPages(_ tools: VaultTools, _ history: [ChatMessage], _ continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws {
        guard let guide = tools.pages?.guide, let page = PageTools.example(in: guide) else { return }
        guard let made = history.flatMap(\.activity).last(where: { $0.page != nil })?.page else {
            _ = await tools.answer("list_collection", input: ["tag": "project"], continuation)
            continuation.yield(.began(tool: PageTools.make))
            try await Task.sleep(for: .seconds(2))
            let answer = await tools.answer(PageTools.make, input: ["html": page], continuation)
            continuation.yield(.text(answer.isError ? answer.text : "Here they are, the freshest silence first. Tap a project to open its note."))
            return
        }
        let longestFirst = ["find": "a.weeks - b.weeks", "replace": "b.weeks - a.weeks"]
        let answer = await tools.answer(PageTools.change, input: ["path": made, "edits": [longestFirst]], continuation)
        continuation.yield(.text(answer.isError ? answer.text : "Done. The longest silence is at the top now."))
    }

    func reply(to history: [ChatMessage], tools: VaultTools) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if Self.toolsOn {
                        await runTools(tools, continuation)
                        continuation.finish()
                        return
                    }
                    if Self.pagesOn {
                        try await runPages(tools, history, continuation)
                        continuation.finish()
                        return
                    }
                    // A reasoning summary first, as a thinking model streams one.
                    for piece in ["**Reading your notes**\n\nLooking at what is open today. ", "**Planning the day**\n\nThe launch moved to Friday, so the brief comes first."] {
                        continuation.yield(.reasoning(piece))
                        try await Task.sleep(for: .milliseconds(1200))
                    }
                    var chunk = ""
                    let asksTable = history.last { $0.role == .user }?.text.localizedCaseInsensitiveContains("table") == true
                    if asksTable {
                        continuation.yield(.text("I'll count the notes of each type first."))
                        continuation.yield(.activity(ToolActivity(tool: "search_notes", summary: "Looked through notes")))
                    }
                    for (i, word) in (asksTable ? Self.tables : Self.answer).split(separator: " ", omittingEmptySubsequences: false).enumerated() {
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
