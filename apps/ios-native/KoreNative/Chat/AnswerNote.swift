import Foundation

/// A note an answer used, shown as a card under it.
struct AnswerNote: Hashable, Identifiable, Sendable {
    let path: String
    /// The AI opened it. Without this it only rode along with the question.
    let read: Bool
    var id: String { path }

    /// The tools that give the AI a note's own text.
    private static let readers: Set<String> = ["read_notes", "list_daily_notes"]

    /// The notes these steps opened, once each, in the order they were read.
    static func opened(in steps: [ToolActivity]) -> [String] {
        var seen = Set<String>()
        return steps.filter { readers.contains($0.tool) && !$0.failed }.flatMap(\.paths)
            // Claude Code reads pictures and other files with the same tool.
            .filter { VaultPath.isNote($0) && seen.insert($0).inserted }
    }

    /// Every note of an answer once: the ones attached to the question, then
    /// the ones the AI went and read.
    static func all(in answer: ChatMessage) -> [AnswerNote] {
        let opened = opened(in: answer.activity)
        var seen = Set<String>()
        return ((answer.sources ?? []) + opened).filter { seen.insert($0).inserted }
            .map { AnswerNote(path: $0, read: opened.contains($0)) }
    }

    /// The AI never saw this private note: a cloud model is not given one,
    /// also when it is attached.
    func isWithheld(onDevice: Bool, isPrivate: Bool) -> Bool {
        isPrivate && !read && !onDevice
    }
}
