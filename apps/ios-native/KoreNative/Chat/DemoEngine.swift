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

    /// The answer to a question that names a card: a note's card, a picture
    /// of the vault, a rule, and a picture on the web that stays a link.
    private static let embeds = """
    The plan is all in one note.

    ::note{path="Projects/Project Atlas.md"}

    ![[atlas.png]]

    ---

    The bigger map is online: ![World map](https://example.com/map.png)

    That's the whole plan.
    """

    /// The answer to a question that asks for sources: notes named after the
    /// words, by title, by path and by file name, and one inside a sentence.
    private static let sources = """
    Two things moved this week.

    - **New oven.** The trial runs in two shops until Friday. [[2026-12-21-0930-one-oven-for-two-shops]] [Project Atlas.md](Projects/Project Atlas.md)
    - **Mills.** The price is in [[Writing well|the price list]] and it holds.
    - **Classes.** The first one is full. [[Oven notes 2026-12-21]], [[Garden]], [[Recipes]], [[Ada Lovelace]], [[Ideas for the weekend]]

    That's the week.
    """

    /// What the answer to a question that asks for the notes used reads, before
    /// one that is no longer in the vault.
    private static let used = ["Projects/Project Atlas.md", "People/Ada Lovelace.md", "Inbox/Ideas for the weekend.md", "Knowledge/Writing well.md"]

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
            continuation.yield(.calling(name))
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
        guard let guide = tools.pages?.guide, let page = LivePageFile.example(in: guide) else { return }
        guard let made = history.flatMap(\.activity).last(where: { $0.page != nil })?.page else {
            _ = await tools.answer("list_collection", input: ["tag": "project"], continuation)
            continuation.yield(.calling(PageTools.make))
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
                    let question = history.last { $0.role == .user }?.text ?? ""
                    let asksTable = question.localizedCaseInsensitiveContains("table")
                    let answer = asksTable ? Self.tables
                        : question.localizedCaseInsensitiveContains("card") ? Self.embeds
                        : question.localizedCaseInsensitiveContains("sources") ? Self.sources : Self.answer
                    // Time for a test to go to another app and come back.
                    if question.localizedCaseInsensitiveContains("slowly") {
                        for _ in 0..<15 {
                            continuation.yield(.began("search_notes", notes: []))
                            try await Task.sleep(for: .seconds(1))
                            continuation.yield(.ended)
                        }
                    }
                    if question.localizedCaseInsensitiveContains("notes used") {
                        for (name, input) in [("list_daily_notes", ["days": 1]), ("read_notes", ["paths": Self.used])] as [(String, [String: Any])] {
                            continuation.yield(.began(name, input: input))
                            continuation.report(try tools.run(name, input: input))
                            continuation.yield(.ended)
                        }
                        continuation.yield(.activity(ToolActivity(tool: "read_notes", summary: "Read Old price list", paths: ["Inbox/Old price list.md"])))
                    }
                    if asksTable {
                        continuation.yield(.text("I'll count the notes of each type first."))
                        continuation.yield(.began("search_notes", notes: []))
                        try await Task.sleep(for: .milliseconds(1200))
                        continuation.yield(.activity(ToolActivity(tool: "search_notes", summary: "Looked through notes")))
                        continuation.yield(.ended)
                    }
                    for (i, word) in answer.split(separator: " ", omittingEmptySubsequences: false).enumerated() {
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

/// Harness only, launched with `-KoreDemoChats YES`: a history of made-up
/// chats in a folder of its own, filled again at every launch, so the chats
/// list can be checked with all it shows: pins, days, models, a stopped answer.
enum DemoChats {
    static let folder: URL? = {
        guard UserDefaults.standard.bool(forKey: "KoreDemoChats") else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DemoChats", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        HostEngines.all += ["claude", "openai", "gemini"].map { logo in
            HostEngine(id: "demo-" + logo, name: logo.capitalized, logo: "Logo-" + logo, models: [AIModelOption(id: "demo", label: logo.capitalized)],
                       make: { _, _, _ in DemoEngine() })
        }
        for chat in chats { try? JSONEncoder().encode(chat).write(to: folder.appendingPathComponent(chat.id.uuidString + ".json")) }
        return folder
    }()

    private static var chats: [Conversation] {
        [
            chat("Offline map launch", "What is the plan?", "Ten hikers first, then the **two shops** in the valley.", "claude", days: 2, pinned: true),
            chat("What is still open before the trail map goes out", "What is still open?", "Two things are left: the [[Offline tiles]] and the first screen.", "claude"),
            chat("Summarize my week", "On Monday I finished the map legend with Ada. Summarize my week", "Three meetings and eleven tasks done.", "openai"),
            chat("Questions for the call with Grace about paper maps", "What do I ask Grace?", "Ask which folds wear out first.", nil, days: 1, onDevice: true),
            chat("Focaccia for twelve people", "How do I scale it?", "Double the dough, use two trays and keep the same oven time.", "claude", days: 3),
            chat("Compare three tents under two kilos", "Which one?", "| Tent | Weight |\n|---|---|\n| Ridge | 1.4 |\n\nThe lightest one costs twice as much as the other two.", "gemini", days: 40),
            chat("Plan a quiet weekend by the lake", "Plan it", "Saturday on the water, Sunday the short trail and lunch.", nil, days: 75),
            chat("Clean up the reading list", "Clean it up", "", nil, days: 80),
        ]
    }

    private static func chat(_ title: String, _ question: String, _ answer: String, _ model: String?, days: Double = 0, pinned: Bool = false, onDevice: Bool = false) -> Conversation {
        Conversation(title: title, updated: Date(timeIntervalSinceNow: -days * 86_400 - 60), pinned: pinned, messages: [
            ChatMessage(role: .user, text: question),
            ChatMessage(role: .assistant, text: answer, onDevice: onDevice ? true : nil),
        ], model: onDevice ? .apple : model.map { ChatModelChoice(providerID: "demo-" + $0, model: "demo") })
    }
}
