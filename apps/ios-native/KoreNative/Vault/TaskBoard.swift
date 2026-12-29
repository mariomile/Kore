import Foundation

/// What the Tasks screen draws from, worked out off the main thread and handed
/// over as one value: a task's project is known by where its line sits, so new
/// tasks beside the projects of the old ones would lose rows for a moment.
struct TaskBoard: Sendable {
    /// What the board was made from, and what tells one board from another.
    struct Source: Equatable, Sendable {
        let tasks, notes, layout: Int
        let day: Date
        var person = TaskPerson.everyone
        /// Bare checkboxes in notes are listed too.
        var checkboxes = false
    }

    let source: Source
    /// Nil until the first scan.
    let open: [TaskItem]?
    /// Nil until the ticked tasks are first asked for.
    let done: [TaskItem]?
    let projects: TaskProjects
    /// How many open tasks each view holds, for the chips.
    let counts: [TaskView: Int]
    /// Whose tasks the list can be narrowed to.
    let people: [TaskPerson.Choice]

    static let empty = TaskBoard(source: Source(tasks: 0, notes: 0, layout: 0, day: .distantPast), open: nil, done: nil, projects: .none, counts: [:], people: [])

    static func make(_ source: Source, open: [TaskItem]?, done: [TaskItem]?, layout: DailyLayout, paths: [String], resolve: (String) -> String?) -> TaskBoard {
        let projects = TaskProjects.build(tasks: open ?? [], folderNotes: TaskProjects.folderNotes(in: paths), resolve: resolve)
        let listed = (open ?? []).filter { source.checkboxes || $0.isListed }
        return TaskBoard(source: source, open: open, done: done, projects: projects,
                         counts: open.map { TaskView.counts($0, layout: layout, now: source.day, checkboxes: source.checkboxes, person: source.person, projects: projects) } ?? [:],
                         people: TaskPerson.choices(in: listed, chosen: source.person))
    }

    /// The last load still lists `task` as it is.
    func lists(_ task: TaskItem) -> Bool {
        (task.checked ? done : open)?.contains { $0.id == task.id && $0.checked == task.checked } == true
    }
}
