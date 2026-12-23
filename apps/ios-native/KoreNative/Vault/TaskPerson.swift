import Foundation

/// Whose tasks the list shows.
enum TaskPerson: Hashable, Sendable {
    case everyone, you, agents, agent(String)

    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .you: "You"
        case .agents: "Agents"
        case .agent(let name): name
        }
    }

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
    /// to choose from until an agent has one.
    static func choices(in tasks: [TaskItem]) -> [Choice] {
        let agents = agents(in: tasks)
        guard !agents.isEmpty else { return [] }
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
}
