import Foundation

/// The line written under an opened task before it is sent: a comment, why
/// it goes back, or who takes it and why. Both apps' task views fill one.
struct TaskReply: Equatable {
    enum Kind: Equatable { case comment, sendBack, handOver }

    /// Who a task is being handed to.
    enum Receiver: Equatable {
        case none, user, agent(String), typing(String)

        /// The name being typed for an agent that has no task yet.
        var typed: String? { if case .typing(let name) = self { name } else { nil } }
    }

    private(set) var kind = Kind.comment
    var words = ""
    var receiver = Receiver.none

    init() {}

    /// With no agent to pick and nobody to take it from, the name is typed.
    init(_ kind: Kind, on task: TaskItem, agents: [String]) {
        self.kind = kind
        if kind == .handOver, task.assignee == nil, agents.isEmpty { receiver = .typing("") }
    }

    /// What the field asks for.
    func prompt(on task: TaskItem) -> String {
        switch kind {
        case .comment: "Add a detail or a comment"
        case .sendBack: "What should \(TaskPerson.name(of: task.assignee)) change?"
        case .handOver:
            switch receiver {
            case .none, .typing(""): "Pick who takes it, then say why"
            case .user: "Why do you take it?"
            case .agent(let name), .typing(let name): "What does \(TaskPerson.name(of: name)) need to know?"
            }
        }
    }

    /// When the agent it goes to will know: Kore writes it in the note and
    /// starts nobody. Nil while no agent is picked, and for a comment.
    func arrival(on task: TaskItem) -> String? {
        let agent: String? = switch (kind, receiver) {
        case (.comment, _), (.handOver, .none), (.handOver, .user): nil
        case (.sendBack, _): task.assignee
        case (.handOver, .agent(let name)): name
        case (.handOver, .typing(let typed)): TaskStamps.naming(typed)
        }
        return agent.map { "\(TaskPerson.name(of: $0)) will see this when it next checks its tasks." }
    }

    /// The step to take with it; nil while something is still missing.
    var step: TaskStep? {
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        switch kind {
        case .comment: return .comment(words)
        case .sendBack: return .sendBack(words)
        case .handOver:
            switch receiver {
            case .none: return nil
            case .user: return .handOver(to: nil, words)
            case .agent(let name): return .handOver(to: name, words)
            case .typing(let typed): return TaskStamps.naming(typed).map { .handOver(to: $0, words) }
            }
        }
    }
}
