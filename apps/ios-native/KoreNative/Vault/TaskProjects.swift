import Foundation

/// The project a task groups under in the Projects view, as Kore's
/// task-views.ts decides it: a project is a folder note (`Projects/Kore/Kore.md`
/// gathers every note under `Projects/Kore/`), else the task's own note. A
/// task jotted in a daily note counts under the project its own line links
/// (`- [ ] call Andrea [[Kore]]`).
struct TaskProject: Equatable, Hashable {
    let path: String
    let title: String
}

struct TaskProjects: Equatable {
    static let none = TaskProjects(notes: [], linked: [:])

    /// The vault's folder notes.
    let notes: Set<String>
    /// Task id to the project its own line links.
    let linked: [String: TaskProject]

    /// `…/Name/Name.md`.
    static func isFolderNote(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        guard parts.count >= 2 else { return false }
        let name = parts[parts.count - 1]
        return (name.lowercased().hasSuffix(".md") ? name.dropLast(3) : name) == parts[parts.count - 2]
    }

    /// The nearest enclosing folder whose folder note exists, else the note itself.
    func project(forNote path: String, title: String) -> TaskProject {
        let parts = path.split(separator: "/").map(String.init)
        var depth = parts.count - 1
        while depth >= 1 {
            let name = parts[depth - 1]
            let candidate = (Array(parts[..<depth]) + [name + ".md"]).joined(separator: "/")
            if notes.contains(candidate) { return TaskProject(path: candidate, title: name) }
            depth -= 1
        }
        return TaskProject(path: path, title: title)
    }

    /// The project `task` is grouped under, nil when it is not in Projects:
    /// a task written in a project's folder belongs there; else a project its
    /// line links; else a regular note is its own project. A daily note's
    /// task needs a link to be in Projects at all.
    func project(for task: TaskItem, inDaily: Bool) -> TaskProject? {
        let own = inDaily ? nil : project(forNote: task.notePath, title: task.noteTitle)
        if let own, notes.contains(own.path) { return own }
        return linked[task.id] ?? own
    }

    private static let wikiLink = try! NSRegularExpression(pattern: #"\[\[([^\]|\n]+)(?:\|[^\]\n]*)?\]\]"#)
    private static let calendarTarget = try! NSRegularExpression(pattern: #"^\d{4}-\d{2}-\d{2}$"#)

    /// The folder notes among `paths`.
    static func folderNotes(in paths: [String]) -> Set<String> { Set(paths.filter(isFolderNote)) }

    /// The vault's `folderNotes`, and for each task the first project its own
    /// line links. `resolve` names the note path a link target means.
    static func build(tasks: [TaskItem], folderNotes: Set<String>, resolve: (String) -> String?) -> TaskProjects {
        guard !folderNotes.isEmpty else { return .none }
        let base = TaskProjects(notes: folderNotes, linked: [:])
        var linked: [String: TaskProject] = [:]
        for task in tasks {
            let line = task.raw as NSString
            for match in wikiLink.matches(in: task.raw, range: NSRange(location: 0, length: line.length)) {
                let target = line.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
                // A calendar day is the due date, not a reference.
                guard calendarTarget.firstMatch(in: target, range: NSRange(location: 0, length: (target as NSString).length)) == nil,
                      let path = resolve(target), path != task.notePath else { continue }
                let project = base.project(forNote: path, title: path)
                if folderNotes.contains(project.path) { linked[task.id] = project; break }
            }
        }
        return TaskProjects(notes: folderNotes, linked: linked)
    }
}
