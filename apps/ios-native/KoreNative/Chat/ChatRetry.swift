import Foundation

/// An answer that starts over after an error, or takes the place of one the
/// person stopped: what the first leaves to it.
enum ChatRetry {
    /// The lines whose work is in the vault, memory included, unless undone.
    static func saved(_ lines: [ToolActivity]) -> [ToolActivity] {
        lines.filter { $0.undone != true && (ActivityRuns.changes($0) || VaultTools.memoryToolNames.contains($0.tool) && !$0.failed) }
    }

    /// Tells the model what the first try already saved, so it isn't saved
    /// twice; a line `hidden` is not named. Nil when that try did nothing.
    static func note(after reply: ChatMessage, hidden: (ToolActivity) -> Bool) -> String? {
        note("A first try at this answer was cut off.", after: reply, hidden: hidden)
    }

    /// The same for the message sent after an answer the person stopped.
    static func note(afterStopped reply: ChatMessage, hidden: (ToolActivity) -> Bool) -> String? {
        note("The answer before this message was stopped halfway.", after: reply, hidden: hidden)
    }

    private static func note(_ opening: String, after reply: ChatMessage, hidden: (ToolActivity) -> Bool) -> String? {
        guard !reply.activity.isEmpty else { return nil }
        let done = saved(reply.activity).map {
            hidden($0) ? "\n- \($0.tool) on a private note" : "\n- \($0.tool): \($0.summary) (\($0.paths.joined(separator: ", ")))"
        }
        // A CLI's shell commands may have written without a line of their own.
        return "\n\n(\(opening) Read a note before you change it: what you would write may be there already."
            + (done.isEmpty ? "" : " These changes are saved, don't make them again:" + done.joined()) + ")"
    }
}
