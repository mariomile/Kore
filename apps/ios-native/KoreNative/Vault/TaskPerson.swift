import Foundation

/// Whose tasks the list shows.
enum TaskPerson: Hashable, Sendable, RawRepresentable {
    case everyone, you, agents, agent(String)

    /// Stored as `you`, `agents` or `@ada`: anything else is everyone.
    init(rawValue: String) {
        self = switch rawValue {
        case "you": .you
        case "agents": .agents
        case let name where name.hasPrefix("@"): .agent(String(name.dropFirst()))
        default: .everyone
        }
    }

    var rawValue: String {
        switch self {
        case .everyone: ""
        case .you: "you"
        case .agents: "agents"
        case .agent(let name): "@" + name
        }
    }

    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .you: "You"
        case .agents: "Agents"
        case .agent(let name): name
        }
    }

    /// How a task's owner is named on screen: `claude-code` reads as Claude
    /// Code, and nobody is the user.
    static func name(of agent: String?) -> String { agent.map(AgentLook.name) ?? "You" }

    /// `title`, with an agent's name as people read it.
    var shownName: String { if case .agent(let agent) = self { Self.name(of: agent) } else { title } }

    /// What waits for the user's ok is theirs to do, whoever did the work.
    func shows(_ task: TaskItem) -> Bool {
        switch self {
        case .everyone: true
        case .you: task.isYours
        case .agents: task.assignee != nil
        case .agent(let name): task.assignee?.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    /// The people `tasks` can be narrowed to, with how many each has: nobody
    /// to choose from until an agent has one. The one chosen stays among
    /// them when their last task is done.
    static func choices(in tasks: [TaskItem], chosen: TaskPerson = .everyone) -> [Choice] {
        var agents = agents(in: tasks)
        if case .agent(let name) = chosen, !agents.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { agents.append(name) }
        guard !agents.isEmpty || chosen != .everyone else { return [] }
        return ([.everyone, .you, .agents] + agents.map(agent)).map { person in
            Choice(person: person, count: tasks.count(where: person.shows))
        }
    }

    struct Choice: Hashable, Sendable {
        let person: TaskPerson
        let count: Int
    }

    /// The agents that have a task, by name, each once however it is typed.
    static func agents(in tasks: [TaskItem]) -> [String] {
        var names: [String: String] = [:]
        for name in tasks.compactMap(\.assignee) where names[name.lowercased()] == nil { names[name.lowercased()] = name }
        return names.values.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

extension TaskItem {
    /// The user's own, or waiting for their ok.
    var isYours: Bool { waitsForApproval || assignee == nil }
    /// It has more to read than its words: it opens on what was said.
    var isDiscussed: Bool { waitsForApproval || assignee != nil || update != nil }
}
