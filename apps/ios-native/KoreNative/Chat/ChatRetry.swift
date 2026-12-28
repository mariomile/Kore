import Foundation

/// An answer that starts over after an error, or takes the place of one the
/// person stopped: what the first leaves to it.
enum ChatRetry {
    /// The lines whose work is in the vault, memory included, unless undone.
    static func saved(_ lines: [ToolActivity]) -> [ToolActivity] {
        lines.filter { $0.undone != true && (ActivityRuns.changes($0) || VaultTools.memoryToolNames.contains($0.tool) && !$0.failed) }
    }

    /// The answers at the end of a chat that never got to their end.
    static func cutOff(in messages: [ChatMessage]) -> [ChatMessage] {
        messages.reversed().filter { $0.role == .assistant }.prefix { $0.stopped == true || $0.error != nil }.reversed()
    }

    /// Tells the model what `answers`, cut off before this one, already saved,
    /// so it isn't saved twice; a line `hidden` is not named. Nil when they did
    /// nothing. A stopped one may have been writing just then.
    static func note(after answers: [ChatMessage], hidden: (ToolActivity) -> Bool) -> String? {
        guard answers.contains(where: { $0.stopped == true || !$0.activity.isEmpty }) else { return nil }
        let done = saved(answers.flatMap(\.activity)).map {
            hidden($0) ? "\n- \($0.tool) on a private note" : "\n- \($0.tool): \($0.summary) (\($0.paths.joined(separator: ", ")))"
        }
        // A CLI's shell commands may have written without a line of their own.
        return "\n\n(An answer before this one was cut off. Read a note before you change it: what you would write may be there already."
            + (done.isEmpty ? "" : " These changes are saved, don't make them again:" + done.joined()) + ")"
    }
}
