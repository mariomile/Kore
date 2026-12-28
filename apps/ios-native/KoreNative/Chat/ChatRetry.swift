import Foundation

/// An answer that starts over after an error: what the first try leaves to it.
enum ChatRetry {
    /// The lines whose work is in the vault, memory included, unless undone.
    static func saved(_ lines: [ToolActivity]) -> [ToolActivity] {
        lines.filter { $0.undone != true && (ActivityRuns.changes($0) || VaultTools.memoryToolNames.contains($0.tool) && !$0.failed) }
    }

    /// Tells the model what the first try already saved, so it isn't saved
    /// twice; a line `hidden` is not named. Nil when that try did nothing.
    static func note(after reply: ChatMessage, hidden: (ToolActivity) -> Bool) -> String? {
        guard !reply.activity.isEmpty else { return nil }
        let done = saved(reply.activity).map {
            hidden($0) ? "\n- \($0.tool) on a private note" : "\n- \($0.tool): \($0.summary) (\($0.paths.joined(separator: ", ")))"
        }
        // A CLI's shell commands may have written without a line of their own.
        return "\n\n(A first try at this answer was cut off. Read a note before you change it: what you would write may be there already."
            + (done.isEmpty ? "" : " These changes are saved, don't make them again:" + done.joined()) + ")"
    }
}
