import Foundation
import FoundationModels

/// Apple's on-device model (Foundation Models): free, offline, private. It is
/// the only model allowed to read `private: true` notes. Its context is
/// small, so it gets the last few turns as text and tool results cut short.
struct AppleEngine: ChatEngine {
    let system: String

    /// Why the model can't answer right now, in the user's words, or nil.
    static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.deviceNotEligible): return "This iPhone can't run Apple Intelligence. Pick a Claude model instead."
        case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in Settings to use the on-device model."
        case .unavailable(.modelNotReady): return "Apple's model is still downloading. Try again in a few minutes, or pick Claude."
        case .unavailable: return "Apple's model isn't available right now."
        }
    }

    func reply(to history: [ChatMessage], tools: VaultTools) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if let why = Self.unavailableReason { throw ChatError.appleUnavailable(why) }
                    let report = ToolReport(out: continuation)
                    let session = LanguageModelSession(
                        tools: [
                            SearchNotesTool(tools: tools, report: report),
                            ReadNoteTool(tools: tools, report: report),
                            RecentNotesTool(tools: tools, report: report),
                            DailyNotesTool(tools: tools, report: report),
                            TasksTool(tools: tools, report: report),
                            AddToTodayTool(tools: tools, report: report),
                            CompleteTaskTool(tools: tools, report: report),
                            // Two of the type tools: the icon list (217 names)
                            // and a whole property schema do not fit the
                            // on-device model's 4,096 tokens; a cloud model has them.
                            SetNoteTypeTool(tools: tools, report: report),
                            SetTagIconTool(tools: tools, report: report),
                        ],
                        instructions: system
                    )
                    var sent = ""
                    for try await snapshot in session.streamResponse(to: Self.prompt(history)) {
                        let full = snapshot.content
                        guard full.hasPrefix(sent) else { continue }
                        let delta = String(full.dropFirst(sent.count))
                        if !delta.isEmpty { continuation.yield(.text(delta)) }
                        sent = full
                    }
                    continuation.finish()
                } catch let error as LanguageModelSession.GenerationError {
                    continuation.finish(throwing: ChatError.appleUnavailable(Self.describe(error)))
                } catch let error as ChatError {
                    continuation.finish(throwing: error)
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    // The system can report the model available while its
                    // assets are missing (a fresh simulator, a half download):
                    // say so in plain words, keep the raw error for the log.
                    print("[kore-native] apple_model_error \(error)")
                    continuation.finish(throwing: ChatError.appleUnavailable("Apple's model couldn't start on this device yet. Try again in a few minutes, or pick Claude."))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// A one-shot streamed answer without tools, as `LLM.stream` gives on a
    /// provider: a selection action.
    static func stream(system: String, prompt: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if let why = unavailableReason { throw ChatError.appleUnavailable(why) }
                    let session = LanguageModelSession(instructions: system)
                    var sent = ""
                    for try await snapshot in session.streamResponse(to: prompt) {
                        let full = snapshot.content
                        guard full.hasPrefix(sent) else { continue }
                        continuation.yield(String(full.dropFirst(sent.count)))
                        sent = full
                    }
                    continuation.finish()
                } catch let error as LanguageModelSession.GenerationError {
                    continuation.finish(throwing: ChatError.appleUnavailable(describe(error)))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The new question with the last few turns before it, as text.
    private static func prompt(_ history: [ChatMessage]) -> String {
        guard var last = history.last else { return "" }
        // Apple's model reads text only: tell it a photo came, so it can say so.
        if let count = last.images?.count, count > 0 {
            last.text += "\n\n(The user also sent \(count == 1 ? "a photo" : "\(count) photos"), which you can't see. Say so if it matters, and suggest a Claude model.)"
        }
        // The model reads text only: attached files go in as their text, cut
        // short for its small window (a PDF as what PDFKit finds in it).
        let blocks = ChatFileParts.parts([last], pdf: false, textLimit: ChatFile.onDeviceTextChars)[0].compactMap(\.words)
        if !blocks.isEmpty { last.text = (blocks + (last.text.isEmpty ? [] : [last.text])).joined(separator: "\n\n") }
        let earlier = history.dropLast().suffix(6).map { m in
            (m.role == .user ? "User: " : "Assistant: ") + String(m.text.prefix(1_200))
        }
        guard !earlier.isEmpty else { return last.text }
        return "Conversation so far:\n" + earlier.joined(separator: "\n") + "\n\nUser: " + last.text
    }

    private static func describe(_ error: LanguageModelSession.GenerationError) -> String {
        switch error {
        case .exceededContextWindowSize: "This conversation is too long for the on-device model. Start a new chat, or pick Claude."
        case .guardrailViolation: "Apple's model declined to answer this one."
        case .unsupportedLanguageOrLocale: "Apple's model doesn't speak this language yet. Pick Claude instead."
        default: "Apple's model couldn't answer this one. Try again, or pick Claude."
        }
    }
}

// MARK: Tools for Apple's model, each over VaultTools

/// Cuts a tool result to what the on-device context can hold.
private func brief(_ output: VaultTools.Output, _ limit: Int = 3_000) -> String {
    output.text.count > limit ? String(output.text.prefix(limit)) + "\n[…cut]" : output.text
}

/// Tells the chat when a tool begins, by Kore's name for it, and what it did.
private struct ToolReport: Sendable {
    let out: AsyncThrowingStream<ChatEvent, Error>.Continuation

    func callAsFunction(_ tool: String, notes: [String] = [], run: () throws -> VaultTools.Output) rethrows -> VaultTools.Output {
        out.yield(.began(tool, notes: notes))
        defer { out.yield(.ended) }
        let output = try run()
        out.report(output)
        return output
    }
}

private struct SearchNotesTool: Tool {
    let tools: VaultTools
    let report: ToolReport
    let name = "searchNotes"
    let description = "Search the user's notes by words. Returns titles, paths and previews."

    @Generable struct Arguments {
        @Guide(description: "Words to look for") var query: String
    }

    func call(arguments: Arguments) async throws -> String {
        let output = report("search_notes") { tools.search(arguments.query, limit: 6) }
        return brief(output)
    }
}

private struct ReadNoteTool: Tool {
    let tools: VaultTools
    let report: ToolReport
    let name = "readNote"
    let description = "Read one note by its path or title."

    @Generable struct Arguments {
        @Guide(description: "The note's path or title") var note: String
    }

    func call(arguments: Arguments) async throws -> String {
        let output = try report("read_notes", notes: [arguments.note]) { try tools.read([arguments.note]) }
        return brief(output, 4_000)
    }
}

private struct RecentNotesTool: Tool {
    let tools: VaultTools
    let report: ToolReport
    let name = "recentNotes"
    let description = "The notes edited most recently."

    @Generable struct Arguments {
        @Guide(description: "How many, 1 to 15", .range(1...15)) var limit: Int
    }

    func call(arguments: Arguments) async throws -> String {
        let output = report("list_recent_notes") { tools.recent(limit: arguments.limit) }
        return brief(output)
    }
}

private struct DailyNotesTool: Tool {
    let tools: VaultTools
    let report: ToolReport
    let name = "dailyNotes"
    let description = "Read the user's daily notes for the last days, today first."

    @Generable struct Arguments {
        @Guide(description: "How many days back, 1 to 7", .range(1...7)) var days: Int
    }

    func call(arguments: Arguments) async throws -> String {
        let output = report("list_daily_notes") { tools.daily(days: arguments.days) }
        return brief(output)
    }
}

private struct TasksTool: Tool {
    let tools: VaultTools
    let report: ToolReport
    let name = "openTasks"
    let description = "The user's open tasks, today's first."

    @Generable struct Arguments {
        @Guide(description: "How many, 1 to 20", .range(1...20)) var limit: Int
    }

    func call(arguments: Arguments) async throws -> String {
        let output = report("list_tasks") { tools.tasks(limit: arguments.limit) }
        return brief(output)
    }
}

private struct AddToTodayTool: Tool {
    let tools: VaultTools
    let report: ToolReport
    let name = "addToToday"
    let description = "Add a line or a task to today's daily note."

    @Generable struct Arguments {
        @Guide(description: "The text to add") var text: String
        @Guide(description: "True to add it as a task") var task: Bool
    }

    func call(arguments: Arguments) async throws -> String {
        let output = try report("add_to_today") { try tools.addToToday(arguments.text, task: arguments.task) }
        return output.text
    }
}

private struct SetNoteTypeTool: Tool {
    let tools: VaultTools
    let report: ToolReport
    let name = "setNoteType"
    let description = "Give a note a type (a tag such as person or project), or take it off."

    @Generable struct Arguments {
        @Guide(description: "The note's title or path") var note: String
        @Guide(description: "The type, one word without #") var type: String
        @Guide(description: "True to take the type off") var remove: Bool
    }

    func call(arguments: Arguments) async throws -> String {
        let output = try report("set_note_type", notes: [arguments.note]) { try tools.setNoteType(path: arguments.note, tag: arguments.type, remove: arguments.remove) }
        return output.text
    }
}

private struct SetTagIconTool: Tool {
    let tools: VaultTools
    let report: ToolReport
    let name = "setTypeIcon"
    let description = "Set the icon of a type, as an icon name; empty clears it."

    @Generable struct Arguments {
        @Guide(description: "The type, one word without #") var type: String
        @Guide(description: "The icon name, or empty to clear") var icon: String
    }

    func call(arguments: Arguments) async throws -> String {
        let icon = arguments.icon.trimmingCharacters(in: .whitespaces)
        let output = try report("set_tag_icon") { try tools.setTagIcon(tag: arguments.type, icon: icon.isEmpty ? nil : icon) }
        return output.text
    }
}

private struct CompleteTaskTool: Tool {
    let tools: VaultTools
    let report: ToolReport
    let name = "completeTask"
    let description = "Tick an open task, given its words."

    @Generable struct Arguments {
        @Guide(description: "The task's words") var text: String
    }

    func call(arguments: Arguments) async throws -> String {
        let output = try report("complete_task") { try tools.completeTask(arguments.text, in: nil) }
        return output.text
    }
}
